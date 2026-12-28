import Foundation
import SwiftUI

extension ProxyStore {
    // MARK: - Connection Management

    func connectInitial() async {
        // 1. Try all reachable Unix sockets in priority order (skipping stale dead socket files)
        let socketEndpoints = await Task.detached(priority: .userInitiated) {
            MihomoClient.discoverActiveEndpoints()
        }.value

        for endpoint in socketEndpoints {
            if await attach(to: endpoint, silent: true) {
                // Passive startup check: never poke claude.ai/cdn-cgi/trace automatically on launch
                await checkExitPurity(includeMatrix: false, includeClaudeTrace: false)
                return
            }
        }

        // 2. Fallback to common loopback HTTP controller ports
        for port in [9097, 9090] {
            let endpoint = ControllerEndpoint.http(host: "127.0.0.1", port: port, secret: nil)
            if await attach(to: endpoint, silent: true) {
                await checkExitPurity(includeMatrix: false, includeClaudeTrace: false)
                return
            }
        }

        isConnected = false
        endpointLabel = "未检测到运行中的内核"
    }

    func connectCustomHTTP(host: String, port: Int, secret: String?) async {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowedHostChars = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-:[]")
        guard !cleanHost.isEmpty,
              cleanHost.unicodeScalars.allSatisfy({ allowedHostChars.contains($0) }),
              (1...65535).contains(port) else {
            showToast("无效的主机名或端口（1–65535）", isError: true)
            return
        }
        let cleanSecret = secret?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isLoopback = ["127.0.0.1", "localhost", "::1", "[::1]"].contains(cleanHost.lowercased())
        let endpoint = ControllerEndpoint.http(
            host: cleanHost,
            port: port,
            secret: cleanSecret
        )
        stopLiveStreams()
        stopLogStream()
        if await attach(to: endpoint, silent: false) {
            engineMode = .attach
            if !isLoopback && !(cleanSecret ?? "").isEmpty {
                showToast("已连接 \(cleanHost):\(port)（注意：非本机 HTTP 控制口为明文传输）")
            } else {
                showToast("已连接到 \(cleanHost):\(port)")
            }
            await checkExitPurity(includeMatrix: false, includeClaudeTrace: false)
        }
    }

    @discardableResult
    func attach(to endpoint: ControllerEndpoint, silent: Bool = false) async -> Bool {
        let newClient = MihomoClient(endpoint: endpoint)
        do {
            let ver = try await newClient.fetchVersion()
            self.client = newClient
            self.coreVersion = ver.version
            if ver.version.lowercased().contains("concord") {
                self.activeCoreKind = .concord
            } else if let meta = DaemonManager.readControllerMeta(), meta.endpoint == endpoint {
                self.activeCoreKind = meta.coreKind
            } else if standaloneManager.currentControllerEndpoint == endpoint {
                self.activeCoreKind = standaloneManager.currentCoreKind
            } else {
                self.activeCoreKind = .mihomo
            }
            self.endpointLabel = "\(activeCoreKind.displayName) · \(endpoint.displayLabel)"
            self.isConnected = true
            self.statusMessage = nil
            self.isDaemonInstalled = daemonManager.isInstalled
            await refreshCoreSnapshot()
            if needsTrafficStream {
                stopLiveStreams()
                startLiveStreams()
                updateLogStreamForTab()
            }
            return true
        } catch {
            self.isConnected = false
            self.statusMessage = error.localizedDescription
            if !silent {
                showToast("连接内核失败：\(error.localizedDescription)", isError: true)
            }
            return false
        }
    }

    func switchCoreKind(_ kind: CoreKind) async {
        guard !isDaemonBusy else { return }

        if !coreManager.isInstalled(kind) {
            showToast("正在从官方仓库下载并校验 \(kind.displayName) 内核…")
            let ok = await coreManager.downloadAndInstallCore(kind)
            guard ok else {
                showToast("\(kind.displayName) 下载失败，已保持当前内核", isError: true)
                return
            }
        }

        preferredCore = kind

        if isUsingStandaloneEngine, let profile = selectedSubscription {
            await startStandalone(profile: profile, coreKind: kind)
        } else if isUsingAetherDaemon {
            await installIndependentTunDaemon(coreKind: kind)
        } else {
            activeCoreKind = kind
            showToast("已切换首选内核为 \(kind.displayName)（启动独立模式或安装 TUN 服务后生效）")
        }
    }

