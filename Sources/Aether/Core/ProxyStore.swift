import Foundation
import AppKit
import SwiftUI
import Observation
import Network
@preconcurrency import UserNotifications

@MainActor
@Observable
final class ProxyStore {
    // MARK: - Connection & Core State
    var engineMode: EngineMode = .attach
    var preferredCore: CoreKind = .mihomo {
        didSet { UserDefaults.standard.set(preferredCore.rawValue, forKey: preferredCoreKey) }
    }
    var activeCoreKind: CoreKind = .mihomo
    var isConnected: Bool = false
    var endpointLabel: String = "未连接"
    var coreVersion: String = "—"
    var statusMessage: String?
    var activeToast: ToastBannerItem?

    var proxyMode: ProxyMode = .rule
    var runtimeConfig: MihomoRuntimeConfig?

    // MARK: - Proxies, Latency & Per-Node AI Unlock
    var allProxies: [String: MihomoProxyNode] = [:]
    var orderedGroups: [MihomoProxyNode] = []
    var providerNames: [String] = []
    var testingNodes: Set<String> = []
    var probingUnlockNodes: Set<String> = []
    var nodeUnlockReports: [String: NodeUnlockReport] = [:]
    var isTestingGroup: Bool = false
    var isSmartNodeMode: Bool = false {
        didSet { UserDefaults.standard.set(isSmartNodeMode, forKey: smartNodeModeKey) }
    }
    var isAnalyzingNodes: Bool = false
    var lastSmartAnalysisAt: Date?
    var smartPickedNodes: [NodeRecommender.CuratedNodePick] = []

    // MARK: - Traffic & Sparkline (Only streamed when UI is visible!)
    var currentUp: Int64 = 0
    var currentDown: Int64 = 0
    var speedHistory: [SpeedPoint] = []
    var totalUpload: Int64 = 0
    var totalDownload: Int64 = 0

    // MARK: - Connections, Recent History & DNS Queries
    var connections: [MihomoConnection] = []
    var recentClosedConnections: [ClosedConnectionRecord] = []
    var dnsQueryLogs: [DNSQueryRecord] = []
    var isWatchingDNSLogs: Bool = false {
        didSet {
            if hasVisibleSurface { updateLogStreamForTab() }
        }
    }
    var isDNSLookupBusy: Bool = false
    var connectionSpeeds: [String: (down: Int64, up: Int64)] = [:]
    private var lastConnectionBytes: [String: (down: Int64, up: Int64)] = [:]
    private var previousConnectionsByID: [String: MihomoConnection] = [:]
    private var lastConnectionsFetchTime: Date?
    private var lastAppliedYAMLHash: String?

    // MARK: - Live Logs (Strictly streamed ONLY when Logs tab is visible!)
    var logEntries: [MihomoLogEntry] = []
    var isLogsPaused: Bool = false

    // MARK: - Exit IP Purity & AI Matrix & Leak Audit
    var purityReport: ExitPurityReport?
    var purityError: String?
    var isCheckingPurity: Bool = false
    var aiMatrixResults: [AIMatrixResult] = []
    var isCheckingMatrix: Bool = false
    var exitHistory: [ExitHistoryRecord] = []
    var leakAudit: LeakAuditSummary?
    var isRunningLeakAudit: Bool = false
    var ipDriftGuardEnabled: Bool = true {
        didSet { UserDefaults.standard.set(ipDriftGuardEnabled, forKey: ipDriftGuardKey) }
    }
    var maskIPAddresses: Bool = false {
        didSet { UserDefaults.standard.set(maskIPAddresses, forKey: maskIPKey) }
    }
    var showMenuBarSpeed: Bool = false {
        didSet {
            UserDefaults.standard.set(showMenuBarSpeed, forKey: showMenuBarSpeedKey)
            updateTrafficStreamNeed()
        }
    }
    var subscriptionAutoUpdate: SubscriptionAutoUpdateInterval = .off {
        didSet {
            UserDefaults.standard.set(subscriptionAutoUpdate.rawValue, forKey: subAutoUpdateKey)
            setupSubscriptionAutoUpdateTimer()
        }
    }
    var lastVerifiedAIExitIP: String?

    // MARK: - Custom AI Rules & Visual Policy
    var customRules: [CustomRuleItem] = []
    var rulePolicy: RulePolicySettings = RulePolicySettings()
    var committedCustomRules: [CustomRuleItem] = []
    var committedRulePolicy: RulePolicySettings = RulePolicySettings()
    var activeKernelRules: [MihomoRuleItem] = []
    var isLoadingKernelRules: Bool = false
    var ruleProviders: [MihomoRuleProviderEntry] = []
    var isUpdatingRuleProviders: Bool = false

    var hasPendingRuleChanges: Bool {
        customRules != committedCustomRules || rulePolicy != committedRulePolicy
    }

    // MARK: - Subscriptions & System Preferences
    var subscriptions: [SubscriptionProfile] = []
    var selectedSubscriptionID: UUID? {
        didSet {
            if let id = selectedSubscriptionID {
                UserDefaults.standard.set(id.uuidString, forKey: selectedSubKey)
            } else {
                UserDefaults.standard.removeObject(forKey: selectedSubKey)
            }
        }
    }
    var standaloneSystemProxy: Bool = true
    var launchAtLoginEnabled: Bool = false

