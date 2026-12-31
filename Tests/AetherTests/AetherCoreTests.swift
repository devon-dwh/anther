import Foundation
import XCTest
@testable import Aether

final class AetherCoreTests: XCTestCase {

    // MARK: - CIDR Matching, IPv6 Rule Generation & Rule Sanitization

    func testIPv4CIDRMatching() {
        XCTAssertTrue(CIDRMatcher.matches(ip: "192.168.1.5", cidr: "192.168.1.0/24"))
        XCTAssertFalse(CIDRMatcher.matches(ip: "192.168.10.5", cidr: "192.168.1.0/24"))
        XCTAssertTrue(CIDRMatcher.matches(ip: "10.255.0.1", cidr: "10.0.0.0/8"))
        XCTAssertFalse(CIDRMatcher.matches(ip: "11.0.0.1", cidr: "10.0.0.0/8"))
        XCTAssertTrue(CIDRMatcher.matches(ip: "1.1.1.1", cidr: "1.1.1.1/32"))
        XCTAssertFalse(CIDRMatcher.matches(ip: "1.1.1.2", cidr: "1.1.1.1/32"))
    }

    func testIPv6CIDRMatching() {
        XCTAssertTrue(CIDRMatcher.matches(ip: "2001:db8::1", cidr: "2001:db8::/32"))
        XCTAssertFalse(CIDRMatcher.matches(ip: "2001:db9::1", cidr: "2001:db8::/32"))
    }

    func testCustomRuleEmitsIPCIDR6ForIPv6() {
        let ipv4Rule = CustomRuleItem(matchType: .ipCIDR, value: "192.168.1.0/24", target: .direct)
        let ipv6Rule = CustomRuleItem(matchType: .ipCIDR, value: "2001:db8::/32", target: .reject)

        XCTAssertEqual(ipv4Rule.mihomoRuleString, "IP-CIDR,192.168.1.0/24,DIRECT,no-resolve")
        XCTAssertEqual(ipv6Rule.mihomoRuleString, "IP-CIDR6,2001:db8::/32,REJECT,no-resolve")
    }

    @MainActor
    func testSanitizeRuleValueRejectsInvalidCIDRAndNormalizesDomains() {
        XCTAssertNil(ProxyStore.sanitizeRuleValue("foo/24", type: .ipCIDR))
        XCTAssertNil(ProxyStore.sanitizeRuleValue("999.1.1.1/24", type: .ipCIDR))
        XCTAssertNil(ProxyStore.sanitizeRuleValue("192.168.1.0/33", type: .ipCIDR))
        XCTAssertEqual(ProxyStore.sanitizeRuleValue("192.168.1.10", type: .ipCIDR), "192.168.1.10/32")
        XCTAssertEqual(ProxyStore.sanitizeRuleValue("2001:db8::1", type: .ipCIDR), "2001:db8::1/128")
        XCTAssertEqual(ProxyStore.sanitizeRuleValue("192.168.1.0/24", type: .ipCIDR), "192.168.1.0/24")
        XCTAssertEqual(ProxyStore.sanitizeRuleValue("https://*.Example.COM/path", type: .domainSuffix), "example.com")
    }

    // MARK: - YAML Safe Load, Provider Preservation, Custom Filters & Secret Redaction

    func testYAMLGeneratorRejectsRubyObjectDeserializationGadget() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("aether-malicious-\(UUID().uuidString).yaml")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let payload = """
        --- !ruby/object:Gem::Installer
        i: x
        """
        try payload.write(to: tmp, atomically: true, encoding: .utf8)

