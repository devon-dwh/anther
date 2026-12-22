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
    case logs = "日志"
    case engine = "内核与订阅"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "waveform.path.ecg"
        case .nodes: return "square.grid.2x2"
        case .connections: return "point.3.connected.trianglepath.dotted"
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
    case processName = "PROCESS-NAME"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .domainSuffix: return "域名"
        case .processName: return "进程"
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

    var mihomoRuleString: String {
        "\(matchType.rawValue),\(value),\(target.mihomoTarget)"
    }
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

struct ByteFormatter {
    static func speed(_ bytesPerSec: Int64) -> String {
        let value = Double(max(0, bytesPerSec))
        if value < 1024 {
            return String(format: "%.0f B/s", value)
        } else if value < 1024 * 1024 {
            return String(format: "%.1f KB/s", value / 1024)
        } else if value < 1024 * 1024 * 1024 {
            return String(format: "%.2f MB/s", value / (1024 * 1024))
        } else {
            return String(format: "%.2f GB/s", value / (1024 * 1024 * 1024))
        }
    }

    static func size(_ bytes: Int64) -> String {
        let value = Double(max(0, bytes))
        if value < 1024 {
            return String(format: "%.0f B", value)
        } else if value < 1024 * 1024 {
            return String(format: "%.1f KB", value / 1024)
        } else if value < 1024 * 1024 * 1024 {
            return String(format: "%.1f MB", value / (1024 * 1024))
        } else {
            return String(format: "%.2f GB", value / (1024 * 1024 * 1024))
        }
    }
}
