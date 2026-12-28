import Foundation

enum ControllerEndpoint: Equatable, Sendable {
    case unixSocket(String)
    case http(host: String, port: Int, secret: String?)

    var displayLabel: String {
        switch self {
        case .unixSocket(let path):
            return "Unix · \((path as NSString).lastPathComponent)"
        case .http(let host, let port, _):
            return "HTTP · \(host):\(port)"
        }
    }
}

/// Strict RFC 3986 unreserved character set for encoding single path segments & query values
/// (correctly percent-encodes `/`, `?`, `#`, `&`, `=`, `+`, spaces, and emoji/CJK).
private extension String {
    static let rfc3986Unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    var percentEncodedComponent: String {
        addingPercentEncoding(withAllowedCharacters: Self.rfc3986Unreserved) ?? self
    }
}

/// Unified Mihomo controller client supporting both Unix Domain Sockets and HTTP REST.
final class MihomoClient: Sendable {
    let endpoint: ControllerEndpoint
    private let session: URLSession

    init(endpoint: ControllerEndpoint) {
        self.endpoint = endpoint
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 12
        cfg.connectionProxyDictionary = [:] // Never proxy loopback controller calls
        self.session = URLSession(configuration: cfg)
    }

    deinit {
        session.invalidateAndCancel()
    }

