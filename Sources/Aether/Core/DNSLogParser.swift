import Foundation

/// Parses DNS resolution records from Mihomo / Concord log streams and `/dns/query` responses.
enum DNSLogParser {
    private static let dnsArrowRegex = try? NSRegularExpression(
        pattern: #"\[DNS\]\s+(?:resolve\s+)?([A-Za-z0-9._-]+)\s+(?:-->|->)\s+\[?([^\]]+)\]?"#,
        options: [.caseInsensitive]
    )
    private static let genericDomainRegex = try? NSRegularExpression(
        pattern: #"([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+)"#,
        options: [.caseInsensitive]
    )

    /// Attempts to parse a Mihomo or Concord log line into a structured `DNSQueryRecord`.
    /// Examples:
    /// - `[DNS] claude.ai --> [198.18.0.42] A`
    /// - `[DNS] resolve claude.ai A -> 198.18.0.42 via https://cloudflare-dns.com/dns-query`
    /// - `[TCP] 198.18.0.1:54321 --> api.openai.com:443 match DomainSuffix(openai.com) using 反重力·AI`
    static func parseLogEntry(_ entry: MihomoLogEntry) -> DNSQueryRecord? {
        let text = entry.payload
        let lower = text.lowercased()
        guard lower.contains("[dns]") || lower.contains("fake-ip") || lower.contains("dns-query") || lower.contains("resolve ") else {
            return nil
        }

        // Pattern 1: `[DNS] domain --> [ip, ...] TYPE` or `[DNS] domain -> ip`
        if let regex = dnsArrowRegex,
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let dRange = Range(match.range(at: 1), in: text),
           let aRange = Range(match.range(at: 2), in: text) {
            let domain = String(text[dRange])
            let answer = String(text[aRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let isFake = answer.contains("198.18.") || answer.contains("198.19.") || lower.contains("fake-ip")
            let qType = detectRecordType(in: text)
            let upstream = detectUpstream(in: text, isFakeIP: isFake)
            return DNSQueryRecord(
                timestamp: entry.timestamp,
                domain: domain,
                recordType: qType,
                answer: answer,
                upstream: upstream,
                isFakeIP: isFake,
                rawPayload: text
            )
        }

        // Pattern 2: generic domain extraction inside a DNS log line
        if let regex = genericDomainRegex,
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let dRange = Range(match.range(at: 1), in: text) {
            let domain = String(text[dRange])
            let isFake = text.contains("198.18.") || text.contains("198.19.") || lower.contains("fake-ip")
            return DNSQueryRecord(
                timestamp: entry.timestamp,
                domain: domain,
                recordType: detectRecordType(in: text),
                answer: isFake ? "Fake-IP" : "已解析",
                upstream: detectUpstream(in: text, isFakeIP: isFake),
                isFakeIP: isFake,
                rawPayload: text
            )
        }
        return nil
    }

    private static func detectRecordType(in text: String) -> String {
        if text.contains(" AAAA") || text.contains("[AAAA]") { return "AAAA" }
        if text.contains(" HTTPS") || text.contains("[HTTPS]") { return "HTTPS" }
        if text.contains(" CNAME") { return "CNAME" }
        return "A"
    }

    private static func detectUpstream(in text: String, isFakeIP: Bool) -> String {
        if isFakeIP { return "Fake-IP Pool" }
        if text.contains("alidns") { return "AliDNS" }
        if text.contains("doh.pub") || text.contains("1.12.12.12") { return "DNSPod" }
        if text.contains("cloudflare") || text.contains("1.1.1.1") { return "Cloudflare" }
        if text.contains("dns.google") || text.contains("8.8.8.8") { return "Google DNS" }
        return "Core DNS"
    }

    /// Parses a `clash://install-config?url=...&name=...` or `aether://install-config?url=...` deep link.
    static func parseSubscriptionURLScheme(_ incomingURL: URL) -> (url: String, name: String?)? {
        guard let scheme = incomingURL.scheme?.lowercased(),
              ["clash", "clashmeta", "aether"].contains(scheme) else {
            return nil
        }
        guard let comps = URLComponents(url: incomingURL, resolvingAgainstBaseURL: false),
              let items = comps.queryItems,
              let rawSubURL = items.first(where: { $0.name.lowercased() == "url" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !rawSubURL.isEmpty else {
            return nil
        }
        let name = items.first(where: { $0.name.lowercased() == "name" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (rawSubURL, (name?.isEmpty == false) ? name : nil)
    }
}
