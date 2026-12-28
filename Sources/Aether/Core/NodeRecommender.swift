import Foundation

/// Deterministic, latency-independent system node recommender.
/// Evaluates nodes purely by channel intent (AI vs Daily Overseas), route/residential affinity,
/// transport protocol quality, and subscription priority — never by fluctuating ping/delay.
enum NodeRecommender {
    struct Recommendation: Equatable, Sendable {
        let nodeName: String
        let reason: String
    }

    enum CuratedSlotRole: String, Codable, Sendable {
        case aiPrimary = "AI 主力出口"
        case aiBackup = "AI 备用接管"
        case dailyPrimary = "日常海外主力"
        case dailyBackup = "日常海外备选"

        var isAIChannel: Bool {
            self == .aiPrimary || self == .aiBackup
        }

        var isPrimary: Bool {
            self == .aiPrimary || self == .dailyPrimary
        }

        var shortBadge: String {
            switch self {
            case .aiPrimary: return "AI 主力"
            case .aiBackup: return "AI 备线"
            case .dailyPrimary: return "日常主力"
            case .dailyBackup: return "日常备线"
            }
        }
    }

    struct CuratedNodePick: Identifiable, Equatable, Sendable {
        var id: String { "\(role.rawValue)|\(nodeName)" }
        let role: CuratedSlotRole
        let targetGroupName: String
        let nodeName: String
        let reason: String
    }

    private static let builtInSpecials: Set<String> = [
        "DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE"
    ]

    private static let infoNoiseKeywords: [String] = [
        "剩余流量", "套餐到期", "到期", "过期", "官网", "网址", "群组", "频道",
        "失联", "公告", "通知", "重置", "续费", "更新订阅", "traffic", "expire", "reset"
    ]

    private static let residentialKeywords: [String] = [
        "美国家宽【渠道1】", "家宽", "住宅", "双isp", "isp", "residential", "static", "静态", "原生"
    ]

    private static let usKeywords: [String] = [
        "美国", "🇺🇸", "america", "united states", "washington", "los angeles", "san jose",
        "seattle", "new york", "ashburn", "virginia", "california", "dallas", "chicago",
        "silicon", "la-", "-la", "lax", "sjc", "us-", "-us", " us ", "(us)", "[us]"
    ]

    private static let primaryKeywords: [String] = [
        "主线", "主力", "首选", "渠道1", "primary", "main"
    ]

    private static let backupKeywords: [String] = [
        "备线", "备用", "备选", "backup", "standby", "测试", "实验", "beta"
    ]

    private static let dailyRouteKeywords: [String] = [
        "专线", "iepl", "iplc", "cn2", "gia", "bgp", "直连", "高速", "premium", "pro", "主线"
    ]

    private static let dailyRegionKeywords: [String] = [
        "新加坡", "🇸🇬", "日本", "🇯🇵", "香港", "🇭🇰", "台湾", "🇹🇼", "美国", "🇺🇸", "韩国", "🇰🇷",
        "sg", "jp", "hk", "tw", "us", "kr", "tokyo", "osaka", "singapore"
    ]

    private static let aiAvoidRegionKeywords: [String] = [
        "香港", "🇭🇰", "澳门", "🇲🇴", "回国", "公益", "免费", "下载", "bt", "俄", "🇷🇺", "cn"
    ]

    private static let modernProtocols: Set<String> = [
        "hysteria2", "hysteria", "vless", "trojan", "tuic", "anytls", "wireguard", "ss", "shadowsocks"
    ]

