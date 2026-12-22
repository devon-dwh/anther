import Foundation

/// Generates Aether's dual-channel zero-leak Mihomo configuration from a raw subscription YAML:
/// - Channel 1 (`反重力·AI`): Locked to US Residential / AI nodes for Antigravity + AI Web/CLI + Google OAuth
/// - Channel 2 (`日常海外`): Fast direct overseas nodes (default) or switchable to Residential for general browsing
/// - Domestic (`DIRECT`): China domains, China IPs (no-resolve), LAN & loopback
/// Works out-of-the-box for both XiaoYu dual-channel subscriptions and generic Clash/Mihomo subscriptions.
enum DualChannelConfigGenerator {
    static let aiChannelGroup = "反重力·AI"
    static let aiAutoGroup = "渠道1择优"
    static let dailyChannelGroup = "日常海外"
    static let dailyFastGroup = "高速直连"

    /// Generates a full validated YAML config string off the main thread using macOS built-in Ruby YAML/JSON parser
    /// via deadlock-free `ProcessRunner` (safe for arbitrarily large subscriptions > 64KB).
    static func generateConfigYAML(
        fromSourceProfilePath sourcePath: String,
        socketPath: String,
        customRules: [CustomRuleItem] = []
    ) async throws -> String {
        let customRuleLines = customRules.map(\.mihomoRuleString)
        let customRulesJSON = (try? String(data: JSONEncoder().encode(customRuleLines), encoding: .utf8)) ?? "[]"

        let rubyScript = #"""
require 'yaml'
require 'json'

src = ARGV[0]
sock = ARGV[1]
custom_rules = JSON.parse(ARGV[2] || "[]")
cfg = YAML.load_file(src) || {}

ai_group = "反重力·AI"
ai_auto = "渠道1择优"
daily_group = "日常海外"
daily_fast = "高速直连"

# 1. Clean hosts
if cfg["hosts"].is_a?(Hash)
  clean_hosts = {}
  cfg["hosts"].each do |k, v|
    ck = k.to_s.delete("\r").strip
    cv = v.is_a?(Array) ? v.map { |x| x.to_s.delete("\r").strip } : v.to_s.delete("\r").strip
    clean_hosts[ck] = cv
  end
  cfg["hosts"] = clean_hosts
end

# 2. Core global settings
cfg["mode"] = "rule"
cfg["mixed-port"] = 7890
cfg["allow-lan"] = false
cfg["log-level"] = "info"
cfg["ipv6"] = false
cfg["unified-delay"] = true
cfg["tcp-concurrent"] = true
cfg["find-process-mode"] = "strict"
cfg["external-controller"] = ""
cfg["external-controller-unix"] = sock
cfg["profile"] = { "store-selected" => true }

# 3. Root TUN lockdown (macOS)
cfg["tun"] = {
  "enable" => true,
  "stack" => "mixed",
  "auto-route" => true,
  "strict-route" => true,
  "auto-detect-interface" => true,
  "dns-hijack" => ["any:53", "tcp://any:53"],
  "mtu" => 1500
}

# 4. Sniffer
cfg["sniffer"] = {
  "enable" => true,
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
all_proxy_names = proxies.map { |p| p.is_a?(Hash) ? p["name"] : nil }.compact.uniq
providers = cfg["proxy-providers"].is_a?(Hash) ? cfg["proxy-providers"] : {}
has_vps11 = providers.key?("vps11")
provider_names = providers.keys

ch1_nodes = all_proxy_names.select { |n| n.include?("美国家宽【渠道1】") }
if ch1_nodes.empty?
  # Generic residential / US AI node heuristics
  ch1_nodes = all_proxy_names.select { |n| n =~ /家宽|住宅|ISP|Static|静态|美国|US|🇺🇸/i }
end
if ch1_nodes.empty? && !all_proxy_names.empty?
  ch1_nodes = all_proxy_names
end

direct_vps_nodes = all_proxy_names.select { |n| n.include?("美国VPS直连") }
if direct_vps_nodes.empty?
  non_ch1 = all_proxy_names - ch1_nodes
  direct_vps_nodes = non_ch1.empty? ? all_proxy_names : non_ch1
end

if has_vps11
  cfg["proxy-providers"] = { "vps11" => providers["vps11"] }
elsif !providers.empty?
  cfg["proxy-providers"] = providers
end

if all_proxy_names.empty? && provider_names.empty?
  STDERR.puts "订阅中未找到任何可用代理节点或 proxy-provider"
  exit 2
end

ai_auto_def = {
  "name" => ai_auto,
  "type" => "url-test",
  "url" => "https://www.gstatic.com/generate_204",
  "interval" => 120,
  "tolerance" => 50,
  "timeout" => 5000,
  "lazy" => false
}
ai_auto_def["proxies"] = ch1_nodes unless ch1_nodes.empty?
if has_vps11
  ai_auto_def["use"] = ["vps11"]
  ai_auto_def["filter"] = "家宽【渠道1】-HY2$"
elsif ch1_nodes.empty? && !provider_names.empty?
  ai_auto_def["use"] = provider_names
end

ai_select_members = [ai_auto] + ch1_nodes
ai_select_def = {
  "name" => ai_group,
  "type" => "select",
  "proxies" => ai_select_members.uniq
}
if has_vps11
  ai_select_def["use"] = ["vps11"]
  ai_select_def["filter"] = "家宽【渠道1】-HY2$"
elsif ch1_nodes.empty? && !provider_names.empty?
  ai_select_def["use"] = provider_names
end

daily_fast_proxies = direct_vps_nodes.empty? ? ch1_nodes : direct_vps_nodes
daily_fast_def = {
  "name" => daily_fast,
  "type" => "url-test",
  "url" => "https://www.gstatic.com/generate_204",
  "interval" => 120,
  "tolerance" => 50,
  "timeout" => 5000,
  "lazy" => false
}
daily_fast_def["proxies"] = daily_fast_proxies unless daily_fast_proxies.empty?
if has_vps11 && !direct_vps_nodes.empty?
  daily_fast_def["use"] = ["vps11"]
  daily_fast_def["filter"] = "美国直连-HY2$"
elsif daily_fast_proxies.empty? && !provider_names.empty?
  daily_fast_def["use"] = provider_names
end

daily_select_def = {
  "name" => daily_group,
  "type" => "select",
  "proxies" => ([daily_fast, ai_group] + direct_vps_nodes + ["DIRECT"]).uniq
}
if daily_fast_proxies.empty? && !provider_names.empty?
  daily_select_def["use"] = provider_names
end

cfg["proxy-groups"] = [
  ai_select_def,
  daily_select_def,
  ai_auto_def,
  daily_fast_def
]

# 6. Zero-leak Dual-Channel DNS
cfg["dns"] = {
  "enable" => true,
  "ipv6" => false,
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
    "+.stun.*.*", "+.stun.*.*.*"
  ],
  "default-nameserver" => ["223.5.5.5", "119.29.29.29"],
  "proxy-server-nameserver" => [
    "https://dns.alidns.com/dns-query",
    "https://doh.pub/dns-query"
  ],
  "direct-nameserver" => [
    "https://dns.alidns.com/dns-query",
    "https://doh.pub/dns-query"
  ],
  "direct-nameserver-follow-policy" => false,
  "nameserver-policy" => {
    "rule-set:private-domain,china-domain" => [
      "https://dns.alidns.com/dns-query",
      "https://doh.pub/dns-query"
    ],
    "rule-set:ai-domain,google-domain" => [
      "https://cloudflare-dns.com/dns-query##{ai_group}",
      "https://dns.google/dns-query##{ai_group}"
    ]
  },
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

# 8. Dual-Channel Rules:
# - User custom rules (highest priority after LAN/private)
# - Antigravity + AI Web/CLI + Google OAuth -> 反重力·AI
# - General Overseas -> 日常海外
# - China / LAN -> DIRECT
ai_processes = [
  "Antigravity", "Antigravity Helper", "language_server", "agy",
  "claude", "Claude",
  "codex", "Codex", "Codex (Aperitif)", "ChatGPT", "node_repl",
  "Cursor", "Cursor Helper", "Windsurf", "Warp",
  "Gemini", "opencode", "magpie", "magpie-bun"
]

ai_domains = [
  # Antigravity & Google AI / OAuth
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
  # Anthropic / Claude
  "anthropic.com", "claude.ai", "claude.com", "claudeusercontent.com",
  "statsigapi.net", "statsig.com", "featuregates.org",
  "intercom.io", "intercomcdn.com",
  # OpenAI / ChatGPT
  "openai.com", "chatgpt.com", "oaistatic.com", "oaiusercontent.com",
  "sora.com", "auth0.com", "arkoselabs.com", "funcaptcha.com", "livekit.cloud",
  # Payment & Risk Verification + Purity Self-Check (always verify AI channel IP)
  "stripe.com", "stripe.network", "hcaptcha.com", "challenges.cloudflare.com", "ippure.com",
  # Other AI IDEs & Platforms
  "cursor.sh", "cursor.com", "codeium.com", "windsurf.com",
  "githubcopilot.com", "grazie.ai", "jetbrains.ai",
  "x.ai", "grok.com", "perplexity.ai", "openrouter.ai", "huggingface.co", "hf.co"
]

rules = [
  "RULE-SET,private-domain,DIRECT",
  "RULE-SET,private-ip,DIRECT,no-resolve",
  "DOMAIN,chrome.cloudflare-dns.com,REJECT",
  "DOMAIN,dns.nextdns.io,REJECT",
  "AND,((NETWORK,udp),(DST-PORT,443),(NOT,((RULE-SET,china-domain)))),REJECT"
]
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
            arguments: ["-e", rubyScript, sourcePath, socketPath, customRulesJSON]
        )

        guard result.status == 0, !result.stdout.isEmpty else {
            let errText = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw NSError(domain: "Aether", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "生成双通道配置失败: \(errText.isEmpty ? "未知错误" : errText)"
            ])
        }
        return result.stdout
    }
}