    func updateCoreBinary(_ kind: CoreKind, release: CoreReleaseInfo? = nil) async {
        let ok = await coreManager.downloadAndInstallCore(kind, release: release)
        guard ok else { return }

        if isUsingStandaloneEngine && activeCoreKind == kind, let profile = selectedSubscription {
            await startStandalone(profile: profile, coreKind: kind)
        } else if isUsingAetherDaemon && activeCoreKind == kind {
            showToast("新版本 \(kind.displayName) 已就绪，点击「重载并重启服务」应用到 Root TUN 守护服务")
        }
    }

    func switchEngineMode(_ mode: EngineMode) async {
        guard mode != engineMode else { return }
        stopLiveStreams()
        stopLogStream()

        if mode == .attach {
            if standaloneManager.isRunning {
                standaloneManager.stop(restoreSystemProxy: true)
            }
            engineMode = .attach
            await connectInitial()
        } else {
            engineMode = .standalone
            if subscriptions.isEmpty, let imported = standaloneManager.importClashVergeRuntimeIfAvailable() {
                subscriptions.append(imported)
                selectedSubscriptionID = imported.id
                saveSubscriptions()
            }
            if let profile = selectedSubscription {
                await startStandalone(profile: profile)
            } else {
                isConnected = false
                endpointLabel = "请先添加订阅或导入配置"
                showToast("请先添加订阅后再启动独立内核", isError: true)
            }
        }
    }

