import Foundation

extension ProxyStore {
    // MARK: - Subscriptions

    var selectedSubscription: SubscriptionProfile? {
        subscriptions.first { $0.id == selectedSubscriptionID } ?? subscriptions.first
    }

    var activeProxyFallbackPort: Int? {
        guard isConnected, proxyMode != .direct else { return nil }
        return runtimeConfig?.mixedPort ?? rulePolicy.mixedPort
    }

    func addSubscription(name: String, url: String) async throws {
        let profile = try await standaloneManager.downloadSubscription(
            name: name,
            urlString: url,
            proxyPortFallback: activeProxyFallbackPort
        )
        subscriptions.append(profile)
        selectedSubscriptionID = profile.id
        saveSubscriptions()
        showToast("已添加订阅：\(profile.name)")
    }

    func updateSubscription(_ profile: SubscriptionProfile, silent: Bool = false) async {
        guard !profile.url.isEmpty, !isUpdatingSubscription else { return }
        isUpdatingSubscription = true
        if !silent { daemonFeedback = nil }
        defer { isUpdatingSubscription = false }

        do {
            let refreshed = try await standaloneManager.downloadSubscription(
                name: profile.name,
                urlString: profile.url,
                existingID: profile.id,
                proxyPortFallback: activeProxyFallbackPort
            )
            if let idx = subscriptions.firstIndex(where: { $0.id == profile.id }) {
                subscriptions[idx] = refreshed
            }
            saveSubscriptions()
            if selectedSubscription?.id == profile.id && isConnected {
                await applyDualChannelHotReload()
            }
            if !silent {
                daemonFeedback = "订阅已更新"
                showToast("订阅「\(refreshed.name)」已更新")
            }
        } catch {
            if !silent {
                daemonFeedback = error.localizedDescription
                showToast("更新订阅失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func setupSubscriptionAutoUpdateTimer() {
        subAutoUpdateTask?.cancel()
        subAutoUpdateTask = nil
        guard subscriptionAutoUpdate != .off else { return }
        subAutoUpdateTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
                guard let self, !Task.isCancelled else { break }
                await self.autoUpdateSubscriptionsIfDue()
            }
        }
    }

    func autoUpdateSubscriptionsIfDue() async {
        let hours = subscriptionAutoUpdate.rawValue
        guard hours > 0, let profile = selectedSubscription, !profile.url.isEmpty else { return }
        let threshold = TimeInterval(hours * 3600)
        if let updated = profile.updatedAt, Date().timeIntervalSince(updated) < threshold {
            return
        }
        await updateSubscription(profile, silent: true)
    }

    func selectSubscription(_ profile: SubscriptionProfile) async {
        guard selectedSubscriptionID != profile.id else { return }
        selectedSubscriptionID = profile.id
        if isConnected && !isDaemonBusy {
            await applyDualChannelHotReload()
        } else {
            showToast("已切换到订阅「\(profile.name)」")
        }
    }

    func deleteSubscription(_ profile: SubscriptionProfile) {
        if profile.localPath.hasPrefix(standaloneManager.profilesDir.path) {
            try? FileManager.default.removeItem(atPath: profile.localPath)
        }
        subscriptions.removeAll { $0.id == profile.id }
        if selectedSubscriptionID == profile.id {
            selectedSubscriptionID = subscriptions.first?.id
        }
        saveSubscriptions()
        showToast("已删除订阅「\(profile.name)」")
    }

    // MARK: - Computed Helpers & Dual-Channel Accessors

    var isUsingAetherDaemon: Bool {
        guard let ep = client?.endpoint else { return false }
        if case .unixSocket(let p) = ep, p == DaemonManager.daemonSocketPath {
            return true
        }
        if let meta = DaemonManager.readControllerMeta(), meta.endpoint == ep {
            return true
        }
        return false
    }

    var isUsingStandaloneEngine: Bool {
        standaloneManager.isRunning
    }

    var aiChannelGroupNode: MihomoProxyNode? {
        allProxies[DualChannelConfigGenerator.aiChannelGroup]
            ?? allProxies["🔒反重力·AI家宽"]
            ?? allProxies["🇺🇸美国家宽-206"]
            ?? allProxies["PROXY"]
    }

    var dailyChannelGroupNode: MihomoProxyNode? {
        allProxies[DualChannelConfigGenerator.dailyChannelGroup]
            ?? allProxies["⚡日常海外"]
    }

    func resolveLeafNode(from groupName: String) -> String {
        var current = allProxies[groupName]?.now ?? groupName
        var depth = 0
        while let next = allProxies[current]?.now, !next.isEmpty, depth < 5 {
            current = next
            depth += 1
        }
        return current
    }

    var aiChannelLeafName: String {
        guard let g = aiChannelGroupNode else { return "未配置" }
        return resolveLeafNode(from: g.name)
    }

    var aiChannelDelay: Int? {
        allProxies[aiChannelLeafName]?.latestDelay
    }

    var dailyChannelLeafName: String {
        guard let g = dailyChannelGroupNode else { return "同 AI 通道" }
        return resolveLeafNode(from: g.name)
    }

    var dailyChannelDelay: Int? {
        guard dailyChannelGroupNode != nil else { return aiChannelDelay }
        return allProxies[dailyChannelLeafName]?.latestDelay
    }

    var activeExitNodeName: String {
        if let ai = aiChannelGroupNode {
            return resolveLeafNode(from: ai.name)
        }
        guard let proxyGroup = allProxies["PROXY"] ?? orderedGroups.first else {
            return "未选择"
        }
        return resolveLeafNode(from: proxyGroup.name)
    }

    // MARK: - Dual-Channel & Independent TUN Daemon Actions

    func locateSourceSubscriptionPath() -> String? {
        if let sel = selectedSubscription, FileManager.default.fileExists(atPath: sel.localPath) {
            return sel.localPath
        }
        return standaloneManager.discoverFallbackClashVergeProfilePath()
    }

    func installIndependentTunDaemon(coreKind: CoreKind? = nil) async {
        guard !isDaemonBusy else { return }
        isDaemonBusy = true
        daemonFeedback = nil
        defer { isDaemonBusy = false }

        let targetCore = coreKind ?? preferredCore

        guard let sourcePath = locateSourceSubscriptionPath() else {
            daemonFeedback = "未找到源订阅文件（请先添加订阅）"
            showToast("请先添加订阅后再安装独立 TUN 服务", isError: true)
            return
        }

        let binaryOverride = CoreBinaryManager.resolveBinaryPath(for: targetCore)
        if targetCore == .concord && binaryOverride == nil {
            daemonFeedback = "请先在下方下载 Concord 内核"
            showToast("请先下载安装 Concord 内核后再启用 Concord TUN 服务", isError: true)
            return
        }

        do {
            let ctlPort = StandaloneEngineManager.pickAvailableLoopbackPort()
            let ctlSecret = StandaloneEngineManager.generateControllerSecret()
            let yaml = try await DualChannelConfigGenerator.generateConfigYAML(
                fromSourceProfilePath: sourcePath,
                socketPath: DaemonManager.daemonSocketPath,
                customRules: customRules,
                policy: rulePolicy,
                enableTun: true,
                coreKind: targetCore,
                httpControllerAddress: (targetCore == .concord) ? "127.0.0.1:\(ctlPort)" : nil,
                controllerSecret: (targetCore == .concord) ? ctlSecret : nil
            )
            let stagedURL = standaloneManager.runtimeDir.appendingPathComponent("staged-daemon-config.yaml")
            try yaml.write(to: stagedURL, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stagedURL.path)

            stopLiveStreams()
            stopLogStream()
            _ = try await daemonManager.installAndStartDaemon(
                stagedConfigPath: stagedURL.path,
                coreKind: targetCore,
                binaryOverridePath: binaryOverride
            )
            isDaemonInstalled = daemonManager.isInstalled

            let targetEndpoint: ControllerEndpoint = (targetCore == .concord)
                ? .http(host: "127.0.0.1", port: ctlPort, secret: ctlSecret)
                : .unixSocket(DaemonManager.daemonSocketPath)

            for _ in 0..<14 {
                if targetCore == .concord {
                    let probe = MihomoClient(endpoint: targetEndpoint)
                    if (try? await probe.fetchVersion()) != nil { break }
                } else if daemonManager.isSocketAvailable {
                    break
                }
                try? await Task.sleep(for: .milliseconds(250))
            }

            await attach(to: targetEndpoint)
            engineMode = .standalone
            activeCoreKind = targetCore
            preferredCore = targetCore
            lastAppliedYAMLHash = DualChannelConfigGenerator.sha256Hex(of: yaml)
            committedCustomRules = customRules
            committedRulePolicy = rulePolicy
            daemonFeedback = "独立 TUN（\(targetCore.displayName)）已启动"
            showToast("独立 TUN 服务（\(targetCore.displayName)）已启动")
            await checkExitPurity(includeMatrix: false, includeClaudeTrace: false)
        } catch {
            daemonFeedback = error.localizedDescription
            showToast(error.localizedDescription, isError: true)
            await connectInitial()
        }
    }

    func confirmExternalDualChannelHotReload() async {
        pendingExternalReloadConfirmation = false
        await applyDualChannelHotReload(confirmedExternal: true)
    }

    func cancelExternalDualChannelHotReload() {
        pendingExternalReloadConfirmation = false
    }

    func applyDualChannelHotReload(confirmedExternal: Bool = false) async {
        guard !isDaemonBusy else { return }
        guard let client else { return }
        guard let sourcePath = locateSourceSubscriptionPath() else {
            daemonFeedback = "未找到源订阅文件"
            showToast("未找到源订阅文件，请先添加订阅", isError: true)
            return
        }

        let isExternalCore = !isUsingAetherDaemon && !isUsingStandaloneEngine
        if isExternalCore && !confirmedExternal {
            pendingExternalReloadConfirmation = true
            return
        }

        isDaemonBusy = true
        daemonFeedback = nil
        defer { isDaemonBusy = false }

        do {
            if isExternalCore, let existing = try? await client.fetchConfigs(),
               let snapData = try? JSONEncoder().encode(existing) {
                let backupDir = standaloneManager.appSupportDir.appendingPathComponent("backups", isDirectory: true)
                try? FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
                let stamp = Int(Date().timeIntervalSince1970)
                let backupFile = backupDir.appendingPathComponent("external-config-\(stamp).json")
                try? snapData.write(to: backupFile, options: .atomic)
            }

            let sock: String
            var httpCtl: String?
            var ctlSecret: String?
            switch client.endpoint {
            case .unixSocket(let s):
                sock = s
            case .http(let host, let port, let secret):
                sock = DaemonManager.daemonSocketPath
                httpCtl = "\(host):\(port)"
                ctlSecret = secret
            }
            let shouldEnableTun = !isUsingStandaloneEngine
            let yaml = try await DualChannelConfigGenerator.generateConfigYAML(
                fromSourceProfilePath: sourcePath,
                socketPath: sock,
                customRules: customRules,
                policy: rulePolicy,
                enableTun: shouldEnableTun,
                coreKind: activeCoreKind,
                httpControllerAddress: httpCtl,
                controllerSecret: ctlSecret
            )
            let newHash = DualChannelConfigGenerator.sha256Hex(of: yaml)
            if newHash == lastAppliedYAMLHash && !hasPendingRuleChanges {
                daemonFeedback = "配置无变化，已跳过重载"
                showToast("当前配置已是最新，无需重载")
                return
            }
            try await client.reloadConfig(yamlPayload: yaml)
            lastAppliedYAMLHash = newHash

            if isUsingAetherDaemon {
                _ = daemonManager.persistRuntimeConfigIfWritable(yaml)
            }
            committedCustomRules = customRules
            committedRulePolicy = rulePolicy

            if let snap = try? await client.fetchConnections() {
                for conn in (snap.connections ?? []) where conn.chains.first != "DIRECT" {
                    try? await client.closeConnection(id: conn.id)
                }
            }
            if needsTrafficStream {
                stopLiveStreams()
                stopLogStream()
            }
            try? await Task.sleep(for: .milliseconds(1200))
            await refreshCoreSnapshot()
            if needsTrafficStream {
                startLiveStreams()
                if hasVisibleSurface {
                    updateLogStreamForTab()
                }
            }
            await checkExitPurity(includeMatrix: false, includeClaudeTrace: false)
            daemonFeedback = "双通道配置已热重载"
            showToast("双通道配置已更新")
        } catch {
            daemonFeedback = error.localizedDescription
            showToast("热重载失败：\(error.localizedDescription)", isError: true)
        }
    }

    func persistCurrentConfigToDiskSilently() async {
        guard let client, let sourcePath = locateSourceSubscriptionPath() else { return }
        let sock: String
        var httpCtl: String?
        var ctlSecret: String?
        switch client.endpoint {
        case .unixSocket(let s):
            sock = s
        case .http(let host, let port, let secret):
            sock = DaemonManager.daemonSocketPath
            httpCtl = "\(host):\(port)"
            ctlSecret = secret
        }
        guard let yaml = try? await DualChannelConfigGenerator.generateConfigYAML(
            fromSourceProfilePath: sourcePath,
            socketPath: sock,
            customRules: customRules,
            policy: rulePolicy,
            enableTun: !isUsingStandaloneEngine,
            coreKind: activeCoreKind,
            httpControllerAddress: httpCtl,
            controllerSecret: ctlSecret
        ) else { return }

        lastAppliedYAMLHash = DualChannelConfigGenerator.sha256Hex(of: yaml)
        if isUsingAetherDaemon {
            _ = daemonManager.persistRuntimeConfigIfWritable(yaml)
        } else if isUsingStandaloneEngine {
            let url = standaloneManager.runtimeDir.appendingPathComponent("config.yaml")
            try? yaml.write(to: url, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    func uninstallTunDaemon() async {
        guard !isDaemonBusy else { return }
        isDaemonBusy = true
        daemonFeedback = nil
        defer { isDaemonBusy = false }

        do {
            stopLiveStreams()
            stopLogStream()
            _ = try await daemonManager.uninstallDaemon()
            isDaemonInstalled = daemonManager.isInstalled
            isConnected = false
            endpointLabel = "服务已停止"
            daemonFeedback = "已卸载"
            showToast("独立 TUN 服务已干净卸载")
        } catch {
            daemonFeedback = error.localizedDescription
            showToast(error.localizedDescription, isError: true)
        }
    }

    var isTunEnabled: Bool { runtimeConfig?.tun?.enable == true }
    var isStrictRoute: Bool {
        if let strict = runtimeConfig?.tun?.strictRoute { return strict }
        if activeCoreKind == .concord && runtimeConfig?.tun?.enable == true {
            return (runtimeConfig?.tun?.autoRoute == true) && rulePolicy.strictRoute
        }
        return false
    }
    var isSnifferEnabled: Bool { runtimeConfig?.sniffing == true }
    var isIPv6Blocked: Bool { runtimeConfig?.ipv6 == false }
}
