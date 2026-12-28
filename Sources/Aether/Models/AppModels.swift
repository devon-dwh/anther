import Foundation

enum ProxyMode: String, CaseIterable, Identifiable, Sendable {
    case rule = "rule"
    case global = "global"
    case direct = "direct"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .rule: return "规则"
        case .global: return "全局"
        case .direct: return "直连"
        }
    }

    var icon: String {
        switch self {
        case .rule: return "arrow.triangle.branch"
        case .global: return "globe"
        case .direct: return "bolt.horizontal"
        }
    }
}

enum EngineMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case attach = "attach"
    case standalone = "standalone"

    var id: String { rawValue }
}

/// Supported proxy core engines for Aether's dual-core architecture.
enum CoreKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case mihomo = "mihomo"
    case concord = "concord"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .mihomo: return "Mihomo"
        case .concord: return "Concord"
        }
    }

    var badgeText: String {
        switch self {
        case .mihomo: return "Go · 主力"
        case .concord: return "Rust · 实验"
        }
    }

    var tagline: String {
        switch self {
        case .mihomo: return "经典稳定，生态与防封首选"
        case .concord: return "轻量实验内核，内存更低"
        }
    }

    var githubRepo: String {
        switch self {
        case .mihomo: return "MetaCubeX/mihomo"
        case .concord: return "concord-net/concord"
        }
    }

    var binaryName: String { rawValue }
}

/// How Aether generates runtime config from a user's subscription YAML.
enum ConfigHostingMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case dualChannel = "dualChannel"
    case preserveGroups = "preserveGroups"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .dualChannel: return "AI 双通道托管"
        case .preserveGroups: return "保留原订阅分组"
        }
    }

    var description: String {
        switch self {
        case .dualChannel: return "自动拆分「反重力·AI」与「日常海外」双通道，适合防封号开箱即用"
        case .preserveGroups: return "保留机场原有代理组结构，仅注入安全 DNS、防泄露防护与自定义规则"
        }
    }
}

enum AIMatrixStatus: String, Codable, Equatable, Sendable {
    case available
    case unsupportedRegion
    case blocked
    case timeout
    case failed

    var label: String {
        switch self {
        case .available: return "可用"
        case .unsupportedRegion: return "地区受限"
        case .blocked: return "风控拦截"
        case .timeout: return "超时"
        case .failed: return "不可达"
        }
    }

    var isUsable: Bool { self == .available }
}

struct NodeUnlockReport: Identifiable, Equatable, Sendable {
    var id: String { nodeName }
    let nodeName: String
    let checkedAt: Date
    let results: [AIMatrixResult]
    let exitIP: String?
    let countryCode: String?
    let isResidential: Bool?
}

struct ClosedConnectionRecord: Identifiable, Equatable, Sendable {
    let id: String
    let host: String
    let process: String?
    let rule: String
    let chain: String
    let upload: Int64
    let download: Int64
    let startedAt: String
    let closedAt: Date
    let network: String
}

struct DNSQueryRecord: Identifiable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let domain: String
    let recordType: String
    let answer: String
    let upstream: String
    let isFakeIP: Bool
    let rawPayload: String

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        domain: String,
        recordType: String,
        answer: String,
        upstream: String,
        isFakeIP: Bool,
        rawPayload: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.domain = domain
        self.recordType = recordType
        self.answer = answer
        self.upstream = upstream
        self.isFakeIP = isFakeIP
        self.rawPayload = rawPayload
    }
}

enum SidebarTab: String, CaseIterable, Identifiable, Sendable {
    case overview = "概览"
    case nodes = "节点"
    case connections = "连接"
    case rules = "规则"
    case logs = "日志"
    case engine = "内核与订阅"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "waveform.path.ecg"
        case .nodes: return "square.grid.2x2"
        case .connections: return "point.3.connected.trianglepath.dotted"
        case .rules: return "slider.horizontal.3"
        case .logs: return "text.alignleft"
        case .engine: return "cpu"
        }
    }
}

enum NodeSortOrder: String, CaseIterable, Identifiable, Sendable {
    case original = "默认"
    case latencyAsc = "延迟升序"