    static func recommend(
        for group: MihomoProxyNode,
        allProxies: [String: MihomoProxyNode],
        aiStrategy: AIChannelStrategy = .fallback
    ) -> Recommendation? {
        guard let members = group.all, !members.isEmpty else { return nil }
        let groupName = group.name
        let isAIGroup = isAIChannelGroup(groupName)
        let isDailyGroup = isDailyChannelGroup(groupName)

        // 1. High-level selector groups: recommend the intended strategy group first (ignoring latency)
        if isAIGroup, group.type.lowercased() == "selector" {
            if aiStrategy == .fallback, members.contains(DualChannelConfigGenerator.aiAutoGroup) {
                return Recommendation(
                    nodeName: DualChannelConfigGenerator.aiAutoGroup,
                    reason: "故障转移策略组，固定主线防跳 IP 且断线自动切换"
                )
            }
        }

        if isDailyGroup, group.type.lowercased() == "selector" {
            if members.contains(DualChannelConfigGenerator.dailyFastGroup) {
                return Recommendation(
                    nodeName: DualChannelConfigGenerator.dailyFastGroup,
                    reason: "日常高速通道，与 AI 家宽通道隔离不互抢流量"
                )
            }
        }

        // 2. Score concrete candidates without ever inspecting latency/delay
        let candidates = members.enumerated().filter { _, name in
            guard !builtInSpecials.contains(name.uppercased()) else { return false }
            guard !isInfoNoiseNode(name) else { return false }
            if isDailyGroup && (name == DualChannelConfigGenerator.aiChannelGroup || name == DualChannelConfigGenerator.aiAutoGroup) {
                return false
            }
            if isAIGroup && name == DualChannelConfigGenerator.aiAutoGroup && aiStrategy == .manual {
                return false
            }
            return true
        }

        guard !candidates.isEmpty else { return nil }

        var bestName: String?
        var bestScore = Int.min
        var bestIndex = Int.max
        var bestReason = "综合线路属性与协议稳定性优先推荐"

        for (idx, name) in candidates {
            let info = allProxies[name]
            let (score, reason) = isAIGroup
                ? scoreForAI(name: name, info: info)
                : scoreForDaily(name: name, info: info)

            if score > bestScore || (score == bestScore && idx < bestIndex) {
                bestScore = score
                bestIndex = idx
                bestName = name
                bestReason = reason
            }
        }

        guard let winner = bestName else { return nil }
        return Recommendation(nodeName: winner, reason: bestReason)
    }

    private static func isAIChannelGroup(_ name: String) -> Bool {
        if name == DualChannelConfigGenerator.aiChannelGroup || name == DualChannelConfigGenerator.aiAutoGroup {
            return true
        }
        let lower = name.lowercased()
        return lower.contains("ai") || lower.contains("反重力") || lower.contains("渠道1")
            || lower.contains("家宽") || lower.contains("住宅") || lower.contains("claude")
            || lower.contains("openai") || lower.contains("chatgpt")
    }

    private static func isDailyChannelGroup(_ name: String) -> Bool {
        if name == DualChannelConfigGenerator.dailyChannelGroup || name == DualChannelConfigGenerator.dailyFastGroup {
            return true
        }
        let lower = name.lowercased()
        return lower.contains("日常") || lower.contains("海外") || lower.contains("高速") || lower.contains("直连")
    }

    private static func isInfoNoiseNode(_ name: String) -> Bool {
        let lower = name.lowercased()
        return infoNoiseKeywords.contains { lower.contains($0) }
    }

    private static func matchesUS(_ lower: String) -> Bool {
        if usKeywords.contains(where: { lower.contains($0) }) { return true }
        let tokens = lower.components(separatedBy: CharacterSet.alphanumerics.inverted)
        return tokens.contains("us") || tokens.contains("usa")
    }

    private static func scoreForAI(name: String, info: MihomoProxyNode?) -> (Int, String) {
        let lower = name.lowercased()
        var score = 0
        let hasResidential = residentialKeywords.contains { lower.contains($0) }
        let hasUS = matchesUS(lower)
        let isPrimary = primaryKeywords.contains { lower.contains($0) }
        let isBackup = backupKeywords.contains { lower.contains($0) }
        let hasAvoid = aiAvoidRegionKeywords.contains { lower.contains($0) }

        if hasResidential { score += 100 }
        if hasUS { score += 60 }
        if isPrimary { score += 25 }
        if isBackup { score -= 18 }
        if hasAvoid { score -= 60 }

        if let proto = info?.type.lowercased(), modernProtocols.contains(proto) {
            score += 14
        }
        if info?.udp == true {
            score += 6
        }

        let reason: String
        if hasResidential && hasUS && isPrimary {
            reason = "美区住宅/家宽主线，最适合 AI 防风控与固定出口"
        } else if hasResidential && hasUS {
            reason = "美区住宅/家宽线路，适合 Claude / OpenAI / Gemini 稳定使用"
        } else if hasResidential {
            reason = "住宅/家宽属性节点，出口纯净度更高"
        } else if hasUS {
            reason = "美区节点，符合主流 AI 服务地区支持范围"
        } else {
            reason = "综合协议与顺序优先推荐作为 AI 主出口"
        }
        return (score, reason)
    }