    func startStandalone(profile: SubscriptionProfile, coreKind: CoreKind? = nil) async {
        let targetCore = coreKind ?? preferredCore
        do {
            let endpoint = try await standaloneManager.start(
                profilePath: profile.localPath,
                enableSystemProxy: standaloneSystemProxy,
                customRules: customRules,
                policy: rulePolicy,
                coreKind: targetCore
            )
            // Wait up to 3.0s for controller endpoint to come up
            waitLoop: for _ in 0..<12 {
                switch endpoint {
                case .unixSocket(let path):
                    if UnixSocketHTTPClient(socketPath: path).isReachable(timeoutSec: 1) { break waitLoop }
                case .http:
                    let probe = MihomoClient(endpoint: endpoint)
                    if (try? await probe.fetchVersion()) != nil { break waitLoop }
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
            if await attach(to: endpoint, silent: false) {
                engineMode = .standalone
                activeCoreKind = targetCore
                committedCustomRules = customRules
                committedRulePolicy = rulePolicy
                showToast("\(targetCore.displayName) 独立内核已启动（系统代理：\(standaloneSystemProxy ? "开" : "关")）")
                await checkExitPurity(includeMatrix: false, includeClaudeTrace: false)
            }
        } catch {
            statusMessage = error.localizedDescription
            isConnected = false
            showToast(error.localizedDescription, isError: true)
        }
    }

    func stopStandalone() {
        stopLiveStreams()
        stopLogStream()
        standaloneManager.stop(restoreSystemProxy: true)
        isConnected = false
        endpointLabel = "独立内核已停止"
        showToast("已停止独立内核并恢复系统代理")
    }

    // MARK: - Core Snapshots & Mutations

    func refreshCoreSnapshot() async {
        guard let client else { return }
        do {
            async let cfgTask = client.fetchConfigs()
            async let proxiesTask = client.fetchProxies()

            let (cfg, proxyResult) = try await (cfgTask, proxiesTask)
            self.runtimeConfig = cfg
            if let m = cfg.mode?.lowercased(), let parsed = ProxyMode(rawValue: m) {
                self.proxyMode = parsed
            }
            self.allProxies = proxyResult.proxies
            self.providerNames = proxyResult.providerNames
            self.orderedGroups = Self.buildOrderedGroups(from: proxyResult.proxies)
            self.syncSmartPickedNodesIfNeeded()
            self.isConnected = true
            refreshAppMemory()
        } catch {
            self.statusMessage = error.localizedDescription
        }
    }

    func setProxyMode(_ mode: ProxyMode) async {
        guard let client else {
            showToast("未连接到内核", isError: true)
            return
        }
        let old = proxyMode
        withAnimation(AetherTheme.springSnappy) {
            proxyMode = mode
        }
        do {
            try await client.setMode(mode)
            if isUsingStandaloneEngine {
                let port = runtimeConfig?.mixedPort ?? rulePolicy.mixedPort
                await standaloneManager.setSystemProxyEnabled(mode != .direct, port: port)
            }
            if mode == .direct, let snap = try? await client.fetchConnections(), let list = snap.connections {
                for conn in list where conn.chains.first != "DIRECT" {
                    try? await client.closeConnection(id: conn.id)
                }
            }
            await refreshCoreSnapshot()
        } catch {
            withAnimation(AetherTheme.springSnappy) {
                proxyMode = old
            }
            showToast("切换模式失败：\(error.localizedDescription)", isError: true)
        }
    }

    func selectNode(group: String, node: String) async {
        guard let client else { return }
        do {
            try await client.selectProxy(group: group, node: node)
            let snap = try await client.fetchProxies()
            withAnimation(AetherTheme.springSnappy) {
                self.allProxies = snap.proxies
                self.providerNames = snap.providerNames
                self.orderedGroups = Self.buildOrderedGroups(from: snap.proxies)
            }
            showToast("已切换「\(group)」→ \(node)")
        } catch {
            showToast("切换节点失败：\(error.localizedDescription)", isError: true)
        }
    }

    /// Selects a node from either a Selector group directly, or from a child auto group (Fallback / URLTest)
    /// by automatically switching its owning parent Selector group instead of falling back to latency tests.
    func selectNode(in group: MihomoProxyNode, node: String) async {
        if group.type.lowercased() == "selector" {
            await selectNode(group: group.name, node: node)
            return
        }

        if let parent = parentSelectorGroup(for: group, containing: node) {
            await selectNode(group: parent.name, node: node)
            return
        }

        if let parent = orderedGroups.first(where: { $0.type.lowercased() == "selector" && ($0.all?.contains(group.name) == true) }) {
            showToast("「\(group.name)」为自动策略组，请在「\(parent.name)」中切换（或热重载配置同步节点）", isError: false)
        } else {
            showToast("「\(group.name)」为自动策略组，由内核自动调度", isError: false)
        }
    }

    func owningSelectorGroup(for group: MihomoProxyNode) -> MihomoProxyNode? {
        guard group.type.lowercased() != "selector" else { return nil }
        return orderedGroups.first { candidate in
            candidate.type.lowercased() == "selector"
                && (candidate.all?.contains(group.name) == true)
        }
    }

    func parentSelectorGroup(for group: MihomoProxyNode, containing node: String) -> MihomoProxyNode? {
        guard let parent = owningSelectorGroup(for: group),
              parent.all?.contains(node) == true else { return nil }
        return parent
    }

    func testDelay(for nodeName: String) async {
        guard let client else { return }
        testingNodes.insert(nodeName)
        defer { testingNodes.remove(nodeName) }
        _ = try? await client.testDelay(node: nodeName)
        await refreshCoreSnapshot()
    }

    /// Concurrency-capped batch latency test (max 6 concurrent requests to protect FD & bandwidth)
    /// + dynamic provider healthchecks.
    func testAllDelays(in group: MihomoProxyNode) async {
        guard let client, let members = group.all, !members.isEmpty else { return }
        let targets = members.filter { $0 != "DIRECT" && $0 != "REJECT" && $0 != "REJECT-DROP" && $0 != "PASS" }
        guard !targets.isEmpty else { return }

        isTestingGroup = true
        for m in targets { testingNodes.insert(m) }
        defer {
            isTestingGroup = false
            for m in targets { testingNodes.remove(m) }
        }

        let providers = self.providerNames
        let maxConcurrency = 6

        await withTaskGroup(of: String?.self) { tg in
            var providerIter = providers.makeIterator()
            var targetIter = targets.makeIterator()
            var inFlight = 0

            func enqueueNext() {
                if let pName = providerIter.next() {
                    inFlight += 1
                    tg.addTask {
                        await client.healthcheckProvider(name: pName)
                        return nil
                    }
                } else if let next = targetIter.next() {
                    inFlight += 1
                    tg.addTask {
                        _ = try? await client.testDelay(node: next)
                        return next
                    }
                }
            }

            while inFlight < maxConcurrency {
                let before = inFlight
                enqueueNext()
                if inFlight == before { break }
            }

            for await finished in tg {
                inFlight = max(0, inFlight - 1)
                if let node = finished {
                    testingNodes.remove(node)
                }
                enqueueNext()
            }
        }
        await refreshCoreSnapshot()
    }

    func syncSmartPickedNodesIfNeeded(useLatency: Bool? = nil) {
        let shouldUseLatency = useLatency ?? (lastSmartAnalysisAt != nil)
        smartPickedNodes = NodeRecommender.pickTopFour(
            groups: orderedGroups,
            allProxies: allProxies,
            useLatency: shouldUseLatency
        )
    }

    /// Tests all candidate leaf nodes concurrently, picks top 4 optimal nodes (2 AI + 2 Daily),
    /// and applies winners while respecting manually locked healthy AI nodes to prevent unintended Claude IP jumps.
    func runSmartAnalyzeAndSelect() async {
        guard let client, !isAnalyzingNodes else { return }
        isAnalyzingNodes = true
        defer { isAnalyzingNodes = false }

        let specials: Set<String> = ["DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE"]
        var leafSet: Set<String> = []
        var leafTargets: [String] = []
        for g in orderedGroups {
            for m in g.all ?? [] {
                if specials.contains(m.uppercased()) { continue }
                if allProxies[m]?.isGroup == true { continue }
                if leafSet.insert(m).inserted {
                    leafTargets.append(m)
                }
            }
        }

        for m in leafTargets { testingNodes.insert(m) }
        defer {
            for m in leafTargets { testingNodes.remove(m) }
        }

        let providers = self.providerNames
        let maxConcurrency = 6
        await withTaskGroup(of: String?.self) { tg in
            var providerIter = providers.makeIterator()
            var targetIter = leafTargets.makeIterator()
            var inFlight = 0

            func enqueueNext() {
                if let pName = providerIter.next() {
                    inFlight += 1
                    tg.addTask {
                        await client.healthcheckProvider(name: pName)
                        return nil
                    }
                } else if let next = targetIter.next() {
                    inFlight += 1
                    tg.addTask {
                        _ = try? await client.testDelay(node: next)
                        return next
                    }
                }
            }

            while inFlight < maxConcurrency {
                let before = inFlight
                enqueueNext()
                if inFlight == before { break }
            }

            for await finished in tg {
                inFlight = max(0, inFlight - 1)
                if let node = finished {
                    testingNodes.remove(node)
                }
                enqueueNext()
            }
        }

        if let snap = try? await client.fetchProxies() {
            self.allProxies = snap.proxies
            self.providerNames = snap.providerNames
            self.orderedGroups = Self.buildOrderedGroups(from: snap.proxies)
        }

        let picked = NodeRecommender.pickTopFour(
            groups: orderedGroups,
            allProxies: allProxies,
            useLatency: true
        )

        // Protect manually locked live AI node from unexpected IP jumps
        let isAILockedAndHealthy: Bool = {
            guard rulePolicy.aiStrategy == .manual,
                  let aiGroup = aiChannelGroupNode,
                  let now = aiGroup.now,
                  !now.isEmpty,
                  now != DualChannelConfigGenerator.aiAutoGroup else {
                return false
            }
            let leaf = resolveLeafNode(from: aiGroup.name)
            return (allProxies[leaf]?.latestDelay ?? 0) > 0
        }()

        var appliedSummary: [String] = []
        var preservedLockedAI = false
        for item in picked where item.role.isPrimary {
            if item.role == .aiPrimary && isAILockedAndHealthy {
                preservedLockedAI = true
                continue
            }
            if let group = orderedGroups.first(where: { $0.name == item.targetGroupName }),
               group.type.lowercased() == "selector",
               group.all?.contains(item.nodeName) == true {
                try? await client.selectProxy(group: group.name, node: item.nodeName)
                appliedSummary.append(item.nodeName)
            }
        }

        if let snap = try? await client.fetchProxies() {
            withAnimation(AetherTheme.springSnappy) {
                self.allProxies = snap.proxies
                self.providerNames = snap.providerNames
                self.orderedGroups = Self.buildOrderedGroups(from: snap.proxies)
                self.smartPickedNodes = picked
                self.lastSmartAnalysisAt = Date()
                self.isSmartNodeMode = true
            }
        } else {
            withAnimation(AetherTheme.springSnappy) {
                self.smartPickedNodes = picked
                self.lastSmartAnalysisAt = Date()
                self.isSmartNodeMode = true
            }
        }

        if preservedLockedAI {
            let dailyNote = appliedSummary.isEmpty ? "" : "（日常：\(appliedSummary.joined(separator: " / "))）"
            showToast("分析完成：已保持手动锁定的 AI 节点防跳 IP\(dailyNote)")
        } else if appliedSummary.isEmpty {
            showToast("智能分析完成：已为您精选 \(picked.count) 个核心节点")
        } else {
            showToast("智能分析完成：已自动切换最优线路（\(appliedSummary.joined(separator: " / "))）")
        }

        Task { await self.checkExitPurity(includeMatrix: false, includeClaudeTrace: false) }
    }

    // MARK: - Connection Control

    func closeAllConnections() async {
        guard let client else { return }
        do {
            try await client.closeAllConnections()
            await refreshConnectionsOnce()
            showToast("已断开全部活跃连接")
        } catch {
            showToast("断开连接失败：\(error.localizedDescription)", isError: true)
        }
    }

    func closeConnection(id: String) async {
        guard let client else { return }
        try? await client.closeConnection(id: id)
        await refreshConnectionsOnce()
    }

    func closeAIConnections() async {
        guard let client else { return }
        let aiNames: Set<String> = [
            DualChannelConfigGenerator.aiChannelGroup,
            DualChannelConfigGenerator.aiAutoGroup,
            "🔒反重力·AI家宽",
            "🇺🇸美国家宽-206"
        ]
        if let snap = try? await client.fetchConnections() {
            var closed = 0
            for conn in snap.connections ?? [] where conn.chains.contains(where: { aiNames.contains($0) }) {
                try? await client.closeConnection(id: conn.id)
                closed += 1
            }
            await refreshConnectionsOnce()
            showToast(closed > 0 ? "已断开 \(closed) 条 AI 通道会话" : "当前没有活跃的 AI 通道会话")
        }
    }

    func closeConnectionsForProcess(_ processName: String) async {
        guard let client else { return }
        if let snap = try? await client.fetchConnections() {
            var closed = 0
            for conn in snap.connections ?? [] where conn.metadata.process == processName {
                try? await client.closeConnection(id: conn.id)
                closed += 1
            }
            await refreshConnectionsOnce()
            showToast("已断开「\(processName)」的 \(closed) 条连接")
        }
    }

    static func buildOrderedGroups(from proxies: [String: MihomoProxyNode]) -> [MihomoProxyNode] {
        let excluded: Set<String> = ["GLOBAL", "DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE"]
        let groups = proxies.values.filter { node in
            node.isGroup && !excluded.contains(node.name)
        }
        let priority: [String: Int] = [
            DualChannelConfigGenerator.aiChannelGroup: 0,
            DualChannelConfigGenerator.dailyChannelGroup: 1,
            DualChannelConfigGenerator.aiAutoGroup: 2,
            DualChannelConfigGenerator.dailyFastGroup: 3,
            "PROXY": 4
        ]
        return groups.sorted { a, b in
            let pa = priority[a.name] ?? 99
            let pb = priority[b.name] ?? 99
            if pa != pb { return pa < pb }
            let aSel = a.type.lowercased() == "selector"
            let bSel = b.type.lowercased() == "selector"
            if aSel != bSel { return aSel }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}