    var id: String { rawValue }
}

enum CustomRuleMatchType: String, CaseIterable, Identifiable, Codable, Sendable {
    case domainSuffix = "DOMAIN-SUFFIX"
    case domain = "DOMAIN"
    case domainKeyword = "DOMAIN-KEYWORD"
    case ipCIDR = "IP-CIDR"
    case processName = "PROCESS-NAME"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .domainSuffix: return "域名后缀"
        case .domain: return "精确域名"
        case .domainKeyword: return "关键词"
        case .ipCIDR: return "IP 网段"
        case .processName: return "应用进程"
        }
    }

    var placeholder: String {
        switch self {
        case .domainSuffix: return "例如 github.com（含子域名）"
        case .domain: return "例如 api.openai.com"
        case .domainKeyword: return "例如 anthropic"
        case .ipCIDR: return "例如 192.168.1.0/24"
        case .processName: return "例如 Cursor 或从右侧选择应用"
        }
    }
}

enum CustomRuleTarget: String, CaseIterable, Identifiable, Codable, Sendable {
    case ai = "ai"
    case daily = "daily"
    case direct = "direct"
    case reject = "reject"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ai: return "反重力·AI"
        case .daily: return "日常海外"
        case .direct: return "直连"
        case .reject: return "阻断"
        }
    }

    var mihomoTarget: String {
        switch self {
        case .ai: return DualChannelConfigGenerator.aiChannelGroup
        case .daily: return DualChannelConfigGenerator.dailyChannelGroup
        case .direct: return "DIRECT"
        case .reject: return "REJECT"
        }
    }
}

struct CustomRuleItem: Codable, Identifiable, Equatable, Sendable {
    var id: UUID = UUID()
    var matchType: CustomRuleMatchType
    var value: String
    var target: CustomRuleTarget
    var enabled: Bool = true

    init(id: UUID = UUID(), matchType: CustomRuleMatchType, value: String, target: CustomRuleTarget, enabled: Bool = true) {
        self.id = id
        self.matchType = matchType
        self.value = value
        self.target = target
        self.enabled = enabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        self.matchType = try c.decode(CustomRuleMatchType.self, forKey: .matchType)
        self.value = try c.decode(String.self, forKey: .value)
        self.target = try c.decode(CustomRuleTarget.self, forKey: .target)
        self.enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
    }

    var mihomoRuleString: String {
        if matchType == .ipCIDR {
            let ruleType = value.contains(":") ? "IP-CIDR6" : "IP-CIDR"
            return "\(ruleType),\(value),\(target.mihomoTarget),no-resolve"
        }
        return "\(matchType.rawValue),\(value),\(target.mihomoTarget)"
    }
}

enum AIChannelStrategy: String, CaseIterable, Identifiable, Codable, Sendable {
    case manual = "select"
    case fallback = "fallback"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .manual: return "手动锁定单节点（推荐）"
        case .fallback: return "故障转移（断联自动切）"
        }
    }
}

enum TunStackMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case mixed = "mixed"
    case system = "system"
    case gvisor = "gvisor"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mixed: return "Mixed（推荐）"
        case .system: return "System（极速）"
        case .gvisor: return "gVisor（高兼容）"
        }
    }
}

enum SubscriptionAutoUpdateInterval: Int, CaseIterable, Identifiable, Codable, Sendable {
    case off = 0
    case every12Hours = 12
    case every24Hours = 24

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .off: return "关闭"
        case .every12Hours: return "每 12 小时"
        case .every24Hours: return "每 24 小时"
        }
    }
}

/// Visual anti-leak & core routing policy settings persisted by Aether.
struct RulePolicySettings: Codable, Equatable, Sendable {
    var blockQUIC: Bool = true
    var blockDoH: Bool = true
    var blockIPv6: Bool = true
    var snifferEnabled: Bool = true
    var strictRoute: Bool = true
    var enforceTLSValidation: Bool = false
    var routeAllGoogleToAI: Bool = false
    var allowLan: Bool = false
    var mixedPort: Int = 7890
    var aiNodeFilterPattern: String = ""
    var dailyNodeFilterPattern: String = ""
    var aiStrategy: AIChannelStrategy = .manual
    var hostingMode: ConfigHostingMode = .dualChannel
    var tunStack: TunStackMode = .mixed
    var extraFakeIPFilters: [String] = []
    var extraRouteExcludeCIDRs: [String] = []
    var advancedMergeYAML: String = ""