    private static func scoreForDaily(name: String, info: MihomoProxyNode?) -> (Int, String) {
        let lower = name.lowercased()
        var score = 0
        let hasDailyRoute = dailyRouteKeywords.contains { lower.contains($0) }
        let hasGoodRegion = dailyRegionKeywords.contains { lower.contains($0) }
        let isResidential = residentialKeywords.contains { lower.contains($0) }
        let isPrimary = primaryKeywords.contains { lower.contains($0) }
        let isBackup = backupKeywords.contains { lower.contains($0) }

        if hasDailyRoute { score += 50 }
        if hasGoodRegion { score += 30 }
        if isPrimary { score += 20 }
        if isBackup { score -= 15 }
        if isResidential { score -= 20 }

        if let proto = info?.type.lowercased(), modernProtocols.contains(proto) {
            score += 14
        }
        if info?.udp == true {
            score += 6
        }

        let reason: String
        if hasDailyRoute && isPrimary {
            reason = "日常直连/专线主线，稳定流畅且不占用 AI 家宽"
        } else if hasDailyRoute {
            reason = "高速直连/专线节点，适合日常海外访问"
        } else if hasGoodRegion {
            reason = "常用海外区域节点，适合日常浏览"
        } else {
            reason = "综合协议与路由顺序推荐"
        }
        return (score, reason)
    }

