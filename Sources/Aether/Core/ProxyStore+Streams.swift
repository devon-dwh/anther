import Foundation

extension ProxyStore {
    // MARK: - Live Streams (Strictly gated by UI visibility, with auto-reconnect!)

    func startLiveStreams() {
        guard let client else { return }

        if trafficTask == nil {
            isStreamingActive = true
            trafficTask = Task { [weak self] in
                var backoffSec: UInt64 = 1
                while !Task.isCancelled {
                    guard let self else { break }
                    let stream = client.streamTraffic()
                    var receivedAny = false
                    do {
                        for try await sample in stream {
                            guard !Task.isCancelled else { break }
                            receivedAny = true
                            backoffSec = 1
                            self.currentUp = sample.up
                            self.currentDown = sample.down
                            if self.hasVisibleSurface {
                                let now = Date()
                                if let last = self.speedHistory.last, now.timeIntervalSince(last.timestamp) > 6.0 {
                                    self.speedHistory.removeAll(keepingCapacity: true)
                                }
                                let pt = SpeedPoint(timestamp: now, up: Double(sample.up), down: Double(sample.down))
                                self.speedHistory.append(pt)
                                if self.speedHistory.count > self.maxHistoryPoints {
                                    self.speedHistory.removeFirst(self.speedHistory.count - self.maxHistoryPoints)
                                }
                            }
                        }
                    } catch {
                        // Will retry with backoff if still active
                    }
                    guard !Task.isCancelled else { break }
                    if !receivedAny {
                        backoffSec = min(8, backoffSec * 2)
                    }
                    try? await Task.sleep(for: .seconds(backoffSec))
                }
                if let self {
                    self.isStreamingActive = false
                }
            }
        }

        if hasVisibleSurface && connectionsTask == nil {
            connectionsTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { break }
                    let tab = self.activeTab
                    if tab == .connections || tab == .overview {
                        await self.refreshConnectionsOnce()
                    }
                    self.refreshAppMemory()
                    let delay: Int = (tab == .connections) ? 2 : (tab == .overview ? 4 : 8)
                    try? await Task.sleep(for: .seconds(delay))
                }
            }
        }
    }

    func stopConnectionsPolling() {
        connectionsTask?.cancel()
        connectionsTask = nil
    }

    func stopLiveStreams() {
        trafficTask?.cancel()
        trafficTask = nil
        connectionsTask?.cancel()
        connectionsTask = nil
        isStreamingActive = false
    }

    // MARK: - Live Kernel Logs Stream (ONLY active when Logs tab is open & unpaused)

    func toggleLogsPaused() {
        isLogsPaused.toggle()
        updateLogStreamForTab()
    }

    func clearLogs() {
        logEntries.removeAll()
    }

    func updateLogStreamForTab() {
        let wantsLogs = (activeTab == .logs && !isLogsPaused)
        let wantsDNS = (activeTab == .connections && isWatchingDNSLogs)
        guard hasVisibleSurface, (wantsLogs || wantsDNS), let client else {
            stopLogStream()
            return
        }
        let streamLevel = wantsDNS ? "debug" : "info"
        if logsTask != nil {
            if currentLogStreamLevel == streamLevel {
                return
            }
            stopLogStream()
        }
        currentLogStreamLevel = streamLevel

        logsTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let stream = client.streamLogs(level: streamLevel)
                do {
                    for try await entry in stream {
                        guard !Task.isCancelled else { break }
                        if self.activeTab == .logs && !self.isLogsPaused {
                            self.logEntries.append(entry)
                            if self.logEntries.count > self.maxLogEntries {
                                self.logEntries.removeFirst(self.logEntries.count - self.maxLogEntries)
                            }
                        }
                        if self.activeTab == .connections && self.isWatchingDNSLogs,
                           let dns = DNSLogParser.parseLogEntry(entry) {
                            self.dnsQueryLogs.insert(dns, at: 0)
                            if self.dnsQueryLogs.count > self.maxDNSQueryLogs {
                                self.dnsQueryLogs.removeLast(self.dnsQueryLogs.count - self.maxDNSQueryLogs)
                            }
                        }
                    }
                } catch {
                    // Retry cleanly on reload
                }
                guard !Task.isCancelled else { break }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stopLogStream() {
        logsTask?.cancel()
        logsTask = nil
        currentLogStreamLevel = nil
    }

    func refreshConnectionsOnce() async {
        guard let client else { return }
        if let snap = try? await client.fetchConnections() {
            let now = Date()
            let dt = lastConnectionsFetchTime.map { max(0.5, now.timeIntervalSince($0)) } ?? 2.0
            let list = snap.connections ?? []

            var newSpeeds: [String: (down: Int64, up: Int64)] = [:]
            var newBytes: [String: (down: Int64, up: Int64)] = [:]
            var currentByID: [String: MihomoConnection] = [:]
            newSpeeds.reserveCapacity(list.count)
            newBytes.reserveCapacity(list.count)
            currentByID.reserveCapacity(list.count)

            for conn in list {
                currentByID[conn.id] = conn
                newBytes[conn.id] = (conn.download, conn.upload)
                if let prev = lastConnectionBytes[conn.id] {
                    let dDown = max(0, conn.download - prev.down)
                    let dUp = max(0, conn.upload - prev.up)
                    newSpeeds[conn.id] = (Int64(Double(dDown) / dt), Int64(Double(dUp) / dt))
                } else {
                    newSpeeds[conn.id] = (0, 0)
                }
            }

            if !previousConnectionsByID.isEmpty {
                var newlyClosed: [ClosedConnectionRecord] = []
                for (oldID, oldConn) in previousConnectionsByID where currentByID[oldID] == nil {
                    newlyClosed.append(ClosedConnectionRecord(
                        id: oldID,
                        host: oldConn.metadata.displayHost,
                        process: oldConn.metadata.process,
                        rule: oldConn.displayRule,
                        chain: oldConn.displayChain,
                        upload: oldConn.upload,
                        download: oldConn.download,
                        startedAt: oldConn.start,
                        closedAt: now,
                        network: (oldConn.metadata.network ?? "tcp").uppercased()
                    ))
                }
                if !newlyClosed.isEmpty {
                    recentClosedConnections.insert(contentsOf: newlyClosed, at: 0)
                    if recentClosedConnections.count > maxRecentClosedConnections {
                        recentClosedConnections.removeLast(recentClosedConnections.count - maxRecentClosedConnections)
                    }
                }
            }

            self.previousConnectionsByID = currentByID
            self.lastConnectionBytes = newBytes
            self.lastConnectionsFetchTime = now
            self.connectionSpeeds = newSpeeds
            self.totalUpload = snap.uploadTotal
            self.totalDownload = snap.downloadTotal
            self.connections = list.sorted { ($0.download + $0.upload) > ($1.download + $1.upload) }
        }
    }

    func refreshAppMemory() {
        self.appMemoryMB = SystemMetrics.appMemoryMB()
        guard isConnected, hasVisibleSurface else {
            if !isConnected { self.coreMemoryMB = nil }
            return
        }
        let kind = activeCoreKind
        Task { @MainActor [weak self] in
            let coreMB = await SystemMetrics.coreMemoryMB(for: kind)
            self?.coreMemoryMB = coreMB
        }
    }
}