        do {
            _ = try await DualChannelConfigGenerator.generateConfigYAML(
                fromSourceProfilePath: tmp.path,
                socketPath: "/tmp/test.sock"
            )
            XCTFail("Malicious Ruby object YAML must be rejected")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("DisallowedClass") || error.localizedDescription.contains("生成双通道配置失败"))
        }
    }

    func testYAMLGeneratorPreservesAllProvidersAndUsesFallbackForAI() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("aether-valid-\(UUID().uuidString).yaml")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let validYAML = """
        proxies:
          - name: "美国家宽【渠道1】-01"
            type: ss
            server: 1.2.3.4
            port: 443
            cipher: aes-128-gcm
            password: secret
          - name: "美国VPS直连-01"
            type: ss
            server: 5.6.7.8
            port: 443
            cipher: aes-128-gcm
            password: secret
        proxy-providers:
          vps11:
            type: http
            url: "https://example.com/a.yaml"
            path: "./proxy_providers/a.yaml"
          extra_provider:
            type: http
            url: "https://example.com/b.yaml"
            path: "./proxy_providers/b.yaml"
        """
        try validYAML.write(to: tmp, atomically: true, encoding: .utf8)

        let generated = try await DualChannelConfigGenerator.generateConfigYAML(
            fromSourceProfilePath: tmp.path,
            socketPath: "/tmp/test.sock"
        )
        XCTAssertTrue(generated.contains("extra_provider:"), "Non-vps11 proxy providers must be preserved")
        XCTAssertTrue(generated.contains("type: fallback"), "AI fallback group definition must remain available")
        XCTAssertTrue(generated.contains("PROCESS-NAME,Antigravity,反重力·AI"), "Swift built-in AI processes must be injected")
        XCTAssertTrue(generated.contains("PROCESS-NAME,Claude Helper,反重力·AI"), "Claude Helper processes must be routed to AI channel")
        XCTAssertTrue(generated.contains("DOMAIN-SUFFIX,claude.ai,反重力·AI"), "Swift built-in AI domains must be injected")
        XCTAssertTrue(generated.contains("DOMAIN-SUFFIX,ipwho.is,反重力·AI"), "Fallback purity probe ipwho.is must stay on AI channel")
        XCTAssertTrue(generated.contains("DOMAIN-SUFFIX,ipinfo.io,反重力·AI"), "Fallback purity probe ipinfo.io must stay on AI channel")
        XCTAssertFalse(generated.contains("RULE-SET,google-domain,反重力·AI"), "General Google bulk traffic should not burn AI channel by default")
        // Verify default manual strategy puts the concrete AI node before aiAutoGroup in selector
        let aiGroupRange = generated.range(of: "name: 反重力·AI")
        let nodeRange = generated.range(of: "- 美国家宽【渠道1】-01")
        let autoRange = generated.range(of: "- 渠道1择优")
        XCTAssertNotNil(aiGroupRange)
        XCTAssertNotNil(nodeRange)
        XCTAssertNotNil(autoRange)
        if let nr = nodeRange, let ar = autoRange {
            XCTAssertLessThan(nr.lowerBound, ar.lowerBound, "Default manual AI strategy must lock onto concrete leaf node first")
        }

        // Verify opt-in routeAllGoogleToAI routes google-domain into AI channel
        let googlePolicy = RulePolicySettings(routeAllGoogleToAI: true)
        let generatedWithGoogle = try await DualChannelConfigGenerator.generateConfigYAML(
            fromSourceProfilePath: tmp.path,
            socketPath: "/tmp/test.sock",
            policy: googlePolicy
        )
        XCTAssertTrue(generatedWithGoogle.contains("RULE-SET,google-domain,反重力·AI"))
    }

    func testYAMLGeneratorCustomNodeFilterPatternsAndManualStrategy() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("aether-custom-\(UUID().uuidString).yaml")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let genericYAML = """
        proxies:
          - name: "Residential-LA-01"
            type: ss
            server: 1.1.1.1
            port: 443
            cipher: aes-128-gcm
            password: supersecretpassword
          - name: "Tokyo-Fast-01"
            type: ss
            server: 2.2.2.2
            port: 443
            cipher: aes-128-gcm
            password: anotherpassword
        """
        try genericYAML.write(to: tmp, atomically: true, encoding: .utf8)

        let policy = RulePolicySettings(
            aiNodeFilterPattern: "Residential|LA",
            dailyNodeFilterPattern: "Tokyo",
            aiStrategy: .manual
        )
        let generated = try await DualChannelConfigGenerator.generateConfigYAML(
            fromSourceProfilePath: tmp.path,
            socketPath: "/tmp/test.sock",
            customRules: [CustomRuleItem(matchType: .ipCIDR, value: "2001:db8::/32", target: .direct)],
            policy: policy
        )
        XCTAssertTrue(generated.contains("IP-CIDR6,2001:db8::/32,DIRECT,no-resolve"))
        XCTAssertTrue(generated.contains("Residential-LA-01"))
        XCTAssertTrue(generated.contains("Tokyo-Fast-01"))

        let sanitized = DualChannelConfigGenerator.sanitizeYAMLForDisplay(generated)
        XCTAssertFalse(sanitized.contains("supersecretpassword"))
        XCTAssertFalse(sanitized.contains("anotherpassword"))
        XCTAssertTrue(sanitized.contains("password: ••••••••"))
    }

    // MARK: - Chunked HTTP Stream Decoder, IPMasker, Userinfo, Version & Geo Resolver

    func testStreamingChunkDecoderHandlesFragmentedChunks() {
        var decoder = UnixSocketHTTPClient.StreamingChunkDecoder()
        let chunked = "5\r\nhello\r\n6\r\n world\r\n0\r\n\r\n"
        var assembled = Data()
        var hitEOF = false

        // Feed 1-3 bytes at a time to verify split CRLF and split chunk boundaries
        let bytes = Array(chunked.utf8)
        var i = 0
        while i < bytes.count {
            let end = min(bytes.count, i + 2)
            let res = decoder.feed(Data(bytes[i..<end]))
            assembled.append(res.decoded)
            if res.eof { hitEOF = true }
            i = end
        }
        XCTAssertEqual(String(data: assembled, encoding: .utf8), "hello world")
        XCTAssertTrue(hitEOF)
    }

    func testIPMaskerAndSubscriptionUserinfoParsing() {
        XCTAssertEqual(IPMasker.mask("206.163.4.179"), "206.•••.•••.179")
        XCTAssertEqual(IPMasker.mask("2001:db8:85a3::8a2e:370:7334"), "2001:••••:••••:7334")
        XCTAssertEqual(IPMasker.maskIfIP("claude.ai"), "claude.ai")
        XCTAssertEqual(IPMasker.maskIfIP("1.2.3.4"), "1.•••.•••.4")

        let info = StandaloneEngineManager.parseUserinfo("upload=100; download=200; total=1000; expire=1799999999")
        XCTAssertEqual(info.upload, 100)
        XCTAssertEqual(info.download, 200)
        XCTAssertEqual(info.total, 1000)
        XCTAssertEqual(info.expire, 1799999999)
    }

    func testUpdaterVersionComparisonAndWhitelist() {
        let legacy = URL(string: "https://github.com/16655355004/anther/releases/download/v2.0.0/Aether.zip")!
        let current = URL(string: "https://github.com/devon-dwh/anther/releases/download/v2.2.12/Aether-2.2.12.zip")!
        let httpURL = URL(string: "http://github.com/devon-dwh/anther/releases/download/v2.2.12/Aether-2.2.12.zip")!

        XCTAssertFalse(AppUpdaterService.isTrustedGitHubReleaseURL(legacy))
        XCTAssertTrue(AppUpdaterService.isTrustedGitHubReleaseURL(current))
        XCTAssertFalse(AppUpdaterService.isTrustedGitHubReleaseURL(httpURL))

        XCTAssertTrue(AppUpdaterService.isVersion("v2.3.0", newerThan: "2.2.12"))
        XCTAssertTrue(AppUpdaterService.isVersion("2.2.13", newerThan: "2.2.12"))
        XCTAssertFalse(AppUpdaterService.isVersion("2.2.12", newerThan: "2.2.12"))
        XCTAssertFalse(AppUpdaterService.isVersion("2.2.11", newerThan: "2.2.12"))
    }

    func testRulesBackupBundleRoundTrip() throws {
        let original = RulesBackupBundle(
            version: 1,
            exportedAt: Date(timeIntervalSince1970: 1_700_000_000),
            customRules: [
                CustomRuleItem(matchType: .domainSuffix, value: "claude.ai", target: .ai),
                CustomRuleItem(matchType: .ipCIDR, value: "2001:db8::/32", target: .direct)
            ],
            rulePolicy: RulePolicySettings(
                blockQUIC: true,
                blockDoH: true,
                blockIPv6: true,
                aiNodeFilterPattern: "家宽|US",
                dailyNodeFilterPattern: "日本|新加坡",
                aiStrategy: .manual
            )
        )

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let data = try enc.encode(original)

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let restored = try dec.decode(RulesBackupBundle.self, from: data)

        XCTAssertEqual(restored.version, 1)
        XCTAssertEqual(restored.customRules.count, 2)
        XCTAssertEqual(restored.rulePolicy.aiNodeFilterPattern, "家宽|US")
        XCTAssertEqual(restored.rulePolicy.aiStrategy, .manual)
    }

    func testGeoCoordinateResolverPrefersCityForAIAndColoForDaily() {
        let ai = GeoCoordinateResolver.resolve(colo: "LAX", city: "Washington", countryCode: "US", preferCityOverColo: true)
        XCTAssertEqual(ai.label, "US-DC")
        XCTAssertGreaterThan(ai.lon, -80)

        let daily = GeoCoordinateResolver.resolve(colo: "LAX", city: nil, countryCode: "US", preferCityOverColo: false)
        XCTAssertEqual(daily.label, "LAX")
        XCTAssertLessThan(daily.lon, -115)
    }

    func testYAMLGeneratorHardensHostsTLSValidationDoHDNSAndTUN() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("aether-hardened-\(UUID().uuidString).yaml")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let subYAML = """
        hosts:
          github.com: 198.51.100.1
          accounts.google.com: 127.0.0.1
          nas.local: 192.168.1.50
          localhost: 127.0.0.1
        proxies:
          - name: "美国家宽【渠道1】-01"
            type: vless
            server: 1.2.3.4
            port: 443
            uuid: 00000000-0000-0000-0000-000000000000
            tls: true
            skip-cert-verify: true
          - name: "美国VPS直连-01"
            type: ss
            server: 5.6.7.8
            port: 443
            cipher: aes-128-gcm
            password: secret
        proxy-providers:
          extra:
            type: http
            url: "https://example.com/p.yaml"
            path: "./proxy_providers/p.yaml"
        """
        try subYAML.write(to: tmp, atomically: true, encoding: .utf8)

        let insecureCount = await DualChannelConfigGenerator.countInsecureTLSNodes(at: tmp.path)
        XCTAssertEqual(insecureCount, 1)

        let policy = RulePolicySettings(enforceTLSValidation: true)
        let generated = try await DualChannelConfigGenerator.generateConfigYAML(
            fromSourceProfilePath: tmp.path,
            socketPath: "/tmp/test.sock",
            policy: policy
        )

        // Public host hijacks stripped; safe local hosts kept
        XCTAssertFalse(generated.contains("198.51.100.1"))
        XCTAssertTrue(generated.contains("nas.local: 192.168.1.50"))

        // Enforced TLS validation turns skip-cert-verify off
        XCTAssertFalse(generated.contains("skip-cert-verify: true"))
        XCTAssertTrue(generated.contains("skip-cert-verify: false"))

        // Hardened TUN & DNS & DoH/DoT anti-bypass
        XCTAssertTrue(generated.contains("mtu: 1400"))
        XCTAssertTrue(generated.contains("endpoint-independent-nat: true"))
        XCTAssertTrue(generated.contains("100.64.0.0/10"))
        XCTAssertTrue(generated.contains("https://223.5.5.5/dns-query"))
        XCTAssertTrue(generated.contains("+.claude.ai"))
        XCTAssertTrue(generated.contains("DOMAIN,doh.dns.apple.com,REJECT"))
        XCTAssertTrue(generated.contains("DOMAIN,mask.icloud.com,REJECT"))
        XCTAssertTrue(generated.contains("AND,((NETWORK,tcp),(DST-PORT,853)),REJECT"))
        XCTAssertTrue(generated.contains("expected-status: 204"))
    }

    func testNodeRecommenderIgnoresLatencyAndMatchesChannelRole() {
        let proxies: [String: MihomoProxyNode] = [
            "剩余流量: 99GB": MihomoProxyNode(name: "剩余流量: 99GB", type: "Shadowsocks", udp: true, now: nil, all: nil, history: [ProxyHistoryItem(time: nil, delay: 5)], alive: true),
            "香港-低延迟VPS": MihomoProxyNode(name: "香港-低延迟VPS", type: "Shadowsocks", udp: true, now: nil, all: nil, history: [ProxyHistoryItem(time: nil, delay: 18)], alive: true),
            "美国家宽【渠道1】-主线": MihomoProxyNode(name: "美国家宽【渠道1】-主线", type: "Hysteria2", udp: true, now: nil, all: nil, history: [ProxyHistoryItem(time: nil, delay: 240)], alive: true),
            "美国家宽【渠道1】-备线": MihomoProxyNode(name: "美国家宽【渠道1】-备线", type: "Hysteria2", udp: true, now: nil, all: nil, history: [ProxyHistoryItem(time: nil, delay: 180)], alive: true),
            "美国VPS直连-主线": MihomoProxyNode(name: "美国VPS直连-主线", type: "Hysteria2", udp: true, now: nil, all: nil, history: [ProxyHistoryItem(time: nil, delay: 190)], alive: true),
            "美国VPS直连-备线": MihomoProxyNode(name: "美国VPS直连-备线", type: "Hysteria2", udp: true, now: nil, all: nil, history: [ProxyHistoryItem(time: nil, delay: 120)], alive: true)
        ]

        // AI selector with fallback strategy recommends fallback auto group regardless of latency
        let aiGroup = MihomoProxyNode(
            name: DualChannelConfigGenerator.aiChannelGroup,
            type: "Selector",
            udp: nil,
            now: "美国家宽【渠道1】-备线",
            all: ["渠道1择优", "美国家宽【渠道1】-主线", "美国家宽【渠道1】-备线", "香港-低延迟VPS"],
            history: nil,
            alive: true
        )
        XCTAssertEqual(
            NodeRecommender.recommend(for: aiGroup, allProxies: proxies, aiStrategy: .fallback)?.nodeName,
            "渠道1择优"
        )

        // Manual AI strategy (or fallback leaf group) recommends US residential primary over faster HK/backup
        XCTAssertEqual(
            NodeRecommender.recommend(for: aiGroup, allProxies: proxies, aiStrategy: .manual)?.nodeName,
            "美国家宽【渠道1】-主线"
        )

        // Daily selector recommends 高速直连, never burning AI channel
        let dailyGroup = MihomoProxyNode(
            name: DualChannelConfigGenerator.dailyChannelGroup,
            type: "Selector",
            udp: nil,
            now: "反重力·AI",
            all: ["高速直连", "反重力·AI", "美国VPS直连-主线", "DIRECT"],
            history: nil,
            alive: true
        )
        XCTAssertEqual(
            NodeRecommender.recommend(for: dailyGroup, allProxies: proxies)?.nodeName,
            "高速直连"
        )

        // Generic/daily leaf group ignores info noise and prefers primary direct over lower-latency backup
        let dailyFast = MihomoProxyNode(
            name: DualChannelConfigGenerator.dailyFastGroup,
            type: "URLTest",
            udp: nil,
            now: "美国VPS直连-备线",
            all: ["剩余流量: 99GB", "美国VPS直连-备线", "美国VPS直连-主线"],
            history: nil,
            alive: true
        )
        XCTAssertEqual(
            NodeRecommender.recommend(for: dailyFast, allProxies: proxies)?.nodeName,
            "美国VPS直连-主线"
        )
    }

    func testNodeRecommenderPickTopFourUsesSpeedWhenAnalyzingAndAvoidsDeadNodes() {
        let proxies: [String: MihomoProxyNode] = [
            "美国家宽【渠道1】-主线": MihomoProxyNode(name: "美国家宽【渠道1】-主线", type: "Vless", udp: true, now: nil, all: nil, history: [], alive: false),
            "美国家宽【渠道1】-CF": MihomoProxyNode(name: "美国家宽【渠道1】-CF", type: "Vless", udp: true, now: nil, all: nil, history: [ProxyHistoryItem(time: nil, delay: 210)], alive: true),
            "VPS11-家宽【渠道1】-HY2": MihomoProxyNode(name: "VPS11-家宽【渠道1】-HY2", type: "Hysteria2", udp: true, now: nil, all: nil, history: [ProxyHistoryItem(time: nil, delay: 190)], alive: true),
            "美国VPS直连-主线": MihomoProxyNode(name: "美国VPS直连-主线", type: "Vless", udp: true, now: nil, all: nil, history: [ProxyHistoryItem(time: nil, delay: 230)], alive: true),
            "美国VPS直连-CF": MihomoProxyNode(name: "美国VPS直连-CF", type: "Vless", udp: true, now: nil, all: nil, history: [ProxyHistoryItem(time: nil, delay: 145)], alive: true),
            "美国VPS直连-HY2": MihomoProxyNode(name: "美国VPS直连-HY2", type: "Hysteria2", udp: true, now: nil, all: nil, history: [ProxyHistoryItem(time: nil, delay: 175)], alive: true)
        ]

        let aiGroup = MihomoProxyNode(
            name: DualChannelConfigGenerator.aiChannelGroup,
            type: "Selector",
            udp: nil,
            now: "渠道1择优",
            all: ["渠道1择优", "美国家宽【渠道1】-主线", "美国家宽【渠道1】-CF", "VPS11-家宽【渠道1】-HY2"],
            history: nil,
            alive: true
        )
        let dailyGroup = MihomoProxyNode(
            name: DualChannelConfigGenerator.dailyChannelGroup,
            type: "Selector",
            udp: nil,
            now: "高速直连",
            all: ["高速直连", "反重力·AI", "美国VPS直连-主线", "美国VPS直连-CF", "美国VPS直连-HY2", "DIRECT"],
            history: nil,
            alive: true
        )

        let picked = NodeRecommender.pickTopFour(groups: [aiGroup, dailyGroup], allProxies: proxies, useLatency: true)
        XCTAssertEqual(picked.count, 4)
        // Dead AI primary (no delay) should NOT win #1 when reachable US residential nodes exist
        XCTAssertNotEqual(picked[0].nodeName, "美国家宽【渠道1】-主线")
        XCTAssertEqual(picked[0].role, .aiPrimary)
        XCTAssertEqual(picked[1].role, .aiBackup)
        XCTAssertEqual(picked[2].role, .dailyPrimary)
        XCTAssertEqual(picked[2].nodeName, "美国VPS直连-CF", "Fastest reachable daily node should win daily primary")
        XCTAssertEqual(picked[3].role, .dailyBackup)
    }

    func testYAMLGeneratorConcordModeUsesHTTPControllerAndSmartGroup() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("aether-test-concord-\(UUID().uuidString).yaml")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let subYAML = """
        proxies:
          - name: "US-Residential-01"
            type: ss
            server: 1.2.3.4
            port: 443
            cipher: aes-128-gcm
            password: secret
          - name: "SG-Fast-01"
            type: ss
            server: 5.6.7.8
            port: 443
            cipher: aes-128-gcm
            password: secret
        """
        try subYAML.write(to: tmp, atomically: true, encoding: .utf8)

        let generated = try await DualChannelConfigGenerator.generateConfigYAML(
            fromSourceProfilePath: tmp.path,
            socketPath: "/var/run/aether/mihomo.sock",
            enableTun: true,
            coreKind: .concord,
            httpControllerAddress: "127.0.0.1:19097",
            controllerSecret: "deadbeef1234"
        )

        XCTAssertTrue(generated.contains("external-controller: 127.0.0.1:19097"))
        XCTAssertTrue(generated.contains("secret: deadbeef1234"))
        XCTAssertFalse(generated.contains("external-controller-unix"))
        XCTAssertFalse(generated.contains("stack: mixed"))
        XCTAssertFalse(generated.contains("endpoint-independent-nat"))
        XCTAssertTrue(generated.contains("type: smart"))
    }

    func testYAMLGeneratorPreserveGroupsHostingMode() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("aether-test-preserve-\(UUID().uuidString).yaml")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let subYAML = """
        proxies:
          - name: "JP-01"
            type: ss
            server: 1.2.3.4
            port: 443
            cipher: aes-128-gcm
            password: secret
        proxy-groups:
          - name: "MyCustomProxy"
            type: select
            proxies: ["JP-01", "DIRECT"]
        rules:
          - DOMAIN-SUFFIX,example.com,MyCustomProxy
          - MATCH,MyCustomProxy
        """
        try subYAML.write(to: tmp, atomically: true, encoding: .utf8)

        var policy = RulePolicySettings()
        policy.hostingMode = .preserveGroups
        let custom = [CustomRuleItem(matchType: .domainSuffix, value: "claude.ai", target: .ai)]

        let generated = try await DualChannelConfigGenerator.generateConfigYAML(
            fromSourceProfilePath: tmp.path,
            socketPath: "/tmp/test.sock",
            customRules: custom,
            policy: policy
        )

        XCTAssertTrue(generated.contains("MyCustomProxy"))
        XCTAssertFalse(generated.contains("反重力·AI"))
        XCTAssertTrue(generated.contains("DOMAIN-SUFFIX,claude.ai,MyCustomProxy"))
        XCTAssertTrue(generated.contains("DOMAIN,doh.dns.apple.com,REJECT"))
    }

    func testLivePatchVsStructuralPolicyClassification() {
        let base = RulePolicySettings()
        var liveOnly = base
        liveOnly.mixedPort = 7891
        liveOnly.allowLan = true
        liveOnly.blockIPv6 = false
        XCTAssertTrue(liveOnly.matchesStructuralConfig(base))

        var structural = base
        structural.hostingMode = .preserveGroups
        XCTAssertFalse(structural.matchesStructuralConfig(base))
    }

    func testCoreBinaryManagerChecksumVersionAndWhitelist() {
        let sums = """
        e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  concord-v0.1.1.3-aarch64-apple-darwin.tar.gz
        aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa *other.tar.gz
        """
        XCTAssertEqual(
            CoreBinaryManager.extractSHA256(fromSumsFile: sums, assetName: "concord-v0.1.1.3-aarch64-apple-darwin.tar.gz"),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        XCTAssertTrue(CoreBinaryManager.isSameOrNewer(local: "v1.19.36", remote: "v1.19.35"))
        XCTAssertTrue(CoreBinaryManager.isSameOrNewer(local: "v0.1.1+3", remote: "v0.1.1+3"))
        XCTAssertFalse(CoreBinaryManager.isSameOrNewer(local: "v1.19.30", remote: "v1.19.36"))
        XCTAssertTrue(CoreBinaryManager.isAllowedDownloadURL(URL(string: "https://github.com/concord-net/concord/releases/download/v0.1.1+3/concord.tar.gz")!))
        XCTAssertFalse(CoreBinaryManager.isAllowedDownloadURL(URL(string: "https://evil.example.com/concord.tar.gz")!))
        XCTAssertFalse(CoreBinaryManager.isAllowedDownloadURL(URL(string: "http://github.com/concord")!))
    }

    func testExitProbeServiceSemanticAIUnlockClassification() {
        let ok = ExitProbeService.classifyAIProbeResponse(serviceID: "claude", statusCode: 200, headers: [:], bodySnippet: "loc=US\ncolo=SJC", traceLoc: "US")
        XCTAssertEqual(ok.status, .available)

        let hk = ExitProbeService.classifyAIProbeResponse(serviceID: "claude", statusCode: 200, headers: [:], bodySnippet: "loc=HK\ncolo=HKG", traceLoc: "HK")
        XCTAssertEqual(hk.status, .unsupportedRegion)

        let cfChallenge = ExitProbeService.classifyAIProbeResponse(serviceID: "openai", statusCode: 403, headers: ["cf-mitigated": "challenge"], bodySnippet: "Just a moment...", traceLoc: "US")
        XCTAssertEqual(cfChallenge.status, .blocked)

        let geo451 = ExitProbeService.classifyAIProbeResponse(serviceID: "gemini", statusCode: 451, headers: [:], bodySnippet: "", traceLoc: nil)
        XCTAssertEqual(geo451.status, .unsupportedRegion)
    }

    func testDNSLogParserAndURLSchemeParsing() {
        let entry = MihomoLogEntry(type: "debug", payload: "[DNS] claude.ai --> [198.18.0.42] A")
        let parsed = DNSLogParser.parseLogEntry(entry)
        XCTAssertEqual(parsed?.domain, "claude.ai")
        XCTAssertEqual(parsed?.isFakeIP, true)
        XCTAssertEqual(parsed?.recordType, "A")

        let url = URL(string: "clash://install-config?url=https%3A%2F%2Fsub.example.com%2Fprofile&name=MySub")!
        let sub = DNSLogParser.parseSubscriptionURLScheme(url)
        XCTAssertEqual(sub?.url, "https://sub.example.com/profile")
        XCTAssertEqual(sub?.name, "MySub")

        let invalid = URL(string: "https://sub.example.com/profile")!
        XCTAssertNil(DNSLogParser.parseSubscriptionURLScheme(invalid))

        XCTAssertTrue(StandaloneEngineManager.isHTTPSURL(URL(string: "https://sub.example.com/a")!))
        XCTAssertFalse(StandaloneEngineManager.isHTTPSURL(URL(string: "http://sub.example.com/a")!))
        XCTAssertFalse(StandaloneEngineManager.isHTTPSURL(URL(string: "file:///etc/passwd")!))
    }

    func testFullBackupBundleRoundTrip() throws {
        let bundle = FullBackupBundle(
            version: 1,
            exportedAt: Date(timeIntervalSince1970: 1_750_000_000),
            preferredCore: .concord,
            customRules: [CustomRuleItem(matchType: .domainSuffix, value: "anthropic.com", target: .ai)],
            rulePolicy: RulePolicySettings(hostingMode: .preserveGroups),
            subscriptions: [FullBackupBundle.SubscriptionBackupEntry(name: "SubA", url: "https://example.com/sub", localYAML: nil)],
            ipDriftGuardEnabled: true,
            maskIPAddresses: true,
            showMenuBarSpeed: false,
            subscriptionAutoUpdate: .every24Hours
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let data = try enc.encode(bundle)
        let restored = try dec.decode(FullBackupBundle.self, from: data)
        XCTAssertEqual(restored.preferredCore, .concord)
        XCTAssertEqual(restored.rulePolicy.hostingMode, .preserveGroups)
        XCTAssertEqual(restored.subscriptions.first?.name, "SubA")
    }

    func testTarZipSlipGuardAndLocalYAMLValidation() async throws {
        XCTAssertTrue(CoreBinaryManager.validateTarEntriesSafe("concord-v0.1.1/concord\nconcord-v0.1.1/LICENSE\n"))
        XCTAssertFalse(CoreBinaryManager.validateTarEntriesSafe("../../Library/LaunchAgents/evil.plist\n"))
        XCTAssertFalse(CoreBinaryManager.validateTarEntriesSafe("/usr/local/bin/evil\n"))

        let badFile = FileManager.default.temporaryDirectory.appendingPathComponent("aether-bad-\(UUID().uuidString).yaml")
        let goodFile = FileManager.default.temporaryDirectory.appendingPathComponent("aether-good-\(UUID().uuidString).yaml")
        defer {
            try? FileManager.default.removeItem(at: badFile)
            try? FileManager.default.removeItem(at: goodFile)
        }

        try "hello: world\n".write(to: badFile, atomically: true, encoding: .utf8)
        do {
            try await DualChannelConfigGenerator.validateSubscriptionYAML(at: badFile.path)
            XCTFail("Expected validation error for YAML without proxies/proxy-providers")
        } catch {
            // Expected
        }

        try "proxies:\n  - name: US-1\n    type: ss\n    server: 1.1.1.1\n    port: 443\n".write(to: goodFile, atomically: true, encoding: .utf8)
        try await DualChannelConfigGenerator.validateSubscriptionYAML(at: goodFile.path)
    }

    func testProcessRunnerForcesUTF8LocaleUnderFinderASCIIEnv() throws {
        // Simulates macOS Finder/Dock launch where LANG/LC_ALL are unset or C (US-ASCII)
        let out = try ProcessRunner.runSync(
            executable: "/usr/bin/ruby",
            arguments: ["-EUTF-8:UTF-8", "-e", "# encoding: utf-8\nputs '反重力·AI'"],
            environment: ["LANG": "C", "LC_ALL": "C"]
        )
        XCTAssertEqual(out.status, 0)
        XCTAssertEqual(out.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "反重力·AI")
    }

    func testAdvancedOverridesTunStackFiltersAndSafeMergeYAML() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("aether-adv-\(UUID().uuidString).yaml")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let subYAML = """
        proxies:
          - name: "US-Residential-01"
            type: ss
            server: 1.2.3.4
            port: 443
            cipher: aes-128-gcm
            password: secret
        """
        try subYAML.write(to: tmp, atomically: true, encoding: .utf8)

        let mergeYAML = """
        external-controller: 0.0.0.0:9999
        secret: evil-override
        tun:
          mtu: 1500
        dns:
          prefer-h3: true
        prepend-rules:
          - DOMAIN-SUFFIX,corp.internal,DIRECT
        append-rules:
          - DOMAIN-SUFFIX,extra.tail,DIRECT
        """

        try await DualChannelConfigGenerator.validateMergeYAML(mergeYAML)

        let policy = RulePolicySettings(
            tunStack: .gvisor,
            extraFakeIPFilters: ["+.corp.internal", "*.dev.local"],
            extraRouteExcludeCIDRs: ["198.19.0.0/16", "10.200.0.0/16"],
            advancedMergeYAML: mergeYAML
        )
        let generated = try await DualChannelConfigGenerator.generateConfigYAML(
            fromSourceProfilePath: tmp.path,
            socketPath: "/var/run/aether/mihomo.sock",
            policy: policy
        )

        XCTAssertTrue(generated.contains("stack: gvisor"))
        XCTAssertTrue(generated.contains("mtu: 1500"))
        XCTAssertTrue(generated.contains("prefer-h3: true"))
        XCTAssertTrue(generated.contains("+.corp.internal"))
        XCTAssertTrue(generated.contains("198.19.0.0/16"))
        XCTAssertTrue(generated.contains("10.200.0.0/16"))
        XCTAssertTrue(generated.contains("DOMAIN-SUFFIX,corp.internal,DIRECT"))
        XCTAssertTrue(generated.contains("DOMAIN-SUFFIX,extra.tail,DIRECT"))
        // Protected controller keys must NEVER be overwritten by Merge YAML
        XCTAssertFalse(generated.contains("0.0.0.0:9999"))
        XCTAssertFalse(generated.contains("evil-override"))
        XCTAssertTrue(generated.contains("/var/run/aether/mihomo.sock"))

        // Malicious Ruby deserialization gadget in Merge YAML must be rejected
        do {
            try await DualChannelConfigGenerator.validateMergeYAML("--- !ruby/object:Gem::Installer\ni: x\n")
            XCTFail("Malicious Ruby object in Merge YAML must be rejected")
        } catch {
            // Expected
        }
    }
}
