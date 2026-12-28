import Foundation
import AppKit
import SwiftUI
import Observation
import Network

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
    var lastConnectionBytes: [String: (down: Int64, up: Int64)] = [:]
    var previousConnectionsByID: [String: MihomoConnection] = [:]
    var lastConnectionsFetchTime: Date?
    var lastAppliedYAMLHash: String?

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
    let hotKeyManager = GlobalHotKeyManager()
    var globalHotKeysEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(globalHotKeysEnabled, forKey: globalHotKeysKey)
            hotKeyManager.setEnabled(globalHotKeysEnabled)
        }
    }
    var onShowMainWindowRequested: (() -> Void)?

    // MARK: - Internal Collaborators & Tasks (Shared across ProxyStore+* extensions)
    var client: MihomoClient?
    let standaloneManager = StandaloneEngineManager()
    let daemonManager = DaemonManager()
    var trafficTask: Task<Void, Never>?
    var connectionsTask: Task<Void, Never>?
    var logsTask: Task<Void, Never>?
    var currentLogStreamLevel: String?
    var toastTask: Task<Void, Never>?
    var subAutoUpdateTask: Task<Void, Never>?
    var pathMonitor: NWPathMonitor?
    var pathDebounceTask: Task<Void, Never>?
    var lastNetworkSignature: String?
    var sleepObserver: NSObjectProtocol?
    var wakeObserver: NSObjectProtocol?
    var didShutdown = false

    let maxHistoryPoints = 44
    let maxLogEntries = 400
    let maxRecentClosedConnections = 300
    let maxDNSQueryLogs = 300
    let maxExitHistoryRecords = 20

    let subscriptionsKey = "aether.subscriptions.v1"
    let selectedSubKey = "aether.selectedSubscriptionID.v1"
    let initialSubImportDoneKey = "aether.initialSubImportDone.v1"
    let customRulesKey = "aether.customRules.v1"
    let defaultRulesSeededKey = "aether.defaultRulesSeeded.v1"
    let rulePolicyKey = "aether.rulePolicy.v1"
    let ipDriftGuardKey = "aether.ipDriftGuard.v1"
    let maskIPKey = "aether.maskIPAddresses.v1"
    let showMenuBarSpeedKey = "aether.showMenuBarSpeed.v1"
    let subAutoUpdateKey = "aether.subAutoUpdateInterval.v1"
    let lastAIExitIPKey = "aether.lastAIExitIP.v1"
    let exitHistoryKey = "aether.exitHistory.v1"
    let smartNodeModeKey = "aether.smartNodeMode.v1"
    let preferredCoreKey = "aether.preferredCore.v1"
    let globalHotKeysKey = "aether.globalHotKeys.v1"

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
                        await self.checkExitPurity(includeMatrix: false, includeClaudeTrace: false)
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
                    await self.checkExitPurity(includeMatrix: false, includeClaudeTrace: false)
                }
                await self.autoUpdateSubscriptionsIfDue()
            }
        }
    }

    // MARK: - Persistence Helpers

    func loadSubscriptions() {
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

    func saveSubscriptions() {
        if let data = try? JSONEncoder().encode(subscriptions) {
            UserDefaults.standard.set(data, forKey: subscriptionsKey)
        }
    }

    func loadCustomRules() {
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

    func saveCustomRules() {
        if let data = try? JSONEncoder().encode(customRules) {
            UserDefaults.standard.set(data, forKey: customRulesKey)
        }
    }

    func loadRulePolicy() {
        guard let data = UserDefaults.standard.data(forKey: rulePolicyKey),
              let saved = try? JSONDecoder().decode(RulePolicySettings.self, from: data) else {
            return
        }
        self.rulePolicy = saved
        self.committedRulePolicy = saved
    }

    func saveRulePolicy() {
        if let data = try? JSONEncoder().encode(rulePolicy) {
            UserDefaults.standard.set(data, forKey: rulePolicyKey)
        }
    }

    func loadExitHistory() {
        guard let data = UserDefaults.standard.data(forKey: exitHistoryKey),
              let saved = try? JSONDecoder().decode([ExitHistoryRecord].self, from: data) else {
            return
        }
        self.exitHistory = saved
    }

    func saveExitHistory() {
        if let data = try? JSONEncoder().encode(exitHistory) {
            UserDefaults.standard.set(data, forKey: exitHistoryKey)
        }
    }
}