    /// Picks up to 4 curated concrete leaf nodes (2 AI + 2 Daily Overseas, or top 4 on single-channel subscriptions).
    /// When `useLatency` is `true` (after running live speed analysis), prioritizes reachable nodes with lower delay
    /// while still respecting channel role (e.g., US residential for AI, fast direct for Daily).
    static func pickTopFour(
        groups: [MihomoProxyNode],
        allProxies: [String: MihomoProxyNode],
        useLatency: Bool
    ) -> [CuratedNodePick] {
        let aiGroup = groups.first { isAIChannelGroup($0.name) && $0.type.lowercased() == "selector" }
            ?? groups.first { isAIChannelGroup($0.name) }
        let dailyGroup = groups.first { isDailyChannelGroup($0.name) && $0.type.lowercased() == "selector" }
            ?? groups.first { isDailyChannelGroup($0.name) }
        let fallbackGroup = groups.first { $0.type.lowercased() == "selector" } ?? groups.first

        func collectLeafMembers(from group: MihomoProxyNode?, includeAutoChild: Bool) -> [String] {
            guard let group, let members = group.all else { return [] }
            var result: [String] = []
            var seen: Set<String> = []
            for m in members {
                if builtInSpecials.contains(m.uppercased()) || isInfoNoiseNode(m) { continue }
                if let info = allProxies[m], info.isGroup {
                    if includeAutoChild && (m == DualChannelConfigGenerator.aiAutoGroup || m == DualChannelConfigGenerator.dailyFastGroup) {
                        for sub in info.all ?? [] {
                            if builtInSpecials.contains(sub.uppercased()) || isInfoNoiseNode(sub) { continue }
                            if allProxies[sub]?.isGroup == true { continue }
                            if seen.insert(sub).inserted { result.append(sub) }
                        }
                    }
                    continue
                }
                if seen.insert(m).inserted { result.append(m) }
            }
            return result
        }

        func rankCandidates(_ names: [String], isAI: Bool) -> [(name: String, score: Int, reason: String)] {
            let hasAnyReachable = useLatency && names.contains { (allProxies[$0]?.latestDelay ?? 0) > 0 }
            return names.enumerated().map { idx, name in
                let info = allProxies[name]
                let base = isAI ? scoreForAI(name: name, info: info) : scoreForDaily(name: name, info: info)
                var total = base.0
                var reason = base.1

                if useLatency {
                    if let ms = info?.latestDelay, ms > 0 {
                        // Reward reachable & fast nodes strongly without letting non-AI nodes beat US residential for AI
                        let speedBonus = max(0, 120 - (ms / 4))
                        total += (isAI ? (speedBonus / 2) : speedBonus) + 80
                        if !isAI && ms <= 220 {
                            reason = "测速表现优异（\(ms) ms），日常访问最流畅"
                        } else if isAI && ms <= 280 {
                            reason = "\(base.1) · 实测连通良好"
                        }
                    } else if hasAnyReachable {
                        total -= 300
                    }
                }
                return (name: name, score: total, idx: idx, reason: reason)
            }
            .sorted { a, b in
                if a.score != b.score { return a.score > b.score }
                return a.idx < b.idx
            }
            .map { ($0.name, $0.score, $0.reason) }
        }

        var picks: [CuratedNodePick] = []
        var usedNames: Set<String> = []

        // 1. AI Channel top 2 (Primary + Backup)
        let aiTargetName = aiGroup?.name ?? fallbackGroup?.name ?? DualChannelConfigGenerator.aiChannelGroup
        let aiLeaves = collectLeafMembers(from: aiGroup, includeAutoChild: true)
        let rankedAI = rankCandidates(aiLeaves, isAI: true)
        if let first = rankedAI.first {
            usedNames.insert(first.name)
            picks.append(CuratedNodePick(
                role: .aiPrimary,
                targetGroupName: aiTargetName,
                nodeName: first.name,
                reason: first.reason
            ))
        }
        if let second = rankedAI.dropFirst().first(where: { !usedNames.contains($0.name) }) {
            usedNames.insert(second.name)
            picks.append(CuratedNodePick(
                role: .aiBackup,
                targetGroupName: aiTargetName,
                nodeName: second.name,
                reason: "AI 通道顺位备线，主线波动时一键接管"
            ))
        }

        // 2. Daily Overseas top 2 (Primary + Backup)
        let dailyTargetName = dailyGroup?.name ?? fallbackGroup?.name ?? DualChannelConfigGenerator.dailyChannelGroup
        let dailyLeaves = collectLeafMembers(from: dailyGroup, includeAutoChild: true)
            .filter { !usedNames.contains($0) }
        let rankedDaily = rankCandidates(dailyLeaves, isAI: false)
        if let first = rankedDaily.first {
            usedNames.insert(first.name)
            picks.append(CuratedNodePick(
                role: .dailyPrimary,
                targetGroupName: dailyTargetName,
                nodeName: first.name,
                reason: first.reason
            ))
        }
        if let second = rankedDaily.dropFirst().first(where: { !usedNames.contains($0.name) }) {
            usedNames.insert(second.name)
            picks.append(CuratedNodePick(
                role: .dailyBackup,
                targetGroupName: dailyTargetName,
                nodeName: second.name,
                reason: "日常高速备选，稳定分流不占用 AI 家宽"
            ))
        }

        // 3. Fallback for single-channel generic subscriptions: fill up to 4 cards cleanly
        if picks.count < 4, let fb = fallbackGroup {
            let extraLeaves = collectLeafMembers(from: fb, includeAutoChild: true).filter { !usedNames.contains($0) }
            let rankedExtra = rankCandidates(extraLeaves, isAI: false)
            let remainingRoles: [CuratedSlotRole] = [.aiPrimary, .aiBackup, .dailyPrimary, .dailyBackup]
                .filter { role in !picks.contains(where: { $0.role == role }) }
            for (role, item) in zip(remainingRoles, rankedExtra) {
                usedNames.insert(item.name)
                picks.append(CuratedNodePick(
                    role: role,
                    targetGroupName: fb.name,
                    nodeName: item.name,
                    reason: item.reason
                ))
            }
        }

        return Array(picks.prefix(4))
    }
}
