import Foundation

// MARK: - Mihomo REST API Models

struct MihomoVersion: Codable, Sendable {
    let meta: Bool?
    let version: String
}

struct MihomoTunConfig: Codable, Sendable, Equatable {
    let enable: Bool?
    let device: String?
    let stack: String?
    let autoRoute: Bool?
    let strictRoute: Bool?
    let dnsHijack: [String]?

    enum CodingKeys: String, CodingKey {
        case enable, device, stack
        case autoRoute = "auto-route"
        case strictRoute = "strict-route"
        case dnsHijack = "dns-hijack"
    }
}

struct MihomoRuntimeConfig: Codable, Sendable, Equatable {
    let mode: String?
    let mixedPort: Int?
    let ipv6: Bool?
    let sniffing: Bool?
    let findProcessMode: String?
    let tun: MihomoTunConfig?

    enum CodingKeys: String, CodingKey {
        case mode, ipv6, sniffing, tun
        case mixedPort = "mixed-port"
        case findProcessMode = "find-process-mode"
    }
}

struct ProxyHistoryItem: Codable, Sendable, Equatable {
    let time: String?
    let delay: Int
}

struct MihomoProxyNode: Codable, Sendable, Identifiable, Equatable {
    var id: String { name }
    let name: String
    let type: String
    let udp: Bool?
    let now: String?
    let all: [String]?
    let history: [ProxyHistoryItem]?
    let alive: Bool?

    var isGroup: Bool {
        all != nil && !(all?.isEmpty ?? true)
    }

    var latestDelay: Int? {
        guard let last = history?.last, last.delay > 0 else { return nil }
        return last.delay
    }
}

struct MihomoProxiesResponse: Codable, Sendable {
    let proxies: [String: MihomoProxyNode]
}

struct MihomoProxyProviderEntry: Codable, Sendable {
    let name: String
    let proxies: [MihomoProxyNode]?
}

struct MihomoProxyProvidersResponse: Codable, Sendable {
    let providers: [String: MihomoProxyProviderEntry]
}

struct MihomoDelayResponse: Codable, Sendable {
    let delay: Int?
    let message: String?
}

struct MihomoTrafficSample: Codable, Sendable, Equatable {
    let up: Int64
    let down: Int64
}

struct MihomoLogEntry: Codable, Sendable, Identifiable, Equatable {
    let id: UUID
    let timestamp: Date
    let type: String
    let payload: String

    enum CodingKeys: String, CodingKey {
        case type, payload
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = UUID()
        self.timestamp = Date()
        self.type = (try? c.decode(String.self, forKey: .type)) ?? "info"
        self.payload = (try? c.decode(String.self, forKey: .payload)) ?? ""
    }

    init(type: String, payload: String) {
        self.id = UUID()
        self.timestamp = Date()
        self.type = type
        self.payload = payload
    }
}

struct MihomoConnectionMetadata: Codable, Sendable, Equatable {
    let network: String?
    let type: String?
    let sourceIP: String?
    let destinationIP: String?
    let sourcePort: String?
    let destinationPort: String?
    let host: String?
    let process: String?
    let processPath: String?

    var displayHost: String {
        if let h = host, !h.isEmpty { return h }
        return destinationIP ?? "unknown"
    }
}

struct MihomoConnection: Codable, Sendable, Identifiable, Equatable {
    let id: String
    let metadata: MihomoConnectionMetadata
    let upload: Int64
    let download: Int64
    let start: String
    let chains: [String]
    let rule: String
    let rulePayload: String

    var displayRule: String {
        rulePayload.isEmpty ? rule : "\(rule)(\(rulePayload))"
    }

    var displayChain: String {
        chains.reversed().joined(separator: " → ")
    }
}

struct MihomoConnectionsSnapshot: Codable, Sendable, Equatable {
    let downloadTotal: Int64
    let uploadTotal: Int64
    let connections: [MihomoConnection]?
}

struct MihomoRuleItem: Codable, Sendable, Identifiable, Equatable {
    let index: Int?
    let type: String
    let payload: String
    let proxy: String
    let size: Int?

    var id: String { "\(index ?? -1)|\(type)|\(payload)|\(proxy)" }
}

struct MihomoRulesResponse: Codable, Sendable {
    let rules: [MihomoRuleItem]
}

struct MihomoRuleProviderEntry: Codable, Sendable, Identifiable, Equatable {
    var id: String { name }
    let name: String
    let type: String?
    let behavior: String?
    let ruleCount: Int?
    let updatedAt: String?
}

struct MihomoRuleProvidersResponse: Codable, Sendable {
    let providers: [String: MihomoRuleProviderEntry]
}

// MARK: - Exit IP Purity Info

struct IPPureResponse: Codable, Sendable, Equatable {
    let ip: String
    let asn: Int?
    let asOrganization: String?
    let country: String?
    let countryCode: String?
    let region: String?
    let city: String?
    let fraudScore: Int?
    let isResidential: Bool?
    let isBroadcast: Bool?
}

struct ExitPurityReport: Sendable, Equatable {
    let ip: String
    let countryCode: String
    let city: String
    let organization: String
    let fraudScore: Int?
    let claudeIP: String?
    let claudeColo: String?
    let dailyIP: String?
    let dailyColo: String?
    let latencyMs: Int?
    let checkedAt: Date

    var isIPConsistent: Bool {
        guard let c = claudeIP, !c.isEmpty else { return true }
        return c == ip
    }
}