    /// Returns all candidate controller endpoints in priority order (prefers Aether's own TUN daemon first,
    /// supporting both Mihomo Unix sockets and Concord loopback+secret metadata).
    static func discoverActiveEndpoints() -> [ControllerEndpoint] {
        var reachable: [ControllerEndpoint] = []

        // 0. Check Aether's own daemon controller metadata first (covers Concord HTTP+secret & Mihomo Unix)
        if let meta = DaemonManager.readControllerMeta(), let ep = meta.endpoint {
            switch ep {
            case .unixSocket(let path):
                if FileManager.default.fileExists(atPath: path),
                   UnixSocketHTTPClient(socketPath: path).isReachable(timeoutSec: 1) {
                    reachable.append(ep)
                }
            case .http:
                reachable.append(ep)
            }
        }

        let uid = getuid()
        let candidates = [
            DaemonManager.daemonSocketPath,
            StandaloneEngineManager.socketPath,
            "/var/run/clash-verge-service/users/\(uid)/verge-mihomo.sock",
            "/var/run/clash-verge-service/verge-mihomo.sock",
            "/tmp/verge-mihomo.sock",
            "/tmp/mihomo.sock"
        ]
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            let ep = ControllerEndpoint.unixSocket(path)
            if !reachable.contains(ep),
               UnixSocketHTTPClient(socketPath: path).isReachable(timeoutSec: 1) {
                reachable.append(ep)
            }
        }
        return reachable
    }

    private func send(method: String, path: String, body: Data? = nil, timeoutSec: Int = 8) async throws -> Data {
        switch endpoint {
        case .unixSocket(let socketPath):
            let client = UnixSocketHTTPClient(socketPath: socketPath)
            let res = try await client.request(method: method, path: path, body: body, timeoutSec: timeoutSec)
            guard (200..<300).contains(res.statusCode) else {
                let text = String(data: res.body, encoding: .utf8) ?? ""
                throw SocketHTTPError.httpStatus(res.statusCode, text)
            }
            return res.body

        case .http(let host, let port, let secret):
            guard let url = URL(string: "http://\(host):\(port)\(path)") else {
                throw SocketHTTPError.invalidPath
            }
            var req = URLRequest(url: url, timeoutInterval: TimeInterval(timeoutSec))
            req.httpMethod = method
            if let secret, !secret.isEmpty {
                req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
            }
            if let body {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = body
            }
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                let text = String(data: data, encoding: .utf8) ?? ""
                throw SocketHTTPError.httpStatus(http.statusCode, text)
            }
            return data
        }
    }

    func fetchVersion() async throws -> MihomoVersion {
        let data = try await send(method: "GET", path: "/version")
        return try JSONDecoder().decode(MihomoVersion.self, from: data)
    }

    func fetchConfigs() async throws -> MihomoRuntimeConfig {
        let data = try await send(method: "GET", path: "/configs")
        return try JSONDecoder().decode(MihomoRuntimeConfig.self, from: data)
    }

    func setMode(_ mode: ProxyMode) async throws {
        let body = try JSONEncoder().encode(["mode": mode.rawValue])
        _ = try await send(method: "PATCH", path: "/configs", body: body)
    }

    /// Patches live runtime settings (`mixed-port`, `allow-lan`, `ipv6`, `mode`, etc.) in-place without full reload.
    func patchRuntimeSettings(mixedPort: Int? = nil, allowLan: Bool? = nil, ipv6: Bool? = nil, mode: ProxyMode? = nil) async throws {
        var dict: [String: Any] = [:]
        if let mixedPort { dict["mixed-port"] = mixedPort }
        if let allowLan { dict["allow-lan"] = allowLan }
        if let ipv6 { dict["ipv6"] = ipv6 }
        if let mode { dict["mode"] = mode.rawValue }
        guard !dict.isEmpty else { return }
        let body = try JSONSerialization.data(withJSONObject: dict)
        _ = try await send(method: "PATCH", path: "/configs", body: body)
    }

    func fetchProxies() async throws -> (proxies: [String: MihomoProxyNode], providerNames: [String]) {
        async let proxiesData = send(method: "GET", path: "/proxies")
        async let providersData: Data? = try? await send(method: "GET", path: "/providers/proxies")

        var merged = try JSONDecoder().decode(MihomoProxiesResponse.self, from: try await proxiesData).proxies
        var providerNames: [String] = []

        // Merge nodes from all proxy-providers so their type, UDP flag, and delay history always display
        if let pData = await providersData,
           let pResp = try? JSONDecoder().decode(MihomoProxyProvidersResponse.self, from: pData) {
            for (name, entry) in pResp.providers {
                if name != "default" {
                    providerNames.append(name)
                }
                for node in entry.proxies ?? [] {
                    if let existing = merged[node.name] {
                        if existing.latestDelay == nil && node.latestDelay != nil {
                            merged[node.name] = node
                        }
                    } else {
                        merged[node.name] = node
                    }
                }
            }
        }
        return (merged, providerNames.sorted())
    }

    func healthcheckProvider(name: String) async {
        let encoded = name.percentEncodedComponent
        _ = try? await send(method: "GET", path: "/providers/proxies/\(encoded)/healthcheck", timeoutSec: 8)
    }

    func selectProxy(group: String, node: String) async throws {
        let encoded = group.percentEncodedComponent
        let body = try JSONEncoder().encode(["name": node])
        _ = try await send(method: "PUT", path: "/proxies/\(encoded)", body: body)
    }

    func testDelay(
        node: String,
        url: String = "https://www.gstatic.com/generate_204",
        timeoutMs: Int = 4500,
        expectedStatus: String? = nil
    ) async throws -> Int {
        let encodedNode = node.percentEncodedComponent
        let encodedURL = url.percentEncodedComponent
        var path = "/proxies/\(encodedNode)/delay?timeout=\(timeoutMs)&url=\(encodedURL)"
        if let expectedStatus, !expectedStatus.isEmpty {
            path += "&expected=\(expectedStatus.percentEncodedComponent)"
        }
        let data = try await send(
            method: "GET",
            path: path,
            timeoutSec: max(7, (timeoutMs / 1000) + 3)
        )
        let res = try JSONDecoder().decode(MihomoDelayResponse.self, from: data)
        return res.delay ?? 0
    }

    struct DNSQueryAPIResponse: Codable, Sendable {
        struct Answer: Codable, Sendable {
            let name: String?
            let type: Int?
            let TTL: Int?
            let data: String?
        }
        let Status: Int?
        let Answer: [Answer]?
    }

    /// Queries the active core's built-in DNS resolver (`GET /dns/query`) for instant Fake-IP / leak diagnostics.
    func queryDNS(domain: String, type: String = "A") async throws -> DNSQueryAPIResponse {
        let encodedName = domain.percentEncodedComponent
        let encodedType = type.percentEncodedComponent
        let data = try await send(method: "GET", path: "/dns/query?name=\(encodedName)&type=\(encodedType)", timeoutSec: 6)
        return try JSONDecoder().decode(DNSQueryAPIResponse.self, from: data)
    }

    func fetchConnections() async throws -> MihomoConnectionsSnapshot {
        let data = try await send(method: "GET", path: "/connections")
        return try JSONDecoder().decode(MihomoConnectionsSnapshot.self, from: data)
    }

    func fetchRules() async throws -> [MihomoRuleItem] {
        let data = try await send(method: "GET", path: "/rules")
        return try JSONDecoder().decode(MihomoRulesResponse.self, from: data).rules
    }

    func fetchRuleProviders() async throws -> [MihomoRuleProviderEntry] {
        let data = try await send(method: "GET", path: "/providers/rules")
        let resp = try JSONDecoder().decode(MihomoRuleProvidersResponse.self, from: data)
        return resp.providers.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func updateRuleProvider(name: String) async throws {
        let encoded = name.percentEncodedComponent
        _ = try await send(method: "PUT", path: "/providers/rules/\(encoded)", timeoutSec: 15)
    }

    func closeAllConnections() async throws {
        _ = try await send(method: "DELETE", path: "/connections")
    }

    func closeConnection(id: String) async throws {
        let encoded = id.percentEncodedComponent
        _ = try await send(method: "DELETE", path: "/connections/\(encoded)")
    }

    func flushFakeIPCache() async throws {
        _ = try await send(method: "POST", path: "/cache/fakeip/flush")
    }

    func reloadConfig(yamlPayload: String) async throws {
        let body = try JSONEncoder().encode(["payload": yamlPayload])
        _ = try await send(method: "PUT", path: "/configs?force=true", body: body, timeoutSec: 12)
    }

    func streamTraffic() -> AsyncThrowingStream<MihomoTrafficSample, Error> {
        streamJSONLines(path: "/traffic", as: MihomoTrafficSample.self)
    }

    func streamLogs(level: String = "info") -> AsyncThrowingStream<MihomoLogEntry, Error> {
        let encodedLevel = level.percentEncodedComponent
        return streamJSONLines(path: "/logs?level=\(encodedLevel)", as: MihomoLogEntry.self)
    }

    private func streamJSONLines<T: Decodable & Sendable>(path: String, as type: T.Type) -> AsyncThrowingStream<T, Error> {
        switch endpoint {
        case .unixSocket(let socketPath):
            let client = UnixSocketHTTPClient(socketPath: socketPath)
            let lineStream = client.streamLines(path: path)
            return AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        for try await line in lineStream {
                            if let data = line.data(using: .utf8),
                               let item = try? JSONDecoder().decode(T.self, from: data) {
                                continuation.yield(item)
                            }
                        }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }

        case .http(let host, let port, let secret):
            return AsyncThrowingStream { continuation in
                let task = Task {
                    guard let url = URL(string: "http://\(host):\(port)\(path)") else {
                        continuation.finish()
                        return
                    }
                    var req = URLRequest(url: url)
                    if let secret, !secret.isEmpty {
                        req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
                    }
                    do {
                        let (bytes, _) = try await session.bytes(for: req)
                        for try await line in bytes.lines {
                            if let data = line.data(using: .utf8),
                               let item = try? JSONDecoder().decode(T.self, from: data) {
                                continuation.yield(item)
                            }
                        }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
    }
}
