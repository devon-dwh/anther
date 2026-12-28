import Foundation

/// Generates Aether's dual-channel zero-leak Mihomo configuration from a raw subscription YAML:
/// - Channel 1 (`反重力·AI`): Locked to US Residential / AI nodes for Antigravity + AI Web/CLI + Google OAuth
/// - Channel 2 (`日常海外`): Fast direct overseas nodes (default) or switchable to Residential for general browsing
/// - Domestic (`DIRECT`): China domains, China IPs (no-resolve), LAN & loopback
/// Works out-of-the-box for both dual-channel residential subscriptions and generic Clash/Mihomo subscriptions.
enum DualChannelConfigGenerator {
    static let aiChannelGroup = "反重力·AI"
    static let aiAutoGroup = "渠道1择优"
    static let dailyChannelGroup = "日常海外"
    static let dailyFastGroup = "高速直连"

    static let builtInAIProcesses: [String] = [
        "Antigravity", "Antigravity Helper", "language_server", "agy",
        "claude", "Claude",
        "codex", "Codex", "Codex (Aperitif)", "ChatGPT", "node_repl",
        "Cursor", "Cursor Helper", "Windsurf", "Warp",
        "Gemini", "opencode", "magpie", "magpie-bun"
    ]

    static let builtInAIDomains: [String] = [
        "daily-cloudcode-pa.googleapis.com",
        "jetski-webchannel.googleapis.com",
        "aicode.googleapis.com",
        "cloudcode-pa.googleapis.com",
        "generativelanguage.googleapis.com",
        "gemini.google.com",
        "aistudio.google.com",
        "notebooklm.google.com",
        "deepmind.com",
        "accounts.google.com",
        "oauthaccountmanager.googleapis.com",
        "anthropic.com", "claude.ai", "claude.com", "claudeusercontent.com",
        "statsigapi.net", "statsig.com", "featuregates.org",
        "intercom.io", "intercomcdn.com",
        "openai.com", "chatgpt.com", "oaistatic.com", "oaiusercontent.com",
        "sora.com", "auth0.com", "arkoselabs.com", "funcaptcha.com", "livekit.cloud",
        "stripe.com", "stripe.network", "hcaptcha.com", "challenges.cloudflare.com", "ippure.com",
        "cursor.sh", "cursor.com", "codeium.com", "windsurf.com",
        "githubcopilot.com", "grazie.ai", "jetbrains.ai",
        "x.ai", "grok.com", "perplexity.ai", "openrouter.ai", "huggingface.co", "hf.co"
    ]

