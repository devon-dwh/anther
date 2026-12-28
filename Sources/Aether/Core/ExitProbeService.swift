import Foundation

/// Multi-source exit IP purity checker & semantic AI unlock prober.
/// Extracted from ProxyStore to keep networking diagnostics isolated and unit-testable.
enum ExitProbeService {
    private static let aiUnsupportedRegions: Set<String> = [
        "CN", "HK", "MO", "RU", "BY", "KP", "IR", "SY", "CU", "VE"
    ]

    struct TraceResult: Sendable {
        let ip: String
        let colo: String
        let loc: String
        let ms: Int
    }

    private struct IPWhoIsResponse: Decodable {
        struct Connection: Decodable {
            let asn: Int?
            let org: String?
            let isp: String?
        }
        let success: Bool?
        let ip: String?
        let country_code: String?
        let city: String?
        let region: String?
        let connection: Connection?
    }

    private struct IPInfoResponse: Decodable {
        let ip: String?
        let country: String?
        let city: String?
        let region: String?
        let org: String?
    }

    static func makeProbeSession(proxyPort: Int?) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 10
        if let port = proxyPort {
            cfg.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: true,
                kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPPort as String: port,
                kCFNetworkProxiesHTTPSEnable as String: true,
                kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPSPort as String: port
            ]
        }
        return URLSession(configuration: cfg)
    }

    static func parseCloudflareTrace(_ text: String, elapsedMs: Int) -> TraceResult? {
        var ip = ""
        var colo = ""
        var loc = ""
        for line in text.split(separator: "\n") {
            if line.hasPrefix("ip=") { ip = String(line.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines) }
            else if line.hasPrefix("colo=") { colo = String(line.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines) }
            else if line.hasPrefix("loc=") { loc = String(line.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        guard !ip.isEmpty else { return nil }
        return TraceResult(ip: ip, colo: colo, loc: loc, ms: elapsedMs)
    }

    /// Evaluates AI unlock status from HTTP status, optional Cloudflare trace country (`loc`), and response body cues.
    static func classifyAIProbeResponse(
        serviceID: String,
        statusCode: Int,
        headers: [AnyHashable: Any],
        bodySnippet: String,
        traceLoc: String?
    ) -> (status: AIMatrixStatus, detail: String?) {
        let lowerBody = bodySnippet.lowercased()
        let loc = traceLoc?.uppercased()

        if let loc, !loc.isEmpty, aiUnsupportedRegions.contains(loc) {
            return (.unsupportedRegion, "地区 \(loc) 不支持")
        }

        if statusCode == 451 {
            return (.unsupportedRegion, "HTTP 451 地区限制")
        }

        // Cloudflare JS/managed challenge detection
        let cfMitigated = (headers["cf-mitigated"] as? String)
            ?? (headers["Cf-Mitigated"] as? String)
        if cfMitigated?.lowercased().contains("challenge") == true
            || lowerBody.contains("just a moment...")
            || lowerBody.contains("cf-chl-")
            || lowerBody.contains("attention required! | cloudflare") {
            return (.blocked, "Cloudflare 风控验证")
        }

        if lowerBody.contains("unsupported_country")
            || lowerBody.contains("not available in your country")
            || lowerBody.contains("region is not supported")
            || lowerBody.contains("app_unavailable_in_country") {
            return (.unsupportedRegion, "服务地区不支持")
        }

        if statusCode == 403 && (serviceID == "claude" || serviceID == "openai") {
            return (.blocked, "HTTP 403 访问被拒")
        }

        if statusCode >= 500 {
            return (.failed, "HTTP \(statusCode)")
        }

        return (.available, loc)
    }

    /// Runs multi-source exit purity detection (IPPure -> ipwho.is -> ipinfo.io -> optional Cloudflare trace fallback).
    /// Set `includeClaudeTrace: false` for passive background checks (startup/wake/network change) so Aether never
    /// sends unsolicited automated requests to `claude.ai/cdn-cgi/trace`.
    static func probeExitPurity(proxyPort: Int?, includeClaudeTrace: Bool = true) async -> ExitPurityReport? {
        let session = makeProbeSession(proxyPort: proxyPort)
        defer { session.finishTasksAndInvalidate() }
        let start = Date()

        func fetchTrace(_ urlString: String) async -> TraceResult? {
            let t0 = Date()
            guard let url = URL(string: urlString),
                  let (data, _) = try? await session.data(from: url),
                  let text = String(data: data, encoding: .utf8) else { return nil }
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            return parseCloudflareTrace(text, elapsedMs: ms)
        }

        async let ippureResult: IPPureResponse? = {
            guard let url = URL(string: "https://my.ippure.com/v1/info"),
                  let (data, resp) = try? await session.data(from: url),
                  let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            return try? JSONDecoder().decode(IPPureResponse.self, from: data)
        }()

        async let claudeTrace: TraceResult? = includeClaudeTrace ? fetchTrace("https://claude.ai/cdn-cgi/trace") : nil
        async let dailyTrace = fetchTrace("https://cloudflare.com/cdn-cgi/trace")

        let (pure, claude, daily) = await (ippureResult, claudeTrace, dailyTrace)
        let elapsedMs = claude?.ms ?? Int(Date().timeIntervalSince(start) * 1000)

        if let pure, !pure.ip.isEmpty {
            return ExitPurityReport(
                ip: pure.ip,
                countryCode: pure.countryCode ?? claude?.loc ?? "??",
                city: pure.city ?? pure.region ?? "",
                organization: pure.asOrganization ?? "Unknown",
                fraudScore: pure.fraudScore,
                claudeIP: claude?.ip,
                claudeColo: claude?.colo,
                dailyIP: daily?.ip,
                dailyColo: daily?.colo,
                latencyMs: elapsedMs,
                checkedAt: Date()
            )
        }

        // Fallback source 1: ipwho.is
        if let url = URL(string: "https://ipwho.is/"),
           let (data, resp) = try? await session.data(from: url),
           let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
           let info = try? JSONDecoder().decode(IPWhoIsResponse.self, from: data),
           info.success != false,
           let ip = info.ip, !ip.isEmpty {
            return ExitPurityReport(
                ip: ip,
                countryCode: info.country_code ?? claude?.loc ?? "??",
                city: info.city ?? info.region ?? "",
                organization: info.connection?.isp ?? info.connection?.org ?? "Unknown",
                fraudScore: nil,
                claudeIP: claude?.ip,
                claudeColo: claude?.colo,
                dailyIP: daily?.ip,
                dailyColo: daily?.colo,
                latencyMs: elapsedMs,
                checkedAt: Date()
            )
        }

        // Fallback source 2: ipinfo.io
        if let url = URL(string: "https://ipinfo.io/json"),
           let (data, resp) = try? await session.data(from: url),
           let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
           let info = try? JSONDecoder().decode(IPInfoResponse.self, from: data),
           let ip = info.ip, !ip.isEmpty {
            return ExitPurityReport(
                ip: ip,
                countryCode: info.country ?? claude?.loc ?? "??",
                city: info.city ?? info.region ?? "",
                organization: info.org ?? "Unknown",
                fraudScore: nil,
                claudeIP: claude?.ip,
                claudeColo: claude?.colo,
                dailyIP: daily?.ip,
                dailyColo: daily?.colo,
                latencyMs: elapsedMs,
                checkedAt: Date()
            )
        }

        // Fallback source 3: Cloudflare Trace
        if let claude {
            return ExitPurityReport(
                ip: claude.ip,
                countryCode: !claude.loc.isEmpty ? claude.loc : (claude.colo.isEmpty ? "—" : claude.colo),
                city: claude.colo,
                organization: "Cloudflare Edge",
                fraudScore: nil,
                claudeIP: claude.ip,
                claudeColo: claude.colo,
                dailyIP: daily?.ip,
                dailyColo: daily?.colo,
                latencyMs: elapsedMs,
                checkedAt: Date()
            )
        }

        return nil
    }

    /// Runs semantic AI service unlock probes across the active routing channel.
    static func probeAIMatrix(proxyPort: Int?) async -> [AIMatrixResult] {
        let session = makeProbeSession(proxyPort: proxyPort)
        defer { session.finishTasksAndInvalidate() }

        struct TargetSpec {
            let id: String
            let name: String
            let url: String
            let isTrace: Bool
            let method: String
        }

        let targets: [TargetSpec] = [
            TargetSpec(id: "claude", name: "Claude", url: "https://claude.ai/cdn-cgi/trace", isTrace: true, method: "GET"),
            TargetSpec(id: "openai", name: "OpenAI", url: "https://chatgpt.com/cdn-cgi/trace", isTrace: true, method: "GET"),
            TargetSpec(id: "gemini", name: "Gemini", url: "https://generativelanguage.googleapis.com/$discovery/rest?version=v1beta", isTrace: false, method: "GET"),
            TargetSpec(id: "antigravity", name: "Antigravity", url: "https://cloudcode-pa.googleapis.com", isTrace: false, method: "HEAD"),
            TargetSpec(id: "cursor", name: "Cursor", url: "https://api2.cursor.sh", isTrace: false, method: "HEAD"),
            TargetSpec(id: "copilot", name: "Copilot", url: "https://api.githubcopilot.com", isTrace: false, method: "HEAD")
        ]

        return await withTaskGroup(of: (Int, AIMatrixResult).self) { tg in
            for (idx, item) in targets.enumerated() {
                tg.addTask {
                    let t0 = Date()
                    guard let url = URL(string: item.url) else {
                        return (idx, AIMatrixResult(id: item.id, name: item.name, reachable: false, status: .failed, latencyMs: nil, detail: nil))
                    }
                    var req = URLRequest(url: url, timeoutInterval: 6)
                    req.httpMethod = item.method
                    req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
                    do {
                        let (data, resp) = try await session.data(for: req)
                        let ms = Int(Date().timeIntervalSince(t0) * 1000)
                        let http = resp as? HTTPURLResponse
                        let code = http?.statusCode ?? 200
                        let snippet = String(data: data.prefix(2048), encoding: .utf8) ?? ""
                        let trace = item.isTrace ? parseCloudflareTrace(snippet, elapsedMs: ms) : nil
                        let classified = classifyAIProbeResponse(
                            serviceID: item.id,
                            statusCode: code,
                            headers: http?.allHeaderFields ?? [:],
                            bodySnippet: snippet,
                            traceLoc: trace?.loc
                        )
                        let detailText: String? = {
                            if classified.status == .available, let trace {
                                return trace.loc.isEmpty ? trace.colo : "\(trace.loc)·\(trace.colo)"
                            }
                            return classified.detail
                        }()
                        return (idx, AIMatrixResult(
                            id: item.id,
                            name: item.name,
                            reachable: classified.status.isUsable,
                            status: classified.status,
                            latencyMs: ms,
                            detail: detailText
                        ))
                    } catch let err as URLError where err.code == .timedOut {
                        return (idx, AIMatrixResult(id: item.id, name: item.name, reachable: false, status: .timeout, latencyMs: nil, detail: "超时"))
                    } catch {
                        return (idx, AIMatrixResult(id: item.id, name: item.name, reachable: false, status: .failed, latencyMs: nil, detail: "连接失败"))
                    }
                }
            }
            var ordered: [(Int, AIMatrixResult)] = []
            for await pair in tg { ordered.append(pair) }
            return ordered.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    /// Probes AI service reachability through a SINGLE specific node via the core's isolated per-node dialer
    /// (`/proxies/<node>/delay`), never mutating active selections or triggering IP jumps.
    static func probeSingleNodeAIUnlock(nodeName: String, client: MihomoClient) async -> NodeUnlockReport {
        let specs: [(id: String, name: String, url: String, expected: String?)] = [
            ("claude", "Claude", "https://claude.ai/cdn-cgi/trace", "200"),
            ("openai", "OpenAI", "https://chatgpt.com/cdn-cgi/trace", "200"),
            ("gemini", "Gemini", "https://generativelanguage.googleapis.com/$discovery/rest?version=v1beta", "200"),
            ("antigravity", "Antigravity", "https://cloudcode-pa.googleapis.com", "200-404")
        ]

        let results: [AIMatrixResult] = await withTaskGroup(of: (Int, AIMatrixResult).self) { tg in
            for (idx, spec) in specs.enumerated() {
                tg.addTask {
                    do {
                        let ms = try await client.testDelay(
                            node: nodeName,
                            url: spec.url,
                            timeoutMs: 5000,
                            expectedStatus: spec.expected
                        )
                        if ms > 0 {
                            return (idx, AIMatrixResult(id: spec.id, name: spec.name, reachable: true, status: .available, latencyMs: ms, detail: "\(ms)ms"))
                        } else {
                            return (idx, AIMatrixResult(id: spec.id, name: spec.name, reachable: false, status: .blocked, latencyMs: nil, detail: "受限/拦截"))
                        }
                    } catch {
                        return (idx, AIMatrixResult(id: spec.id, name: spec.name, reachable: false, status: .timeout, latencyMs: nil, detail: "超时/不可达"))
                    }
                }
            }
            var ordered: [(Int, AIMatrixResult)] = []
            for await pair in tg { ordered.append(pair) }
            return ordered.sorted { $0.0 < $1.0 }.map(\.1)
        }

        return NodeUnlockReport(
            nodeName: nodeName,
            checkedAt: Date(),
            results: results,
            exitIP: nil,
            countryCode: nil,
            isResidential: nil
        )
    }
}