    init(
        blockQUIC: Bool = true,
        blockDoH: Bool = true,
        blockIPv6: Bool = true,
        snifferEnabled: Bool = true,
        strictRoute: Bool = true,
        enforceTLSValidation: Bool = false,
        routeAllGoogleToAI: Bool = false,
        allowLan: Bool = false,
        mixedPort: Int = 7890,
        aiNodeFilterPattern: String = "",
        dailyNodeFilterPattern: String = "",
        aiStrategy: AIChannelStrategy = .manual,
        hostingMode: ConfigHostingMode = .dualChannel,
        tunStack: TunStackMode = .mixed,
        extraFakeIPFilters: [String] = [],
        extraRouteExcludeCIDRs: [String] = [],
        advancedMergeYAML: String = ""
    ) {
        self.blockQUIC = blockQUIC
        self.blockDoH = blockDoH
        self.blockIPv6 = blockIPv6
        self.snifferEnabled = snifferEnabled
        self.strictRoute = strictRoute
        self.enforceTLSValidation = enforceTLSValidation
        self.routeAllGoogleToAI = routeAllGoogleToAI
        self.allowLan = allowLan
        self.mixedPort = mixedPort
        self.aiNodeFilterPattern = aiNodeFilterPattern
        self.dailyNodeFilterPattern = dailyNodeFilterPattern
        self.aiStrategy = aiStrategy
        self.hostingMode = hostingMode
        self.tunStack = tunStack
        self.extraFakeIPFilters = extraFakeIPFilters
        self.extraRouteExcludeCIDRs = extraRouteExcludeCIDRs
        self.advancedMergeYAML = advancedMergeYAML
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.blockQUIC = (try? c.decode(Bool.self, forKey: .blockQUIC)) ?? true
        self.blockDoH = (try? c.decode(Bool.self, forKey: .blockDoH)) ?? true
        self.blockIPv6 = (try? c.decode(Bool.self, forKey: .blockIPv6)) ?? true
        self.snifferEnabled = (try? c.decode(Bool.self, forKey: .snifferEnabled)) ?? true
        self.strictRoute = (try? c.decode(Bool.self, forKey: .strictRoute)) ?? true
        self.enforceTLSValidation = (try? c.decode(Bool.self, forKey: .enforceTLSValidation)) ?? false
        self.routeAllGoogleToAI = (try? c.decode(Bool.self, forKey: .routeAllGoogleToAI)) ?? false
        self.allowLan = (try? c.decode(Bool.self, forKey: .allowLan)) ?? false
        self.mixedPort = (try? c.decode(Int.self, forKey: .mixedPort)) ?? 7890
        self.aiNodeFilterPattern = (try? c.decode(String.self, forKey: .aiNodeFilterPattern)) ?? ""
        self.dailyNodeFilterPattern = (try? c.decode(String.self, forKey: .dailyNodeFilterPattern)) ?? ""
        self.aiStrategy = (try? c.decode(AIChannelStrategy.self, forKey: .aiStrategy)) ?? .manual
        self.hostingMode = (try? c.decode(ConfigHostingMode.self, forKey: .hostingMode)) ?? .dualChannel
        self.tunStack = (try? c.decode(TunStackMode.self, forKey: .tunStack)) ?? .mixed
        self.extraFakeIPFilters = (try? c.decode([String].self, forKey: .extraFakeIPFilters)) ?? []
        self.extraRouteExcludeCIDRs = (try? c.decode([String].self, forKey: .extraRouteExcludeCIDRs)) ?? []
        self.advancedMergeYAML = (try? c.decode(String.self, forKey: .advancedMergeYAML)) ?? ""
    }