    // MARK: - Energy & Lightweight Metrics
    var appMemoryMB: Double = 0
    var coreMemoryMB: Double? = nil
    var isStreamingActive: Bool = false
    var isMainWindowVisible: Bool = false
    var isPopoverVisible: Bool = false
    var hasVisibleSurface: Bool { isMainWindowVisible || isPopoverVisible }
    var needsTrafficStream: Bool { hasVisibleSurface || showMenuBarSpeed }
    var activeTab: SidebarTab = .overview {
        didSet {
            if hasVisibleSurface {
                updateLogStreamForTab()
            }
            if oldValue != activeTab {
                if oldValue == .logs {
                    logEntries.removeAll(keepingCapacity: false)
                }
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(350))
                    SystemMetrics.reclaimIdleHeapMemory()
                    self?.refreshAppMemory()
                }
            }
        }
    }

    // MARK: - Daemon & Dual-Channel State
    var isDaemonInstalled: Bool = false
    var isDaemonBusy: Bool = false
    var isUpdatingSubscription: Bool = false
    var daemonFeedback: String?
    var pendingExternalReloadConfirmation: Bool = false

    // MARK: - Auto Updater, Core Manager & Global Hotkeys
    let updater = AppUpdaterService()
    let coreManager = CoreBinaryManager()
    private let hotKeyManager = GlobalHotKeyManager()
    var globalHotKeysEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(globalHotKeysEnabled, forKey: globalHotKeysKey)
            hotKeyManager.setEnabled(globalHotKeysEnabled)
        }
    }
    var onShowMainWindowRequested: (() -> Void)?

    // MARK: - Private Internals
    private var client: MihomoClient?
    private let standaloneManager = StandaloneEngineManager()
    private let daemonManager = DaemonManager()
    private var trafficTask: Task<Void, Never>?
    private var connectionsTask: Task<Void, Never>?
    private var logsTask: Task<Void, Never>?
    private var currentLogStreamLevel: String?
    private var toastTask: Task<Void, Never>?
    private var subAutoUpdateTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    private var pathDebounceTask: Task<Void, Never>?
    private var lastNetworkSignature: String?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var didShutdown = false

    private let maxHistoryPoints = 44
    private let maxLogEntries = 400
    private let maxRecentClosedConnections = 300
    private let maxDNSQueryLogs = 300
    private let maxExitHistoryRecords = 20
    private let subscriptionsKey = "aether.subscriptions.v1"
    private let selectedSubKey = "aether.selectedSubscriptionID.v1"
    private let initialSubImportDoneKey = "aether.initialSubImportDone.v1"
    private let customRulesKey = "aether.customRules.v1"
    private let defaultRulesSeededKey = "aether.defaultRulesSeeded.v1"
    private let rulePolicyKey = "aether.rulePolicy.v1"
    private let ipDriftGuardKey = "aether.ipDriftGuard.v1"
    private let maskIPKey = "aether.maskIPAddresses.v1"
    private let showMenuBarSpeedKey = "aether.showMenuBarSpeed.v1"
    private let subAutoUpdateKey = "aether.subAutoUpdateInterval.v1"
    private let lastAIExitIPKey = "aether.lastAIExitIP.v1"
    private let exitHistoryKey = "aether.exitHistory.v1"
    private let smartNodeModeKey = "aether.smartNodeMode.v1"
    private let preferredCoreKey = "aether.preferredCore.v1"
    private let globalHotKeysKey = "aether.globalHotKeys.v1"

    init() {
        self.isDaemonInstalled = daemonManager.isInstalled
        self.launchAtLoginEnabled = SystemMetrics.isLaunchAtLoginEnabled
        if let rawCore = UserDefaults.standard.string(forKey: preferredCoreKey),
           let parsedCore = CoreKind(rawValue: rawCore) {
            self.preferredCore = parsedCore
            self.activeCoreKind = parsedCore
        }
        if UserDefaults.standard.object(forKey: ipDriftGuardKey) != nil {
            self.ipDriftGuardEnabled = UserDefaults.standard.bool(forKey: ipDriftGuardKey)
        }
        if UserDefaults.standard.object(forKey: globalHotKeysKey) != nil {
            self.globalHotKeysEnabled = UserDefaults.standard.bool(forKey: globalHotKeysKey)
        }
        self.maskIPAddresses = UserDefaults.standard.bool(forKey: maskIPKey)
        self.showMenuBarSpeed = UserDefaults.standard.bool(forKey: showMenuBarSpeedKey)
        self.isSmartNodeMode = UserDefaults.standard.bool(forKey: smartNodeModeKey)
        if let rawInterval = UserDefaults.standard.object(forKey: subAutoUpdateKey) as? Int,
           let parsed = SubscriptionAutoUpdateInterval(rawValue: rawInterval) {
            self.subscriptionAutoUpdate = parsed
        }
        self.lastVerifiedAIExitIP = UserDefaults.standard.string(forKey: lastAIExitIPKey)

        loadSubscriptions()
        loadCustomRules()
        loadRulePolicy()
        loadExitHistory()
        setupSleepWakeObservers()
        setupNetworkPathMonitor()
        setupSubscriptionAutoUpdateTimer()
        setupGlobalHotKeys()
        refreshAppMemory()

        coreManager.proxyPortProvider = { [weak self] in
            guard let self, self.isConnected, self.proxyMode != .direct else { return nil }
            return self.runtimeConfig?.mixedPort ?? self.rulePolicy.mixedPort
        }
        coreManager.onCoreInstalled = { [weak self] kind, version in
            self?.showToast("\(kind.displayName) \(version) 已校验并安装就绪")
        }

        updater.onStatusToast = { [weak self] message, isError in
            self?.showToast(message, isError: isError)
        }
        updater.onBeforeRelaunchTerminate = { [weak self] in
            self?.shutdown()
        }
        updater.proxyPortProvider = { [weak self] in
            guard let self, self.isConnected, self.proxyMode != .direct else { return nil }
            return self.runtimeConfig?.mixedPort ?? self.rulePolicy.mixedPort
        }
        updater.start()

        Task {
            await coreManager.refreshLocalInventory()
            if standaloneManager.healOrphanSystemProxyIfNeeded() {
                showToast("已自动清理上次异常退出残留的系统代理")
            }
            let alreadyImported = UserDefaults.standard.bool(forKey: initialSubImportDoneKey)
            if subscriptions.isEmpty && !alreadyImported {
                UserDefaults.standard.set(true, forKey: initialSubImportDoneKey)
                if let imported = await standaloneManager.importActiveRemoteSubscriptionIfAvailable() {
                    subscriptions.append(imported)
                    selectedSubscriptionID = imported.id
                    saveSubscriptions()
                }
            }
            await connectInitial()
            await autoUpdateSubscriptionsIfDue()
        }
    }

    private func setupGlobalHotKeys() {
        hotKeyManager.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .cycleProxyMode:
                Task { await self.cycleProxyMode() }
            case .toggleIPMask:
                self.toggleMaskIPAddresses()
            case .showMainWindow:
                self.onShowMainWindowRequested?()
            }
        }
        hotKeyManager.setEnabled(globalHotKeysEnabled)
    }

    func cycleProxyMode() async {
        let next: ProxyMode
        switch proxyMode {
        case .rule: next = .global
        case .global: next = .direct
        case .direct: next = .rule
        }
        await setProxyMode(next)
    }

    // MARK: - Toast Notifications

    func showToast(_ message: String, isError: Bool = false) {
        toastTask?.cancel()
        if isError { statusMessage = message }
        withAnimation(AetherTheme.springSnappy) {
            activeToast = ToastBannerItem(message: message, isError: isError)
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(isError ? 4.5 : 2.8))
            guard let self, !Task.isCancelled else { return }
            withAnimation(AetherTheme.springSnappy) {
                self.activeToast = nil
            }
        }
    }

    // MARK: - Visibility-Aware Power Saving (0% CPU when hidden)

    func setMainWindowVisible(_ visible: Bool) {
        let wasVisible = hasVisibleSurface
        isMainWindowVisible = visible
        handleSurfaceVisibilityTransition(wasVisible: wasVisible, isNowVisible: hasVisibleSurface)
    }

    func setPopoverVisible(_ visible: Bool) {
        let wasVisible = hasVisibleSurface
        isPopoverVisible = visible
        handleSurfaceVisibilityTransition(wasVisible: wasVisible, isNowVisible: hasVisibleSurface)
    }

    private func handleSurfaceVisibilityTransition(wasVisible: Bool, isNowVisible: Bool) {
        if isNowVisible {
            refreshAppMemory()
            launchAtLoginEnabled = SystemMetrics.isLaunchAtLoginEnabled
            if !wasVisible {
                startLiveStreams()
                updateLogStreamForTab()
                Task { await refreshCoreSnapshot() }
            }
        } else if wasVisible {
            if showMenuBarSpeed && isConnected {
                // Keep lightweight traffic stream alive for Menu Bar speed; stop connections & logs
                stopConnectionsPolling()
                stopLogStream()
            } else {
                stopLiveStreams()
                stopLogStream()
            }
            SystemMetrics.reclaimIdleHeapMemory()
            refreshAppMemory()
        }
    }

    private func updateTrafficStreamNeed() {
        if needsTrafficStream && isConnected {
            startLiveStreams()
        } else if !needsTrafficStream {
            stopLiveStreams()
            stopLogStream()
        }
    }

    func shutdown() {
        guard !didShutdown else { return }
        didShutdown = true
        hotKeyManager.unregisterAll()
        updater.stop()
        subAutoUpdateTask?.cancel()
        subAutoUpdateTask = nil
        pathDebounceTask?.cancel()
        pathDebounceTask = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        stopLiveStreams()
        stopLogStream()
        if let s = sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(s)
            sleepObserver = nil
        }
        if let w = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(w)
            wakeObserver = nil
        }
        if standaloneManager.isRunning {
            standaloneManager.stop(restoreSystemProxy: true)
        }
    }

    // MARK: - Connection Management

    func connectInitial() async {
        // 1. Try all reachable Unix sockets in priority order (skipping stale dead socket files)
        let socketEndpoints = await Task.detached(priority: .userInitiated) {
            MihomoClient.discoverActiveEndpoints()
        }.value

        for endpoint in socketEndpoints {
            if await attach(to: endpoint, silent: true) {
                await checkExitPurity(includeMatrix: true)
                return
            }
        }

        // 2. Fallback to common loopback HTTP controller ports
        for port in [9097, 9090] {
            let endpoint = ControllerEndpoint.http(host: "127.0.0.1", port: port, secret: nil)
            if await attach(to: endpoint, silent: true) {
                await checkExitPurity(includeMatrix: true)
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
            await checkExitPurity(includeMatrix: true)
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
            // Wait up to 3.0s for controller endpoint to come up (labeled loop breaks immediately once ready)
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
                await checkExitPurity(includeMatrix: true)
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

    /// Returns the parent Selector group that owns an auto group (`Fallback` / `URLTest`).
    func owningSelectorGroup(for group: MihomoProxyNode) -> MihomoProxyNode? {
        guard group.type.lowercased() != "selector" else { return nil }
        return orderedGroups.first { candidate in
            candidate.type.lowercased() == "selector"
                && (candidate.all?.contains(group.name) == true)
        }
    }

    /// Returns the parent Selector group that owns an auto group (`Fallback` / `URLTest`) and contains `node`.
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

    /// Refreshes the 4 curated picks (keeps speed-analyzed results when already analyzed, otherwise uses system recommendation).
    func syncSmartPickedNodesIfNeeded(useLatency: Bool? = nil) {
        let shouldUseLatency = useLatency ?? (lastSmartAnalysisAt != nil)
        smartPickedNodes = NodeRecommender.pickTopFour(
            groups: orderedGroups,
            allProxies: allProxies,
            useLatency: shouldUseLatency
        )
    }

    /// Tests all candidate leaf nodes concurrently, picks the top 4 optimal nodes (2 AI + 2 Daily),
    /// applies the #1 winners to each channel automatically, and switches Nodes tab to the clean 4-card showcase.
    func runSmartAnalyzeAndSelect() async {
        guard let client, !isAnalyzingNodes else { return }
        isAnalyzingNodes = true
        defer { isAnalyzingNodes = false }

        // Collect all unique concrete leaf nodes across groups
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

        // Refresh latest delays from Mihomo
        if let snap = try? await client.fetchProxies() {
            self.allProxies = snap.proxies
            self.providerNames = snap.providerNames
            self.orderedGroups = Self.buildOrderedGroups(from: snap.proxies)
        }

        // Compute top 4 using freshly measured latency + channel role
        let picked = NodeRecommender.pickTopFour(
            groups: orderedGroups,
            allProxies: allProxies,
            useLatency: true
        )

        // Apply primary winners to their owning Selector groups
        var appliedSummary: [String] = []
        for item in picked where item.role.isPrimary {
            if let group = orderedGroups.first(where: { $0.name == item.targetGroupName }),
               group.type.lowercased() == "selector" {
                if group.all?.contains(item.nodeName) == true {
                    try? await client.selectProxy(group: group.name, node: item.nodeName)
                    appliedSummary.append(item.nodeName)
                }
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

        if appliedSummary.isEmpty {
            showToast("智能分析完成：已为您精选 \(picked.count) 个核心节点")
        } else {
            showToast("智能分析完成：已自动切换最优线路（\(appliedSummary.joined(separator: " / "))）")
        }

        Task { await self.checkExitPurity(includeMatrix: false) }
    }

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

    func refreshRuleProviders() async {
        guard let client else { return }
        if let providers = try? await client.fetchRuleProviders() {
            self.ruleProviders = providers
        }
    }

    func updateAllRuleProviders() async {
        guard let client, !isUpdatingRuleProviders else { return }
        isUpdatingRuleProviders = true
        defer { isUpdatingRuleProviders = false }

        if ruleProviders.isEmpty {
            await refreshRuleProviders()
        }
        guard !ruleProviders.isEmpty else {
            showToast("未发现可更新的规则集", isError: true)
            return
        }
        var updated = 0
        for p in ruleProviders {
            if (try? await client.updateRuleProvider(name: p.name)) != nil {
                updated += 1
            }
        }
        await refreshRuleProviders()
        showToast("已更新 \(updated)/\(ruleProviders.count) 个规则集")
    }

    func exportFullBackupData() throws -> Data {
        let subEntries: [FullBackupBundle.SubscriptionBackupEntry] = subscriptions.map { sub in
            let yaml = sub.url.isEmpty ? (try? String(contentsOfFile: sub.localPath, encoding: .utf8)) : nil
            return FullBackupBundle.SubscriptionBackupEntry(name: sub.name, url: sub.url, localYAML: yaml)
        }
        let bundle = FullBackupBundle(
            version: 1,
            exportedAt: Date(),
            preferredCore: preferredCore,
            customRules: customRules,
            rulePolicy: rulePolicy,
            subscriptions: subEntries,
            ipDriftGuardEnabled: ipDriftGuardEnabled,
            maskIPAddresses: maskIPAddresses,
            showMenuBarSpeed: showMenuBarSpeed,
            subscriptionAutoUpdate: subscriptionAutoUpdate
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(bundle)
    }

    func importFullBackupData(_ data: Data) async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let bundle = try decoder.decode(FullBackupBundle.self, from: data)
        withAnimation(AetherTheme.springSnappy) {
            self.preferredCore = bundle.preferredCore
            self.customRules = bundle.customRules
            self.rulePolicy = bundle.rulePolicy
            self.ipDriftGuardEnabled = bundle.ipDriftGuardEnabled
            self.maskIPAddresses = bundle.maskIPAddresses
            self.showMenuBarSpeed = bundle.showMenuBarSpeed
            self.subscriptionAutoUpdate = bundle.subscriptionAutoUpdate
        }
        saveCustomRules()
        saveRulePolicy()

        var restoredCount = 0
        for entry in bundle.subscriptions {
            if !entry.url.isEmpty {
                if !subscriptions.contains(where: { $0.url == entry.url }) {
                    if let downloaded = try? await standaloneManager.downloadSubscription(
                        name: entry.name,
                        urlString: entry.url,
                        proxyPortFallback: activeProxyFallbackPort
                    ) {
                        subscriptions.append(downloaded)
                        restoredCount += 1
                    }
                }
            } else if let rawYAML = entry.localYAML, !rawYAML.isEmpty {
                let id = UUID()
                let fileURL = standaloneManager.profilesDir.appendingPathComponent("\(id.uuidString).yaml")
                try? Data(rawYAML.utf8).write(to: fileURL, options: .atomic)
                subscriptions.append(SubscriptionProfile(id: id, name: entry.name, url: "", localPath: fileURL.path, updatedAt: Date()))
                restoredCount += 1
            }
        }
        if selectedSubscriptionID == nil { selectedSubscriptionID = subscriptions.first?.id }
        saveSubscriptions()
        showToast("已恢复完整备份（\(bundle.customRules.count) 条规则、\(restoredCount) 个新订阅）")
    }

    func importLocalYAML(from url: URL) async {
        do {
            let profile = try await standaloneManager.importLocalYAMLFile(from: url)
            subscriptions.append(profile)
            selectedSubscriptionID = profile.id
            saveSubscriptions()
            showToast("已导入本地配置：\(profile.name)")
        } catch {
            showToast("导入本地 YAML 失败：\(error.localizedDescription)", isError: true)
        }
    }

    func handleIncomingURL(_ incomingURL: URL) async {
        guard let parsed = DNSLogParser.parseSubscriptionURLScheme(incomingURL) else {
            return
        }
        do {
            try await addSubscription(name: parsed.name ?? "", url: parsed.url)
        } catch {
            showToast("链接导入订阅失败：\(error.localizedDescription)", isError: true)
        }
    }

    func exportRulesBackupData() throws -> Data {
        let bundle = RulesBackupBundle(
            version: 1,
            exportedAt: Date(),
            customRules: customRules,
            rulePolicy: rulePolicy
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(bundle)
    }

    func importRulesBackupData(_ data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let bundle = try decoder.decode(RulesBackupBundle.self, from: data)
        withAnimation(AetherTheme.springSnappy) {
            self.customRules = bundle.customRules
            self.rulePolicy = bundle.rulePolicy
        }
        saveCustomRules()
        saveRulePolicy()
        showToast("已导入 \(bundle.customRules.count) 条规则与策略（点击「立即应用」生效）")
    }

    func loadSanitizedRuntimeYAML() -> String {
        let candidatePaths: [String] = [
            isUsingAetherDaemon ? DaemonManager.runtimeConfigPath : "",
            standaloneManager.runtimeDir.appendingPathComponent("config.yaml").path,
            DaemonManager.runtimeConfigPath
        ].filter { !$0.isEmpty }

        for path in candidatePaths {
            if let raw = try? String(contentsOfFile: path, encoding: .utf8), !raw.isEmpty {
                return DualChannelConfigGenerator.sanitizeYAMLForDisplay(raw)
            }
        }
        return "# 当前未找到本地运行态 config.yaml（可能正在接管外部客户端内核）"
    }

    func buildSanitizedDiagnosticsReport() -> String {
        let now = ISO8601DateFormatter().string(from: Date())
        let aiExit = purityReport.map { "\(IPMasker.mask($0.ip)) (\($0.countryCode), score: \($0.fraudScore.map(String.init) ?? "N/A"), consistent: \($0.isIPConsistent))" } ?? "N/A"
        let lines: [String] = [
            "=== Aether Sanitized Diagnostics ===",
            "Timestamp: \(now)",
            "App Version: v\(updater.currentVersion)",
            "Core Version: \(coreVersion)",
            "Endpoint: \(endpointLabel)",
            "Engine Mode: \(isUsingAetherDaemon ? "Aether TUN Daemon" : (isUsingStandaloneEngine ? "Standalone" : "Attach"))",
            "Proxy Mode: \(proxyMode.rawValue)",
            "TUN Enabled: \(isTunEnabled) (stack: \(runtimeConfig?.tun?.stack ?? "none"), strict-route: \(isStrictRoute))",
            "Sniffer: \(isSnifferEnabled), IPv6 Blocked: \(isIPv6Blocked), Enforce TLS Verify: \(rulePolicy.enforceTLSValidation)",
            "Insecure TLS Nodes (skip-cert-verify): \(leakAudit?.insecureTLSNodeCount ?? 0)",
            "Memory Footprint: App \(String(format: "%.1f MB", appMemoryMB)), Core \(coreMemoryMB.map { String(format: "%.1f MB", $0) } ?? "N/A")",
            "AI Exit (masked): \(aiExit)",
            "AI Channel Leaf: \(aiChannelLeafName) (\(aiChannelDelay.map { "\($0)ms" } ?? "N/A"))",
            "Daily Channel Leaf: \(dailyChannelLeafName) (\(dailyChannelDelay.map { "\($0)ms" } ?? "N/A"))",
            "Custom Rules Count: \(customRules.count) (enabled: \(customRules.filter(\.enabled).count))",
            "Active Connections: \(connections.count)",
            "Rule Providers: \(ruleProviders.map { "\($0.name)(\($0.ruleCount ?? 0))" }.joined(separator: ", "))",
            "",
            "--- Recent Kernel Warnings/Errors ---",
            logEntries
                .filter { $0.type.lowercased() == "warning" || $0.type.lowercased() == "error" }
                .suffix(25)
                .map { "[\($0.type.uppercased())] \($0.payload)" }
                .joined(separator: "\n")
        ]
        return lines.joined(separator: "\n")
    }

    func flushFakeIPCache() async {
        guard let client else {
            showToast("未连接到内核", isError: true)
            return
        }
        do {
            try await client.flushFakeIPCache()
            showToast("已清空 Fake-IP 与 DNS 缓存")
        } catch {
            showToast("清理缓存失败：\(error.localizedDescription)", isError: true)
        }
    }

    func copyShellProxyCommand() {
        let port = runtimeConfig?.mixedPort ?? StandaloneEngineManager.defaultMixedPort
        _ = SystemMetrics.copyShellProxyCommand(port: port)
        showToast("已复制终端代理命令（端口 \(port)）")
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try SystemMetrics.setLaunchAtLogin(enabled)
            launchAtLoginEnabled = SystemMetrics.isLaunchAtLoginEnabled
            showToast(enabled ? "已开启开机自启" : "已关闭开机自启")
        } catch {
            launchAtLoginEnabled = SystemMetrics.isLaunchAtLoginEnabled
            showToast("开机自启设置失败（需在 Aether.app 中运行）", isError: true)
        }
    }

    // MARK: - Custom AI Rules & Visual Policy Management

    /// Sanitizes and validates user-entered custom rule values so invalid characters never break Mihomo YAML.
    static func sanitizeRuleValue(_ raw: String, type: CustomRuleMatchType) -> String? {
        var value = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: ",", with: "")
        guard !value.isEmpty else { return nil }

        switch type {
        case .domain, .domainSuffix:
            if value.contains("://"), let url = URL(string: value), let host = url.host, !host.isEmpty {
                value = host
            } else if let slash = value.firstIndex(of: "/") {
                value = String(value[..<slash])
            }
            if value.hasPrefix("*.") { value = String(value.dropFirst(2)) }
            if value.hasPrefix(".") { value = String(value.dropFirst()) }
            value = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !value.isEmpty, !value.contains(" ") else { return nil }
            return value

        case .ipCIDR:
            if !value.contains("/") {
                if CIDRMatcher.isValidIPv4(value) { return "\(value)/32" }
                if CIDRMatcher.isValidIPv6(value) { return "\(value)/128" }
                return nil
            }
            guard CIDRMatcher.isValidCIDR(value) else { return nil }
            return value

        case .domainKeyword, .processName:
            return value
        }
    }

    func addCustomRule(matchType: CustomRuleMatchType, value: String, target: CustomRuleTarget, applyImmediately: Bool = false) async {
        guard let cleaned = Self.sanitizeRuleValue(value, type: matchType) else {
            showToast(matchType == .ipCIDR ? "IP 网段格式无效（例如 192.168.1.0/24）" : "规则内容格式无效，请检查输入", isError: true)
            return
        }

        if let idx = customRules.firstIndex(where: { $0.matchType == matchType && $0.value.caseInsensitiveCompare(cleaned) == .orderedSame }) {
            customRules[idx].target = target
            customRules[idx].enabled = true
        } else {
            customRules.insert(CustomRuleItem(matchType: matchType, value: cleaned, target: target, enabled: true), at: 0)
        }
        saveCustomRules()

        if applyImmediately && isConnected {
            await applyDualChannelHotReload()
            showToast("规则已生效：\(cleaned) → \(target.label)")
        } else {
            showToast("已加入规则列表（可点击底部「立即应用」或「放弃改动」）")
        }
    }

    func toggleCustomRule(id: UUID) {
        guard let idx = customRules.firstIndex(where: { $0.id == id }) else { return }
        customRules[idx].enabled.toggle()
        saveCustomRules()
    }

    func updateCustomRuleTarget(id: UUID, target: CustomRuleTarget) {
        guard let idx = customRules.firstIndex(where: { $0.id == id }) else { return }
        customRules[idx].target = target
        saveCustomRules()
    }

    func moveCustomRule(id: UUID, delta: Int) {
        guard let idx = customRules.firstIndex(where: { $0.id == id }) else { return }
        let targetIdx = idx + delta
        guard customRules.indices.contains(targetIdx) else { return }
        withAnimation(AetherTheme.springSnappy) {
            customRules.swapAt(idx, targetIdx)
        }
        saveCustomRules()
    }

    func removeCustomRule(id: UUID, applyImmediately: Bool = false) async {
        customRules.removeAll { $0.id == id }
        saveCustomRules()
        if applyImmediately && isConnected {
            await applyDualChannelHotReload()
        }
    }

    func updateRulePolicy(_ mutate: (inout RulePolicySettings) -> Void) {
        mutate(&rulePolicy)
        saveRulePolicy()
    }

    func discardPendingRuleChanges() {
        withAnimation(AetherTheme.springSnappy) {
            customRules = committedCustomRules
            rulePolicy = committedRulePolicy
        }
        saveCustomRules()
        saveRulePolicy()
        showToast("已还原未生效的改动")
    }

    func applyPendingRuleChanges() async {
        // Fast path: if only live-patchable settings (`mixedPort`, `allowLan`, `blockIPv6`) changed,
        // apply in-place via `PATCH /configs` without regenerating YAML or dropping connections!
        if isConnected,
           let client,
           customRules == committedCustomRules,
           rulePolicy.matchesStructuralConfig(committedRulePolicy) {
            do {
                let portChanged = rulePolicy.mixedPort != committedRulePolicy.mixedPort
                try await client.patchRuntimeSettings(
                    mixedPort: portChanged ? rulePolicy.mixedPort : nil,
                    allowLan: rulePolicy.allowLan != committedRulePolicy.allowLan ? rulePolicy.allowLan : nil,
                    ipv6: rulePolicy.blockIPv6 != committedRulePolicy.blockIPv6 ? !rulePolicy.blockIPv6 : nil
                )
                if portChanged && isUsingStandaloneEngine && proxyMode != .direct {
                    await standaloneManager.setSystemProxyEnabled(true, port: rulePolicy.mixedPort)
                }
                committedRulePolicy = rulePolicy
                await refreshCoreSnapshot()
                // Persist live-patched settings to disk config asynchronously so reboots keep the new port/LAN/IPv6
                Task { await self.persistCurrentConfigToDiskSilently() }
                showToast("已原地热更新配置（零断流）")
                return
            } catch {
                // Fall back to full reload if core rejects live patch
            }
        }
        await applyDualChannelHotReload()
        await refreshKernelRules()
    }

    func refreshKernelRules() async {
        guard let client else { return }
        isLoadingKernelRules = true
        defer { isLoadingKernelRules = false }
        if let rules = try? await client.fetchRules() {
            self.activeKernelRules = rules
        }
    }

    /// Simulates top-down rule matching against custom rules + built-in AI rules + active kernel rules.
    func simulateRuleMatch(input: String) -> RuleSimulationResult? {
        let q = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return nil }

        // 1. Check enabled custom rules (highest priority)
        for rule in customRules where rule.enabled {
            let v = rule.value.lowercased()
            let hit: Bool
            switch rule.matchType {
            case .domain: hit = (q == v)
            case .domainSuffix: hit = (q == v || q.hasSuffix("." + v))
            case .domainKeyword: hit = q.contains(v)
            case .ipCIDR: hit = (q == v || CIDRMatcher.matches(ip: q, cidr: v))
            case .processName: hit = (q == v)
            }
            if hit {
                return RuleSimulationResult(
                    query: input,
                    matchedRule: rule.mihomoRuleString,
                    targetChannel: rule.target.label,
                    sourceLabel: "自定义规则"
                )
            }
        }

        // 2. Check active kernel rules (Mihomo returns PascalCase like DomainSuffix / ProcessName)
        for rule in activeKernelRules {
            let t = rule.type.replacingOccurrences(of: "-", with: "").uppercased()
            let p = rule.payload.lowercased()
            let hit: Bool
            switch t {
            case "DOMAIN": hit = (q == p)
            case "DOMAINSUFFIX": hit = (q == p || q.hasSuffix("." + p))
            case "DOMAINKEYWORD": hit = q.contains(p)
            case "IPCIDR", "IPCIDR6": hit = (q == p || CIDRMatcher.matches(ip: q, cidr: p))
            case "PROCESSNAME": hit = (q == p)
            default: hit = false
            }
            if hit {
                return RuleSimulationResult(
                    query: input,
                    matchedRule: "\(rule.type),\(rule.payload)",
                    targetChannel: rule.proxy,
                    sourceLabel: "内核规则"
                )
            }
        }

        // 3. Built-in AI domains / processes fallback
        if DualChannelConfigGenerator.builtInAIDomains.contains(where: { q == $0.lowercased() || q.hasSuffix("." + $0.lowercased()) }) {
            return RuleSimulationResult(
                query: input,
                matchedRule: "内置 AI 防护域名清单",
                targetChannel: DualChannelConfigGenerator.aiChannelGroup,
                sourceLabel: "内置 AI 规则"
            )
        }
        if DualChannelConfigGenerator.builtInAIProcesses.contains(where: { q == $0.lowercased() }) {
            return RuleSimulationResult(
                query: input,
                matchedRule: "内置 AI 进程清单",
                targetChannel: DualChannelConfigGenerator.aiChannelGroup,
                sourceLabel: "内置 AI 规则"
            )
        }
        if q.hasSuffix(".cn") || q.hasSuffix(".local") || q.hasSuffix(".lan") {
            return RuleSimulationResult(
                query: input,
                matchedRule: "RULE-SET,china/private-domain",
                targetChannel: "DIRECT",
                sourceLabel: "国内/局域网规则集"
            )
        }
        return RuleSimulationResult(
            query: input,
            matchedRule: "MATCH（兜底规则）",
            targetChannel: DualChannelConfigGenerator.dailyChannelGroup,
            sourceLabel: "默认日常通道"
        )
    }

    /// Returns names of currently running user-facing macOS apps for easy process-rule picking.
    func runningAppProcessNames() -> [String] {
        let names = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { $0.executableURL?.lastPathComponent ?? $0.localizedName }
        return Array(Set(names)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    // MARK: - Exit IP Purity Verification + AI Reachability Matrix + IP Drift Guard

    var hasPurityAlert: Bool {
        if let report = purityReport, !report.isIPConsistent {
            return true
        }
        if let score = purityReport?.fraudScore, score > 35 {
            return true
        }
        return false
    }

    /// True when connected with an AI channel active, yet the selected node does not appear to be a US/residential node.
    var aiChannelIsResidentialWarning: Bool {
        guard isConnected, proxyMode != .direct, aiChannelGroupNode != nil else { return false }
        if let report = purityReport {
            return report.countryCode.uppercased() != "US"
        }
        let leaf = aiChannelLeafName
        guard !leaf.isEmpty, leaf != "未选择" else { return false }
        let keywords = ["家宽", "住宅", "ISP", "Static", "静态", "美国", "US", "🇺🇸", "America"]
        return !keywords.contains { leaf.localizedCaseInsensitiveContains($0) }
    }

    private var activeProbeProxyPort: Int? {
        guard isConnected, !isTunEnabled, proxyMode != .direct else { return nil }
        return runtimeConfig?.mixedPort ?? StandaloneEngineManager.defaultMixedPort
    }

    func checkExitPurity(includeMatrix: Bool = false) async {
        guard !isCheckingPurity else { return }
        isCheckingPurity = true
        purityError = nil
        defer { isCheckingPurity = false }

        if let report = await ExitProbeService.probeExitPurity(proxyPort: activeProbeProxyPort) {
            self.purityReport = report
            evaluateIPDrift(report: report)
        } else {
            self.purityError = "检测超时或无法连接出口检测节点"
        }

        if includeMatrix {
            await checkAIMatrix()
        }
    }

    func checkAIMatrix() async {
        guard !isCheckingMatrix else { return }
        isCheckingMatrix = true
        defer { isCheckingMatrix = false }
        self.aiMatrixResults = await ExitProbeService.probeAIMatrix(proxyPort: activeProbeProxyPort)
    }

    func probeAIUnlock(forNode nodeName: String) async {
        guard let client, !probingUnlockNodes.contains(nodeName) else { return }
        probingUnlockNodes.insert(nodeName)
        defer { probingUnlockNodes.remove(nodeName) }

        let report = await ExitProbeService.probeSingleNodeAIUnlock(nodeName: nodeName, client: client)
        nodeUnlockReports[nodeName] = report
        let okCount = report.results.filter(\.reachable).count
        showToast("「\(nodeName)」AI 解锁检测完成：\(okCount)/\(report.results.count) 项可用")
    }

    func performDNSLookup(domain: String, type: String = "A") async {
        let cleaned = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let client, !isDNSLookupBusy else { return }
        isDNSLookupBusy = true
        defer { isDNSLookupBusy = false }

        do {
            let resp = try await client.queryDNS(domain: cleaned, type: type)
            let answers = (resp.Answer ?? []).compactMap(\.data)
            let joined = answers.isEmpty ? "无记录 (Status \(resp.Status ?? -1))" : answers.joined(separator: ", ")
            let isFake = answers.contains { $0.hasPrefix("198.18.") || $0.hasPrefix("198.19.") }
            let record = DNSQueryRecord(
                domain: cleaned,
                recordType: type,
                answer: joined,
                upstream: isFake ? "Fake-IP Pool" : "Core DNS",
                isFakeIP: isFake,
                rawPayload: "query \(cleaned) \(type) -> \(joined)"
            )
            dnsQueryLogs.insert(record, at: 0)
            if dnsQueryLogs.count > maxDNSQueryLogs {
                dnsQueryLogs.removeLast(dnsQueryLogs.count - maxDNSQueryLogs)
            }
        } catch {
            showToast("DNS 查询失败：\(error.localizedDescription)", isError: true)
        }
    }

    func clearRecentConnections() {
        recentClosedConnections.removeAll()
    }

    func clearDNSQueryLogs() {
        dnsQueryLogs.removeAll()
    }

    func formattedIP(_ ip: String) -> String {
        maskIPAddresses ? IPMasker.mask(ip) : ip
    }

    func formattedHost(_ host: String) -> String {
        maskIPAddresses ? IPMasker.maskIfIP(host) : host
    }

    func toggleMaskIPAddresses() {
        withAnimation(AetherTheme.springSnappy) {
            maskIPAddresses.toggle()
        }
        showToast(maskIPAddresses ? "已开启 IP 打码保护" : "已显示完整 IP 地址")
    }

    func runLeakAudit() async {
        guard !isRunningLeakAudit else { return }
        isRunningLeakAudit = true
        defer { isRunningLeakAudit = false }

        await checkExitPurity(includeMatrix: true)

        let session = ExitProbeService.makeProbeSession(proxyPort: activeProbeProxyPort)
        defer { session.finishTasksAndInvalidate() }

        var ipv6Address: String?
        if let url = URL(string: "https://api6.ipify.org?format=text") {
            var req = URLRequest(url: url, timeoutInterval: 4)
            req.httpMethod = "GET"
            if let (data, resp) = try? await session.data(for: req),
               let code = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(code),
               let ipText = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               CIDRMatcher.isValidIPv6(ipText) {
                ipv6Address = ipText
            }
        }

        let insecureCount: Int
        if rulePolicy.enforceTLSValidation {
            insecureCount = 0
        } else if let src = locateSourceSubscriptionPath() {
            insecureCount = await DualChannelConfigGenerator.countInsecureTLSNodes(at: src)
        } else {
            insecureCount = 0
        }

        let dualIsolated: Bool?
        if let report = purityReport, let dailyIP = report.dailyIP, !dailyIP.isEmpty, dailyChannelGroupNode != nil {
            dualIsolated = (dailyIP != (report.claudeIP ?? report.ip))
        } else {
            dualIsolated = nil
        }

        let summary = LeakAuditSummary(
            checkedAt: Date(),
            ipv6Leaked: ipv6Address != nil,
            ipv6Address: ipv6Address,
            ipConsistent: purityReport?.isIPConsistent ?? true,
            fraudScore: purityReport?.fraudScore,
            tunActive: isTunEnabled,
            strictRoute: isStrictRoute,
            snifferActive: isSnifferEnabled,
            dualChannelIsolated: dualIsolated,
            insecureTLSNodeCount: insecureCount
        )
        self.leakAudit = summary
        if summary.ipv6Leaked {
            showToast("检测到 IPv6 连通，建议确认「禁止 IPv6」已开启", isError: true)
        } else if !summary.ipConsistent {
            showToast("体检警告：AI 出口存在 IP 不一致", isError: true)
        } else if insecureCount > 0 {
            showToast("体检通过，但订阅中有 \(insecureCount) 个节点关闭了 TLS 证书校验")
        } else {
            showToast("防泄露体检通过：IPv6 已阻断且出口一致")
        }
    }

    func clearExitHistory() {
        exitHistory.removeAll()
        UserDefaults.standard.removeObject(forKey: exitHistoryKey)
    }

    private func recordExitHistory(report: ExitPurityReport) {
        guard proxyMode != .direct else { return }
        let leaf = aiChannelLeafName
        if let first = exitHistory.first,
           first.ip == report.ip,
           first.nodeName == leaf,
           first.claudeConsistent == report.isIPConsistent,
           Date().timeIntervalSince(first.timestamp) < 600 {
            return
        }
        let rec = ExitHistoryRecord(
            ip: report.ip,
            countryCode: report.countryCode,
            city: report.city,
            organization: report.organization,
            fraudScore: report.fraudScore,
            claudeConsistent: report.isIPConsistent,
            nodeName: leaf
        )
        exitHistory.insert(rec, at: 0)
        if exitHistory.count > maxExitHistoryRecords {
            exitHistory.removeLast(exitHistory.count - maxExitHistoryRecords)
        }
        saveExitHistory()
    }

    private func evaluateIPDrift(report: ExitPurityReport) {
        // Never treat Direct mode local ISP IP as an AI exit drift or overwrite the baseline
        guard proxyMode != .direct else { return }

        recordExitHistory(report: report)

        let currentIP = report.claudeIP ?? report.ip
        defer {
            lastVerifiedAIExitIP = currentIP
            UserDefaults.standard.set(currentIP, forKey: lastAIExitIPKey)
        }

        guard ipDriftGuardEnabled else { return }

        if !report.isIPConsistent {
            let msg = "AI 出口 IP 不一致：IPPure(\(formattedIP(report.ip))) ≠ Claude(\(formattedIP(report.claudeIP ?? "?")))"
            showToast(msg, isError: true)
            postLocalNotification(title: "Aether 出口一致性告警", body: msg)
        } else if let prev = lastVerifiedAIExitIP, !prev.isEmpty, prev != currentIP {
            let msg = "AI 出口 IP 已变化：\(formattedIP(prev)) → \(formattedIP(currentIP))"
            showToast(msg, isError: true)
            postLocalNotification(title: "Aether AI 出口飘移提醒", body: msg)
        }
    }

    private func postLocalNotification(title: String, body: String) {
        // Guard against running via `swift run` without an .app bundle identifier
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            try? await center.add(req)
        }
    }

    // MARK: - Subscriptions

    var selectedSubscription: SubscriptionProfile? {
        subscriptions.first { $0.id == selectedSubscriptionID } ?? subscriptions.first
    }

    private var activeProxyFallbackPort: Int? {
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

    private func setupSubscriptionAutoUpdateTimer() {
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

    func deleteSubscription(_ profile: SubscriptionProfile) {
        // Only remove files owned inside Aether's profiles directory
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

    /// Finds the selected subscription YAML (or falls back to any available Clash Verge profile).
    func locateSourceSubscriptionPath() -> String? {
        if let sel = selectedSubscription, FileManager.default.fileExists(atPath: sel.localPath) {
            return sel.localPath
        }
        return standaloneManager.discoverFallbackClashVergeProfilePath()
    }

    /// Installs Aether's legitimate root LaunchDaemon with the selected core (Mihomo or Concord).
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
            await checkExitPurity(includeMatrix: true)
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

    /// Hot-applies the Dual-Channel config (with custom rules) to the currently connected core,
    /// AND persists it to disk so reboots keep the updated subscription & rules.
    func applyDualChannelHotReload(confirmedExternal: Bool = false) async {
        guard !isDaemonBusy else { return }
        guard let client else { return }
        guard let sourcePath = locateSourceSubscriptionPath() else {
            daemonFeedback = "未找到源订阅文件"
            showToast("未找到源订阅文件，请先添加订阅", isError: true)
            return
        }

        // Guard against silent destructive overwrite of an external Clash Verge / Mihomo core
        let isExternalCore = !isUsingAetherDaemon && !isUsingStandaloneEngine
        if isExternalCore && !confirmedExternal {
            pendingExternalReloadConfirmation = true
            return
        }

        isDaemonBusy = true
        daemonFeedback = nil
        defer { isDaemonBusy = false }

        do {
            // Back up current external runtime config snapshot before overwriting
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

            // Persist to daemon runtime config when writable (chown user:staff 600 by install-daemon.sh)
            if isUsingAetherDaemon {
                _ = daemonManager.persistRuntimeConfigIfWritable(yaml)
            }
            committedCustomRules = customRules
            committedRulePolicy = rulePolicy

            // Only close non-DIRECT proxy sessions so domestic/LAN/SSH DIRECT connections aren't disrupted
            if let snap = try? await client.fetchConnections() {
                for conn in (snap.connections ?? []) where conn.chains.first != "DIRECT" {
                    try? await client.closeConnection(id: conn.id)
                }
            }
            // Restart live streams cleanly because core reload resets long-lived sockets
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
            await checkExitPurity(includeMatrix: false)
            daemonFeedback = "双通道配置已热重载"
            showToast("双通道配置已更新")
        } catch {
            daemonFeedback = error.localizedDescription
            showToast("热重载失败：\(error.localizedDescription)", isError: true)
        }
    }

    /// Regenerates and persists the current runtime config to disk without triggering a core reload.
    private func persistCurrentConfigToDiskSilently() async {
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

    /// Cleanly removes Aether's LaunchDaemon with zero leftovers.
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
        // Concord on macOS manages full-route takeover via `auto-route` and omits `strict-route` in `/configs`
        if activeCoreKind == .concord && runtimeConfig?.tun?.enable == true {
            return (runtimeConfig?.tun?.autoRoute == true) && rulePolicy.strictRoute
        }
        return false
    }
    var isSnifferEnabled: Bool { runtimeConfig?.sniffing == true }
    var isIPv6Blocked: Bool { runtimeConfig?.ipv6 == false }

    // MARK: - Live Streams (Strictly gated by UI visibility, with auto-reconnect!)

    private func startLiveStreams() {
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

    private func stopConnectionsPolling() {
        connectionsTask?.cancel()
        connectionsTask = nil
    }

    private func stopLiveStreams() {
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

    private func updateLogStreamForTab() {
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

    private func stopLogStream() {
        logsTask?.cancel()
        logsTask = nil
        currentLogStreamLevel = nil
    }

    private func refreshConnectionsOnce() async {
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

            // Record newly closed connections into the lightweight in-memory ring buffer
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

    private func refreshAppMemory() {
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

    // MARK: - Network Interface Path Monitor (Ethernet ↔ Wi-Fi resilience)

    private func setupNetworkPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let ifaceNames = path.availableInterfaces
                .filter { $0.type != .other && $0.type != .loopback }
                .map(\.name)
                .sorted()
                .joined(separator: ",")
            let sig = "\(path.status)|\(ifaceNames)"
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.lastNetworkSignature == nil {
                    self.lastNetworkSignature = sig
                    return
                }
                guard self.lastNetworkSignature != sig else { return }
                self.lastNetworkSignature = sig
                guard path.status == .satisfied else { return }

                self.pathDebounceTask?.cancel()
                self.pathDebounceTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(1.8))
                    guard let self, !Task.isCancelled else { return }
                    if self.isUsingStandaloneEngine {
                        await self.standaloneManager.migrateSystemProxyIfNetworkChanged(proxyEnabled: self.proxyMode != .direct)
                    }
                    if self.isConnected && self.ipDriftGuardEnabled && self.proxyMode != .direct {
                        await self.checkExitPurity(includeMatrix: false)
                    }
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.jisoo.aether.nwpath", qos: .utility))
        self.pathMonitor = monitor
    }

    // MARK: - Sleep / Wake Resilience

    private func setupSleepWakeObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        sleepObserver = nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.stopLiveStreams()
                self?.stopLogStream()
            }
        }
        wakeObserver = nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                try? await Task.sleep(for: .seconds(1.8))
                await self.refreshCoreSnapshot()
                if self.needsTrafficStream {
                    self.startLiveStreams()
                    self.updateLogStreamForTab()
                }
                if self.ipDriftGuardEnabled && self.proxyMode != .direct {
                    await self.checkExitPurity(includeMatrix: false)
                }
                await self.autoUpdateSubscriptionsIfDue()
            }
        }
    }

    private static func buildOrderedGroups(from proxies: [String: MihomoProxyNode]) -> [MihomoProxyNode] {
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

    private func loadSubscriptions() {
        guard let data = UserDefaults.standard.data(forKey: subscriptionsKey),
              let saved = try? JSONDecoder().decode([SubscriptionProfile].self, from: data) else {
            return
        }
        self.subscriptions = saved
        if let savedIDStr = UserDefaults.standard.string(forKey: selectedSubKey),
           let savedUUID = UUID(uuidString: savedIDStr),
           saved.contains(where: { $0.id == savedUUID }) {
            self.selectedSubscriptionID = savedUUID
        } else {
            self.selectedSubscriptionID = saved.first?.id
        }
    }

    private func saveSubscriptions() {
        if let data = try? JSONEncoder().encode(subscriptions) {
            UserDefaults.standard.set(data, forKey: subscriptionsKey)
        }
    }

    static let defaultCustomRules: [CustomRuleItem] = [
        CustomRuleItem(matchType: .processName, value: "WeChat", target: .direct),
        CustomRuleItem(matchType: .processName, value: "QQ", target: .direct),
        CustomRuleItem(matchType: .processName, value: "Feishu", target: .direct),
        CustomRuleItem(matchType: .domainSuffix, value: "weixin.qq.com", target: .direct),
        CustomRuleItem(matchType: .domainSuffix, value: "qq.com", target: .direct),
        CustomRuleItem(matchType: .domainSuffix, value: "github.com", target: .daily)
    ]

    func restoreDefaultCustomRules() {
        var merged = customRules
        for item in Self.defaultCustomRules {
            let exists = merged.contains {
                $0.matchType == item.matchType && $0.value.caseInsensitiveCompare(item.value) == .orderedSame
            }
            if !exists {
                merged.append(item)
            }
        }
        withAnimation(AetherTheme.springSnappy) {
            customRules = merged
        }
        saveCustomRules()
        showToast("已补充默认直连与常用规则（点击底部「立即应用」生效）")
    }

    private func loadCustomRules() {
        if let data = UserDefaults.standard.data(forKey: customRulesKey),
           let saved = try? JSONDecoder().decode([CustomRuleItem].self, from: data),
           !saved.isEmpty {
            self.customRules = saved
            self.committedCustomRules = saved
            UserDefaults.standard.set(true, forKey: defaultRulesSeededKey)
            return
        }

        // First launch or empty rules: pre-populate practical WeChat/QQ/Feishu direct + GitHub defaults once
        if !UserDefaults.standard.bool(forKey: defaultRulesSeededKey) {
            UserDefaults.standard.set(true, forKey: defaultRulesSeededKey)
            self.customRules = Self.defaultCustomRules
            self.committedCustomRules = []
            saveCustomRules()
        }
    }

    private func saveCustomRules() {
        if let data = try? JSONEncoder().encode(customRules) {
            UserDefaults.standard.set(data, forKey: customRulesKey)
        }
    }

    private func loadRulePolicy() {
        guard let data = UserDefaults.standard.data(forKey: rulePolicyKey),
              let saved = try? JSONDecoder().decode(RulePolicySettings.self, from: data) else {
            return
        }
        self.rulePolicy = saved
        self.committedRulePolicy = saved
    }

    private func saveRulePolicy() {
        if let data = try? JSONEncoder().encode(rulePolicy) {
            UserDefaults.standard.set(data, forKey: rulePolicyKey)
        }
    }

    private func loadExitHistory() {
        guard let data = UserDefaults.standard.data(forKey: exitHistoryKey),
              let saved = try? JSONDecoder().decode([ExitHistoryRecord].self, from: data) else {
            return
        }
        self.exitHistory = saved
    }

    private func saveExitHistory() {
        if let data = try? JSONEncoder().encode(exitHistory) {
            UserDefaults.standard.set(data, forKey: exitHistoryKey)
        }
    }
}
