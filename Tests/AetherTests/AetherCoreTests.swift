import Foundation
import XCTest
@testable import Aether

final class AetherCoreTests: XCTestCase {

    // MARK: - P2-1: Real IPv4 / IPv6 CIDR Matching & Rule Sanitization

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

    @MainActor
    func testSanitizeRuleValueRejectsInvalidCIDRAndNormalizesDomains() {
        XCTAssertNil(ProxyStore.sanitizeRuleValue("foo/24", type: .ipCIDR))
        XCTAssertNil(ProxyStore.sanitizeRuleValue("999.1.1.1/24", type: .ipCIDR))
        XCTAssertNil(ProxyStore.sanitizeRuleValue("192.168.1.0/33", type: .ipCIDR))
        XCTAssertEqual(ProxyStore.sanitizeRuleValue("192.168.1.10", type: .ipCIDR), "192.168.1.10/32")
        XCTAssertEqual(ProxyStore.sanitizeRuleValue("192.168.1.0/24", type: .ipCIDR), "192.168.1.0/24")
        XCTAssertEqual(ProxyStore.sanitizeRuleValue("https://*.Example.COM/path", type: .domainSuffix), "example.com")
    }

    // MARK: - P0-1, P0-4, P1-1: YAML Safe Load, Provider Preservation & AI Fallback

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
            // Expected failure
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
        XCTAssertTrue(generated.contains("type: fallback"), "AI channel auto group must use fallback instead of low-tolerance url-test")
    }

    // MARK: - P0-3: Updater Trusted Repository Whitelist

    func testUpdaterRejectsLegacyRepoPrefix() {
        let legacy = URL(string: "https://github.com/16655355004/anther/releases/download/v2.0.0/Aether.zip")!
        let current = URL(string: "https://github.com/devon-dwh/anther/releases/download/v2.2.12/Aether-2.2.12.zip")!
        let httpURL = URL(string: "http://github.com/devon-dwh/anther/releases/download/v2.2.12/Aether-2.2.12.zip")!

        XCTAssertFalse(AppUpdaterService.isTrustedGitHubReleaseURL(legacy))
        XCTAssertTrue(AppUpdaterService.isTrustedGitHubReleaseURL(current))
        XCTAssertFalse(AppUpdaterService.isTrustedGitHubReleaseURL(httpURL))
    }
}
