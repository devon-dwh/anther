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

    var title: String {
        switch self {
        case .attach: return "接管内核"
        case .standalone: return "独立内核"
        }
    }

    var subtitle: String {
        switch self {
        case .attach: return "零断网接入正在运行的 Mihomo / Clash 服务"
        case .standalone: return "由 Aether 直接托管轻量 Mihomo 引擎与订阅"
        }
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
            return "\(matchType.rawValue),\(value),\(target.mihomoTarget),no-resolve"
        }
        return "\(matchType.rawValue),\(value),\(target.mihomoTarget)"
    }
}

/// Visual anti-leak & core routing policy settings persisted by Aether.
struct RulePolicySettings: Codable, Equatable, Sendable {
    var blockQUIC: Bool = true
    var blockDoH: Bool = true
    var blockIPv6: Bool = true
    var snifferEnabled: Bool = true
    var strictRoute: Bool = true
    var allowLan: Bool = false
    var mixedPort: Int = 7890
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
    let latencyMs: Int?
    let detail: String?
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
    var aiShieldEnabled: Bool = true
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