    /// Fields that can be patched in-place on a running core via `PATCH /configs` without regenerating YAML.
    func matchesStructuralConfig(_ other: RulePolicySettings) -> Bool {
        blockQUIC == other.blockQUIC
            && blockDoH == other.blockDoH
            && snifferEnabled == other.snifferEnabled
            && strictRoute == other.strictRoute
            && enforceTLSValidation == other.enforceTLSValidation
            && routeAllGoogleToAI == other.routeAllGoogleToAI
            && aiNodeFilterPattern == other.aiNodeFilterPattern
            && dailyNodeFilterPattern == other.dailyNodeFilterPattern
            && aiStrategy == other.aiStrategy
            && hostingMode == other.hostingMode
            && tunStack == other.tunStack
            && extraFakeIPFilters == other.extraFakeIPFilters
            && extraRouteExcludeCIDRs == other.extraRouteExcludeCIDRs
            && advancedMergeYAML == other.advancedMergeYAML
    }
}

struct RulesBackupBundle: Codable, Sendable {
    let version: Int
    let exportedAt: Date
    let customRules: [CustomRuleItem]
    let rulePolicy: RulePolicySettings
}

struct FullBackupBundle: Codable, Sendable {
    struct SubscriptionBackupEntry: Codable, Sendable {
        let name: String
        let url: String
        let localYAML: String?
    }

    let version: Int
    let exportedAt: Date
    let preferredCore: CoreKind
    let customRules: [CustomRuleItem]
    let rulePolicy: RulePolicySettings
    let subscriptions: [SubscriptionBackupEntry]
    let ipDriftGuardEnabled: Bool
    let maskIPAddresses: Bool
    let showMenuBarSpeed: Bool
    let subscriptionAutoUpdate: SubscriptionAutoUpdateInterval
}

struct ExitHistoryRecord: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let ip: String
    let countryCode: String
    let city: String
    let organization: String
    let fraudScore: Int?
    let claudeConsistent: Bool
    let nodeName: String

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        ip: String,
        countryCode: String,
        city: String,
        organization: String,
        fraudScore: Int?,
        claudeConsistent: Bool,
        nodeName: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.ip = ip
        self.countryCode = countryCode
        self.city = city
        self.organization = organization
        self.fraudScore = fraudScore
        self.claudeConsistent = claudeConsistent
        self.nodeName = nodeName
    }
}

struct LeakAuditSummary: Equatable, Sendable {
    let checkedAt: Date
    let ipv6Leaked: Bool
    let ipv6Address: String?
    let ipConsistent: Bool
    let fraudScore: Int?
    let tunActive: Bool
    let strictRoute: Bool
    let snifferActive: Bool
    let dualChannelIsolated: Bool?
    let insecureTLSNodeCount: Int
}

struct RuleSimulationResult: Equatable, Sendable {
    let query: String
    let matchedRule: String
    let targetChannel: String
    let sourceLabel: String
}

struct AIMatrixResult: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let reachable: Bool
    let status: AIMatrixStatus
    let latencyMs: Int?
    let detail: String?

    init(
        id: String,
        name: String,
        reachable: Bool,
        status: AIMatrixStatus? = nil,
        latencyMs: Int?,
        detail: String?
    ) {
        self.id = id
        self.name = name
        self.reachable = reachable
        self.status = status ?? (reachable ? .available : .failed)
        self.latencyMs = latencyMs
        self.detail = detail
    }
}

struct ToastBannerItem: Equatable, Sendable {
    let id = UUID()
    let message: String
    let isError: Bool
}

struct SubscriptionProfile: Codable, Identifiable, Equatable, Sendable {
    var id: UUID = UUID()
    var name: String
    var url: String
    var localPath: String
    var updatedAt: Date?
    var uploadBytes: Int64 = 0
    var downloadBytes: Int64 = 0
    var totalBytes: Int64 = 0
    var expireTimestamp: Int64 = 0

    var usedBytes: Int64 { uploadBytes + downloadBytes }