    /// Generates a full validated YAML config string off the main thread using macOS built-in Ruby YAML/JSON parser
    /// via deadlock-free `ProcessRunner` (safe for arbitrarily large subscriptions > 64KB).
    static func generateConfigYAML(
        fromSourceProfilePath sourcePath: String,
        socketPath: String,
        customRules: [CustomRuleItem] = [],
        policy: RulePolicySettings = RulePolicySettings(),
        enableTun: Bool = true
    ) async throws -> String {
        let activeRuleLines = customRules.filter(\.enabled).map(\.mihomoRuleString)
        let customRulesJSON = (try? String(data: JSONEncoder().encode(activeRuleLines), encoding: .utf8)) ?? "[]"
        let policyJSON = (try? String(data: JSONEncoder().encode(policy), encoding: .utf8)) ?? "{}"
        let aiProcessesJSON = (try? String(data: JSONEncoder().encode(builtInAIProcesses), encoding: .utf8)) ?? "[]"
        let aiDomainsJSON = (try? String(data: JSONEncoder().encode(builtInAIDomains), encoding: .utf8)) ?? "[]"
        let enableTunArg = enableTun ? "true" : "false"

        let rubyScript = #"""
require 'yaml'
require 'json'
require 'date'
require 'time'

src = ARGV[0]
sock = ARGV[1]
custom_rules = JSON.parse(ARGV[2] || "[]")
policy = JSON.parse(ARGV[3] || "{}")
enable_tun = (ARGV[4] != "false")
ai_processes = JSON.parse(ARGV[5] || "[]")
ai_domains = JSON.parse(ARGV[6] || "[]")
raw_yaml = File.read(src, encoding: 'UTF-8')
cfg = YAML.safe_load(raw_yaml, permitted_classes: [Symbol, Date, Time], aliases: true)
raise "订阅 YAML 顶层必须是字典对象" unless cfg.is_a?(Hash)

block_quic = policy.key?("blockQUIC") ? policy["blockQUIC"] : true
block_doh = policy.key?("blockDoH") ? policy["blockDoH"] : true
block_ipv6 = policy.key?("blockIPv6") ? policy["blockIPv6"] : true
sniffer_enabled = policy.key?("snifferEnabled") ? policy["snifferEnabled"] : true
strict_route = policy.key?("strictRoute") ? policy["strictRoute"] : true
enforce_tls_validation = policy.key?("enforceTLSValidation") ? policy["enforceTLSValidation"] : false
allow_lan = policy.key?("allowLan") ? policy["allowLan"] : false
mixed_port = (policy["mixedPort"] || 7890).to_i
mixed_port = 7890 if mixed_port < 1024 || mixed_port > 65535
ai_filter_custom = (policy["aiNodeFilterPattern"] || "").to_s.strip
daily_filter_custom = (policy["dailyNodeFilterPattern"] || "").to_s.strip
ai_strategy = (policy["aiStrategy"] || "fallback").to_s.strip
ai_strategy = "fallback" unless ["fallback", "select"].include?(ai_strategy)

def match_pattern_list(names, pattern)
  return [] if pattern.empty?
  begin
    re = Regexp.new(pattern, Regexp::IGNORECASE)
    names.select { |n| n =~ re }
  rescue RegexpError
    tokens = pattern.split(/[|,，\s]+/).map(&:strip).reject(&:empty?)
    names.select { |n| tokens.any? { |t| n.downcase.include?(t.downcase) } }
  end
end

ai_group = "反重力·AI"
ai_auto = "渠道1择优"
daily_group = "日常海外"
daily_fast = "高速直连"

# 1. Sanitize hosts: only keep safe local/LAN host entries so untrusted subscriptions cannot hijack public domains
if cfg["hosts"].is_a?(Hash)
  clean_hosts = {}
  cfg["hosts"].each do |k, v|
    ck = k.to_s.delete("\r").strip
    lower_k = ck.downcase
    next unless lower_k == "localhost" || lower_k.end_with?(".local", ".lan", ".internal", ".arpa")
    cv = v.is_a?(Array) ? v.map { |x| x.to_s.delete("\r").strip } : v.to_s.delete("\r").strip
    clean_hosts[ck] = cv
  end
  if clean_hosts.empty?
    cfg.delete("hosts")
  else
    cfg["hosts"] = clean_hosts
  end
end

# 2. Core global settings
cfg["mode"] = "rule"
cfg["mixed-port"] = mixed_port
cfg["allow-lan"] = allow_lan
cfg["log-level"] = "info"
cfg["ipv6"] = !block_ipv6
cfg["unified-delay"] = true
cfg["tcp-concurrent"] = true
cfg["keep-alive-idle"] = 15
cfg["keep-alive-interval"] = 15
cfg["find-process-mode"] = "strict"
cfg["external-controller"] = ""
cfg["external-controller-unix"] = sock
cfg["profile"] = { "store-selected" => true }

# 3. Root TUN lockdown (macOS; disabled in unprivileged standalone mode)
# MTU 1400 avoids fragmentation/PMTU blackholes over Hysteria2/WireGuard/PPPoE;
# route-exclude-address preserves LAN, Docker, Tailscale (100.64.0.0/10), and link-local traffic.
cfg["tun"] = {
  "enable" => enable_tun,
  "stack" => "mixed",
  "auto-route" => enable_tun,
  "strict-route" => strict_route,
  "auto-detect-interface" => true,
  "endpoint-independent-nat" => true,
  "dns-hijack" => ["any:53", "tcp://any:53"],
  "route-exclude-address" => [
    "192.168.0.0/16",
    "10.0.0.0/8",
    "172.16.0.0/12",
    "100.64.0.0/10",
    "169.254.0.0/16",
    "fc00::/7",
    "fe80::/10"
  ],
  "mtu" => 1400
}

# 4. Sniffer
cfg["sniffer"] = {
  "enable" => sniffer_enabled,
  "force-dns-mapping" => true,
  "parse-pure-ip" => true,
  "override-destination" => true,
  "sniff" => {
    "HTTP" => { "ports" => [80, "8080-8880"], "override-destination" => true },
    "TLS" => { "ports" => [443, 8443] },
    "QUIC" => { "ports" => [443, 8443] }
  },
  "skip-domain" => ["Mijia Cloud", "+.push.apple.com"]
}

# 5. Extract proxy names for Dual Channels (smart matching + safe fallback for ANY subscription)
proxies = cfg["proxies"].is_a?(Array) ? cfg["proxies"] : []
if enforce_tls_validation
  proxies.each do |p|
    next unless p.is_a?(Hash)
    p["skip-cert-verify"] = false if p.key?("skip-cert-verify")
  end
end
all_proxy_names = proxies.map { |p| p.is_a?(Hash) ? p["name"] : nil }.compact.uniq
providers = cfg["proxy-providers"].is_a?(Hash) ? cfg["proxy-providers"] : {}
if enforce_tls_validation
  providers.each_value do |prov|
    next unless prov.is_a?(Hash)
    ov = prov["override"].is_a?(Hash) ? prov["override"].dup : {}
    ov["skip-cert-verify"] = false
    prov["override"] = ov
  end
end
has_vps11 = providers.key?("vps11")
provider_names = providers.keys

ch1_nodes = []
if !ai_filter_custom.empty?
  ch1_nodes = match_pattern_list(all_proxy_names, ai_filter_custom)
end
if ch1_nodes.empty?
  ch1_nodes = all_proxy_names.select { |n| n.include?("美国家宽【渠道1】") }
end
if ch1_nodes.empty?
  ch1_nodes = all_proxy_names.select { |n| n =~ /家宽|住宅|ISP|Static|静态|美国|US|🇺🇸/i }
end
if ch1_nodes.empty? && !all_proxy_names.empty?
  ch1_nodes = all_proxy_names
end

direct_vps_nodes = []
if !daily_filter_custom.empty?
  direct_vps_nodes = match_pattern_list(all_proxy_names, daily_filter_custom)
end
if direct_vps_nodes.empty?
  direct_vps_nodes = all_proxy_names.select { |n| n.include?("美国VPS直连") }
end
if direct_vps_nodes.empty?
  non_ch1 = all_proxy_names - ch1_nodes
  direct_vps_nodes = non_ch1.empty? ? all_proxy_names : non_ch1
end

# Preserve all proxy-providers (never drop third-party providers when vps11 exists)
cfg["proxy-providers"] = providers unless providers.empty?

if all_proxy_names.empty? && provider_names.empty?
  STDERR.puts "订阅中未找到任何可用代理节点或 proxy-provider"
  exit 2
end

# Pin AI traffic to primary residential node via `fallback` (or manual `select` when configured)
ai_auto_def = {
  "name" => ai_auto,
  "type" => "fallback",
  "url" => "https://www.gstatic.com/generate_204",
  "expected-status" => 204,
  "interval" => 120,
  "timeout" => 5000,
  "lazy" => false
}
ai_auto_def["proxies"] = ch1_nodes unless ch1_nodes.empty?
if has_vps11 && ai_filter_custom.empty?
  ai_auto_def["use"] = ["vps11"]
  ai_auto_def["filter"] = "家宽【渠道1】-HY2$"
elsif ch1_nodes.empty? && !provider_names.empty?
  ai_auto_def["use"] = provider_names
  ai_auto_def["filter"] = ai_filter_custom unless ai_filter_custom.empty?
end

ai_select_members = (ai_strategy == "select" && !ch1_nodes.empty?) ? (ch1_nodes + [ai_auto]) : ([ai_auto] + ch1_nodes)
ai_select_def = {
  "name" => ai_group,
  "type" => "select",
  "proxies" => ai_select_members.uniq
}
if has_vps11 && ai_filter_custom.empty?
  ai_select_def["use"] = ["vps11"]
  ai_select_def["filter"] = "家宽【渠道1】-HY2$"
elsif ch1_nodes.empty? && !provider_names.empty?
  ai_select_def["use"] = provider_names
  ai_select_def["filter"] = ai_filter_custom unless ai_filter_custom.empty?
end

daily_fast_proxies = direct_vps_nodes.empty? ? ch1_nodes : direct_vps_nodes
daily_fast_def = {
  "name" => daily_fast,
  "type" => "url-test",
  "url" => "https://www.gstatic.com/generate_204",
  "expected-status" => 204,
  "interval" => 120,
  "tolerance" => 50,
  "timeout" => 5000,
  "lazy" => false
}
daily_fast_def["proxies"] = daily_fast_proxies unless daily_fast_proxies.empty?
if has_vps11 && daily_filter_custom.empty? && !direct_vps_nodes.empty?
  daily_fast_def["use"] = ["vps11"]
  daily_fast_def["filter"] = "美国直连-HY2$"
elsif daily_fast_proxies.empty? && !provider_names.empty?
  daily_fast_def["use"] = provider_names
  daily_fast_def["filter"] = daily_filter_custom unless daily_filter_custom.empty?
end

daily_select_def = {
  "name" => daily_group,
  "type" => "select",
  "proxies" => ([daily_fast, ai_group] + direct_vps_nodes + ["DIRECT"]).uniq
}
if has_vps11 && daily_filter_custom.empty? && !direct_vps_nodes.empty?
  daily_select_def["use"] = ["vps11"]
  daily_select_def["filter"] = "美国直连-HY2$"
elsif daily_fast_proxies.empty? && !provider_names.empty?
  daily_select_def["use"] = provider_names
  daily_select_def["filter"] = daily_filter_custom unless daily_filter_custom.empty?
end

cfg["proxy-groups"] = [
  ai_select_def,
  daily_select_def,
  ai_auto_def,
  daily_fast_def
]

# 6. Zero-leak Dual-Channel DNS
ai_dns_servers = [
  "https://cloudflare-dns.com/dns-query##{ai_group}",
  "https://dns.google/dns-query##{ai_group}"
]
nameserver_policy = {
  "rule-set:private-domain,china-domain" => [
    "https://dns.alidns.com/dns-query",
    "https://doh.pub/dns-query"
  ],
  "rule-set:ai-domain,google-domain" => ai_dns_servers
}
if !ai_domains.empty?
  ai_domain_policy_key = ai_domains.map { |d| "+.#{d}" }.join(",")
  nameserver_policy[ai_domain_policy_key] = ai_dns_servers
end

cfg["dns"] = {
  "enable" => true,
  "ipv6" => !block_ipv6,
  "prefer-h3" => false,
  "use-hosts" => true,
  "use-system-hosts" => false,
  "respect-rules" => true,
  "enhanced-mode" => "fake-ip",
  "fake-ip-range" => "198.18.0.1/16",
  "fake-ip-filter-mode" => "blacklist",
  "fake-ip-filter" => [
    "*.lan", "*.local", "*.arpa",
    "localhost.ptlogin2.qq.com",
    "*.msftncsi.com", "www.msftconnecttest.com",
    "time.*.com", "ntp.*.com",
    "+.stun.*.*", "+.stun.*.*.*",
    "+.weixin.qq.com", "+.wechat.com", "+.work.weixin.qq.com",
    "+.qq.com", "+.qpic.cn", "+.qlogo.cn", "+.gtimg.cn", "+.tenpay.com",
    "+.feishu.cn", "+.dingtalk.com"
  ],
  "default-nameserver" => [
    "https://223.5.5.5/dns-query",
    "https://1.12.12.12/dns-query"
  ],
  "proxy-server-nameserver" => [
    "https://dns.alidns.com/dns-query",
    "https://doh.pub/dns-query"
  ],
  "direct-nameserver" => [
    "https://dns.alidns.com/dns-query",
    "https://doh.pub/dns-query"
  ],
  "direct-nameserver-follow-policy" => false,
  "nameserver-policy" => nameserver_policy,
  "nameserver" => [
    "https://cloudflare-dns.com/dns-query##{daily_group}",
    "https://dns.google/dns-query##{daily_group}"
  ],
  "fallback" => []
}

# 7. Rule Providers (MetaCubeX .mrs)
cfg["rule-providers"] = {
  "private-domain" => {
    "type" => "http", "behavior" => "domain", "format" => "mrs",
    "path" => "./ruleset/metacubex-private-domain.mrs",
    "url" => "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/private.mrs",
    "proxy" => daily_group, "interval" => 86400
  },
  "private-ip" => {
    "type" => "http", "behavior" => "ipcidr", "format" => "mrs",
    "path" => "./ruleset/metacubex-private-ip.mrs",
    "url" => "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/private.mrs",
    "proxy" => daily_group, "interval" => 86400
  },
  "ai-domain" => {
    "type" => "http", "behavior" => "domain", "format" => "mrs",
    "path" => "./ruleset/metacubex-category-ai-!cn.mrs",
    "url" => "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/category-ai-!cn.mrs",
    "proxy" => ai_group, "interval" => 86400
  },
  "google-domain" => {
    "type" => "http", "behavior" => "domain", "format" => "mrs",
    "path" => "./ruleset/metacubex-google.mrs",
    "url" => "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/google.mrs",
    "proxy" => ai_group, "interval" => 86400
  },
  "foreign-domain" => {
    "type" => "http", "behavior" => "domain", "format" => "mrs",
    "path" => "./ruleset/metacubex-foreign-domain.mrs",
    "url" => "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/geolocation-!cn.mrs",
    "proxy" => daily_group, "interval" => 86400
  },
  "china-domain" => {
    "type" => "http", "behavior" => "domain", "format" => "mrs",
    "path" => "./ruleset/metacubex-china-domain.mrs",
    "url" => "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/cn.mrs",
    "proxy" => daily_group, "interval" => 86400
  },
  "china-ip" => {
    "type" => "http", "behavior" => "ipcidr", "format" => "mrs",
    "path" => "./ruleset/metacubex-china-ip.mrs",
    "url" => "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/cn.mrs",
    "proxy" => daily_group, "interval" => 86400
  }
}

# 8. Dual-Channel Rules (injected from Swift single source of truth)
rules = [
  "RULE-SET,private-domain,DIRECT",
  "RULE-SET,private-ip,DIRECT,no-resolve"
]
if block_doh
  rules << "DOMAIN,chrome.cloudflare-dns.com,REJECT"
  rules << "DOMAIN,mozilla.cloudflare-dns.com,REJECT"
  rules << "DOMAIN,dns.nextdns.io,REJECT"
  rules << "DOMAIN,doh.dns.apple.com,REJECT"
  rules << "DOMAIN,mask.icloud.com,REJECT"
  rules << "DOMAIN,mask-h2.icloud.com,REJECT"
  rules << "DOMAIN,dns.quad9.net,REJECT"
  rules << "DOMAIN,doh.opendns.com,REJECT"
  rules << "AND,((NETWORK,tcp),(DST-PORT,853)),REJECT"
  rules << "AND,((NETWORK,udp),(DST-PORT,853)),REJECT"
end
if block_quic
  rules << "AND,((NETWORK,udp),(DST-PORT,443),(NOT,((RULE-SET,china-domain)))),REJECT"
end
custom_rules.each { |r| rules << r unless r.to_s.strip.empty? }
ai_processes.each { |p| rules << "PROCESS-NAME,#{p},#{ai_group}" }
ai_domains.each { |d| rules << "DOMAIN-SUFFIX,#{d},#{ai_group}" }
rules << "RULE-SET,ai-domain,#{ai_group}"
rules << "RULE-SET,google-domain,#{ai_group}"
rules << "RULE-SET,foreign-domain,#{daily_group}"
rules << "RULE-SET,china-domain,DIRECT"
rules << "RULE-SET,china-ip,DIRECT,no-resolve"
rules << "MATCH,#{daily_group}"

cfg["rules"] = rules.uniq
puts YAML.dump(cfg)
"""#

        let result = try await ProcessRunner.run(
            executable: "/usr/bin/ruby",
            arguments: ["-e", rubyScript, sourcePath, socketPath, customRulesJSON, policyJSON, enableTunArg, aiProcessesJSON, aiDomainsJSON]
        )

        guard result.status == 0, !result.stdout.isEmpty else {
            let errText = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw NSError(domain: "Aether", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "生成双通道配置失败: \(errText.isEmpty ? "未知错误" : errText)"
            ])
        }
        return result.stdout
    }

    /// Counts how many inline proxies in a subscription disable TLS certificate verification (`skip-cert-verify: true`).
    static func countInsecureTLSNodes(at sourcePath: String) async -> Int {
        let rubyScript = #"""
require 'yaml'
require 'date'
require 'time'
raw = File.read(ARGV[0], encoding: 'UTF-8')
cfg = YAML.safe_load(raw, permitted_classes: [Symbol, Date, Time], aliases: true)
exit 0 unless cfg.is_a?(Hash)
proxies = cfg["proxies"].is_a?(Array) ? cfg["proxies"] : []
count = proxies.count { |p| p.is_a?(Hash) && p["skip-cert-verify"] == true }
puts count
"""#
        guard let res = try? await ProcessRunner.run(executable: "/usr/bin/ruby", arguments: ["-e", rubyScript, sourcePath]),
              res.status == 0,
              let count = Int(res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return 0
        }
        return count
    }

    /// Redacts passwords, UUIDs, secrets, private keys, and tokenized URLs before showing/exporting YAML.
    static func sanitizeYAMLForDisplay(_ yaml: String) -> String {
        let secretKeys = ["password", "uuid", "secret", "private-key", "public-key", "short-id", "token", "auth-str", "obfs-password"]
        return yaml
            .components(separatedBy: .newlines)
            .map { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                for key in secretKeys {
                    if let range = line.range(of: "\(key):", options: .caseInsensitive) {
                        let prefix = String(line[..<range.upperBound])
                        return "\(prefix) ••••••••"
                    }
                }
                if trimmed.hasPrefix("url:") && !trimmed.contains("raw.githubusercontent.com") && !trimmed.contains("gstatic.com") {
                    if let idx = line.range(of: "url:")?.upperBound {
                        return "\(line[..<idx]) [REDACTED_SUBSCRIPTION_URL]"
                    }
                }
                return line
            }
            .joined(separator: "\n")
    }
}