    var usageSummary: String {
        if totalBytes > 0 {
            return "\(ByteFormatter.size(usedBytes)) / \(ByteFormatter.size(totalBytes))"
        }
        return usedBytes > 0 ? "已用 \(ByteFormatter.size(usedBytes)) / 不限" : "待更新"
    }

    var usageRatio: Double? {
        guard totalBytes > 0 else { return nil }
        return min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes)))
    }

    var remainingDays: Int? {
        guard expireTimestamp > 0 else { return nil }
        let expireDate = Date(timeIntervalSince1970: TimeInterval(expireTimestamp))
        let seconds = expireDate.timeIntervalSinceNow
        return Int(ceil(seconds / 86400.0))
    }

    var expirySummary: String? {
        guard let days = remainingDays else { return nil }
        if days < 0 { return "已过期" }
        if days == 0 { return "今日到期" }
        return "剩 \(days) 天"
    }
}

struct SpeedPoint: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let up: Double
    let down: Double
}

struct FormattedMetricParts: Equatable, Sendable {
    let value: String
    let unit: String
}

struct ByteFormatter {
    static func speedParts(_ bytesPerSec: Int64) -> FormattedMetricParts {
        let value = Double(max(0, bytesPerSec))
        if value < 1024 {
            return FormattedMetricParts(value: String(format: "%.0f", value), unit: "B/s")
        } else if value < 1024 * 1024 {
            return FormattedMetricParts(value: String(format: "%.1f", value / 1024), unit: "KB/s")
        } else if value < 1024 * 1024 * 1024 {
            return FormattedMetricParts(value: String(format: "%.2f", value / (1024 * 1024)), unit: "MB/s")
        } else {
            return FormattedMetricParts(value: String(format: "%.2f", value / (1024 * 1024 * 1024)), unit: "GB/s")
        }
    }

    static func speed(_ bytesPerSec: Int64) -> String {
        let parts = speedParts(bytesPerSec)
        return "\(parts.value) \(parts.unit)"
    }

    static func sizeParts(_ bytes: Int64) -> FormattedMetricParts {
        let value = Double(max(0, bytes))
        if value < 1024 {
            return FormattedMetricParts(value: String(format: "%.0f", value), unit: "B")
        } else if value < 1024 * 1024 {
            return FormattedMetricParts(value: String(format: "%.1f", value / 1024), unit: "KB")
        } else if value < 1024 * 1024 * 1024 {
            return FormattedMetricParts(value: String(format: "%.1f", value / (1024 * 1024)), unit: "MB")
        } else {
            return FormattedMetricParts(value: String(format: "%.2f", value / (1024 * 1024 * 1024)), unit: "GB")
        }
    }

    static func size(_ bytes: Int64) -> String {
        let parts = sizeParts(bytes)
        return "\(parts.value) \(parts.unit)"
    }
}

enum IPMasker {
    /// Masks an IPv4 (`206.163.4.179` -> `206.•••.•••.179`) or IPv6 address while preserving readability.
    static func mask(_ ip: String) -> String {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }

        let ipv4Parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        if ipv4Parts.count == 4, ipv4Parts.allSatisfy({ if let n = Int($0) { return (0...255).contains(n) } else { return false } }) {
            return "\(ipv4Parts[0]).•••.•••.\(ipv4Parts[3])"
        }

        if trimmed.contains(":") {
            let parts = trimmed.split(separator: ":")
            if let first = parts.first, let last = parts.last, parts.count >= 2 {
                return "\(first):••••:••••:\(last)"
            }
            return "••••:••••"
        }

        return trimmed
    }

    /// Masks only if the string is an IP address; leaves domain names and node labels intact.
    static func maskIfIP(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let ipv4Parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        if ipv4Parts.count == 4, ipv4Parts.allSatisfy({ if let n = Int($0) { return (0...255).contains(n) } else { return false } }) {
            return mask(trimmed)
        }
        if trimmed.contains(":") {
            let allowed = CharacterSet(charactersIn: "0123456789abcdefABCDEF:")
            if trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) {
                return mask(trimmed)
            }
        }
        return value
    }
}
