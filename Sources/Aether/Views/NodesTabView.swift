import SwiftUI

struct NodesTabView: View {
    @Environment(ProxyStore.self) private var store
    @State private var searchText = ""
    @State private var sortOrder: NodeSortOrder = .original
    @State private var hideUnavailable = false
    @Namespace private var modeNS

    private let columns = [
        GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 10)
    ]

    private let smartColumns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        VStack(spacing: 0) {
            topHeaderBar
                .padding(.horizontal, 24)
                .padding(.top, 30)
                .padding(.bottom, store.isSmartNodeMode ? 12 : 10)

            if store.isSmartNodeMode {
                smartCuratedContent
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
            } else {
                fullFilterBar
                    .padding(.horizontal, 22)
                    .padding(.bottom, 12)
                fullGroupsScrollView
                    .transition(.opacity)
            }
        }
        .animation(AetherTheme.springSnappy, value: store.isSmartNodeMode)
        .onAppear {
            if store.smartPickedNodes.isEmpty && !store.orderedGroups.isEmpty {
                store.syncSmartPickedNodesIfNeeded()
            }
        }
    }

    // MARK: - Top Header with Smart/All Switcher + One-Click Analyze & Select

    private var topHeaderBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Text("节点")
                    .font(.system(size: 20, weight: .bold, design: .rounded))

                AetherGlassContainer(spacing: 4) {
                    HStack(spacing: 3) {
                        viewModePill(title: "自动精选", icon: "sparkles", isSmart: true)
                        viewModePill(title: "全部节点", icon: "square.grid.2x2", isSmart: false)
                    }
                    .padding(3)
                    .aetherGlassControl(in: Capsule(), interactive: false)
                }
            }

            Spacer(minLength: 8)

            AetherGlassContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        Task { await store.runSmartAnalyzeAndSelect() }
                    } label: {
                        HStack(spacing: 6) {
                            if store.isAnalyzingNodes {
                                ProgressView()
                                    .controlSize(.mini)
                                    .scaleEffect(0.75)
                                    .tint(.white)
                            } else {
                                Image(systemName: "wand.and.stars")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            Text(store.isAnalyzingNodes ? "正在分析测速…" : "分析选择")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [AetherTheme.emerald, Color(red: 0.05, green: 0.64, blue: 0.56)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .shadow(color: AetherTheme.emerald.opacity(0.28), radius: 6, y: 2)
                        )
                    }
                    .buttonStyle(NodeCardPressStyle())
                    .disabled(store.isAnalyzingNodes || !store.isConnected)
                    .help("自动测速所有节点，分析线路质量并为您优选 4 个核心节点")

                    Button {
                        Task { await store.refreshCoreSnapshot() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                            .aetherGlassControl(in: Circle(), interactive: true)
                    }
                    .buttonStyle(NodeCardPressStyle())
                    .help("刷新节点列表")
                }
            }
        }
    }

    private func viewModePill(title: String, icon: String, isSmart: Bool) -> some View {
        let isSelected = (store.isSmartNodeMode == isSmart)
        return Button {
            withAnimation(AetherTheme.springSnappy) {
                store.isSmartNodeMode = isSmart
                if isSmart {
                    store.syncSmartPickedNodesIfNeeded()
                }
            }
        } label: {
            HStack(spacing: 4.5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
            }
            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            .padding(.horizontal, 10.5)
            .padding(.vertical, 5)
            .background {
                if isSelected {
                    Capsule()
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.95))
                        .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                        .overlay(Capsule().strokeBorder(AetherTheme.specularRim, lineWidth: 0.6))
                        .matchedGeometryEffect(id: "nodes_view_mode", in: modeNS)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Smart Curated 4-Card View (Beginner-Friendly & Clean)

    private var smartCuratedContent: some View {
        let picks = store.smartPickedNodes.isEmpty
            ? NodeRecommender.pickTopFour(groups: store.orderedGroups, allProxies: store.allProxies, useLatency: false)
            : store.smartPickedNodes

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 16) {
                // Minimalist status banner
                HStack(spacing: 10) {
                    BreathingOrb(
                        isActive: store.isConnected && !store.isAnalyzingNodes,
                        color: AetherTheme.emerald,
                        size: 6.5
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.isAnalyzingNodes
                             ? "正在测速并评估各节点稳定性与速度…"
                             : "系统已为您精选 \(picks.count) 个核心节点")
                            .font(.system(size: 13, weight: .semibold))
                        if let analyzedAt = store.lastSmartAnalysisAt {
                            Text("最近智能分析：\(analyzedAt.formatted(date: .omitted, time: .shortened)) · 已自动应用最优主线路")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        } else {
                            Text("点击右上角「分析选择」即可自动测速并锁定当前最快最优线路")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()

                    if !store.isAnalyzingNodes {
                        Button {
                            withAnimation(AetherTheme.springSnappy) {
                                store.isSmartNodeMode = false
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("查看全部")
                                    .font(.system(size: 11, weight: .medium))
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                            }
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(AetherTheme.cardFill))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(AetherTheme.specularRim, lineWidth: 0.75)
                        )
                )

                if picks.isEmpty {
                    AetherCard(padding: 28, cornerRadius: 18) {
                        VStack(spacing: 10) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 26))
                                .foregroundStyle(AetherTheme.emerald.opacity(0.75))
                            Text("暂无可用节点")
                                .font(.system(size: 14, weight: .semibold))
                            Text("请先在「内核与订阅」页连接内核并加载订阅")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    LazyVGrid(columns: smartColumns, spacing: 14) {
                        ForEach(picks) { pick in
                            let activeLeaf = store.resolveLeafNode(from: pick.targetGroupName)
                            let isActive = (activeLeaf == pick.nodeName)
                            SmartCuratedNodeCard(
                                pick: pick,
                                nodeInfo: store.allProxies[pick.nodeName],
                                unlockReport: store.nodeUnlockReports[pick.nodeName],
                                isSelected: isActive,
                                isTesting: store.testingNodes.contains(pick.nodeName),
                                isProbingUnlock: store.probingUnlockNodes.contains(pick.nodeName),
                                onSelect: {
                                    Task {
                                        if let targetGroup = store.orderedGroups.first(where: { $0.name == pick.targetGroupName }) {
                                            await store.selectNode(in: targetGroup, node: pick.nodeName)
                                        } else {
                                            await store.selectNode(group: pick.targetGroupName, node: pick.nodeName)
                                        }
                                    }
                                },
                                onTest: {
                                    Task { await store.testDelay(for: pick.nodeName) }
                                },
                                onProbeUnlock: {
                                    Task { await store.probeAIUnlock(forNode: pick.nodeName) }
                                }
                            )
                        }
                    }
                }

                // Subtle explanatory footer for beginners
                HStack(spacing: 18) {
                    legendItem(color: AetherTheme.emerald, text: "AI 通道：专供 Claude / OpenAI / Gemini / Antigravity，防跳 IP")
                    legendItem(color: AetherTheme.sky, text: "日常海外：高速直连日常网页与下载，不消耗家宽")
                }
                .padding(.top, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 92)
        }
    }

    private func legendItem(color: Color, text: String) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Full Groups Filter Bar & Scroll View

    private var fullFilterBar: some View {
        AetherGlassContainer(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField("搜索节点或分组…", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    Capsule()
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
                        .overlay(Capsule().strokeBorder(AetherTheme.specularRim, lineWidth: 0.7))
                )

                Button {
                    withAnimation(AetherTheme.springSnappy) {
                        sortOrder = (sortOrder == .original) ? .latencyAsc : .original
                    }
                } label: {
                    Label(sortOrder.rawValue, systemImage: "arrow.up.arrow.down")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(sortOrder == .latencyAsc ? AetherTheme.emerald : .secondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .aetherGlassControl(in: Capsule(), tint: sortOrder == .latencyAsc ? AetherTheme.emerald : nil, interactive: true)
                }
                .buttonStyle(.plain)
                .help("切换默认排序 / 延迟升序")

                Button {
                    withAnimation(AetherTheme.springSnappy) {
                        hideUnavailable.toggle()
                    }
                } label: {
                    Label("仅可用", systemImage: hideUnavailable ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(hideUnavailable ? AetherTheme.emerald : .secondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .aetherGlassControl(in: Capsule(), tint: hideUnavailable ? AetherTheme.emerald : nil, interactive: true)
                }
                .buttonStyle(.plain)
                .help("隐藏无延迟记录或超时节点")
            }
        }
    }

    private var fullGroupsScrollView: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 16) {
                ForEach(store.orderedGroups) { group in
                    let members = filteredMembers(for: group)
                    let recommendation = NodeRecommender.recommend(
                        for: group,
                        allProxies: store.allProxies,
                        aiStrategy: store.rulePolicy.aiStrategy
                    )
                    let isSelectorGroup = group.type.lowercased() == "selector"
                    let owningParent = store.owningSelectorGroup(for: group)
                    let isParentUsingThisAutoGroup = isSelectorGroup || owningParent == nil || owningParent?.now == group.name
                    let parentManualNode: String? = {
                        guard !isSelectorGroup, let pNow = owningParent?.now, pNow != group.name else { return nil }
                        return pNow
                    }()
                    let effectiveSelectedMember: String? = {
                        if isSelectorGroup { return group.now }
                        if let manual = parentManualNode {
                            return members.contains(manual) ? manual : nil
                        }
                        return group.now
                    }()

                    if !members.isEmpty || (searchText.isEmpty && !hideUnavailable) {
                        AetherCard(padding: 16, cornerRadius: 16) {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(spacing: 8) {
                                    Text(group.name)
                                        .font(.system(size: 14, weight: .semibold))
                                    Text(localizedGroupType(group.type))
                                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(AetherTheme.cardFill))
                                    if let manual = parentManualNode, let parent = owningParent {
                                        Text(members.contains(manual)
                                             ? "已手动锁定：\(manual)"
                                             : "未生效（\(parent.name) 当前：\(manual)）")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(members.contains(manual) ? AetherTheme.emerald : .secondary)
                                            .lineLimit(1)
                                    } else if let now = group.now {
                                        let isFallbackDegraded = group.type.lowercased() == "fallback"
                                            && (group.all?.first != nil)
                                            && (group.all?.first != now)
                                        Text("当前：\(now)")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(isFallbackDegraded ? AetherTheme.amber : AetherTheme.emerald)
                                            .lineLimit(1)
                                        if isFallbackDegraded {
                                            Text("主线降级 · 备线接管")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(AetherTheme.amber)
                                                .padding(.horizontal, 6.5)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(AetherTheme.amber.opacity(0.14)))
                                                .help("首选主线「\(group.all?.first ?? "")」暂不可达，已自动故障转移至「\(now)」")
                                        }
                                    }
                                    Spacer()
                                    if !isParentUsingThisAutoGroup, let parent = owningParent {
                                        Button {
                                            Task { await store.selectNode(group: parent.name, node: group.name) }
                                        } label: {
                                            Text("恢复自动")
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(AetherTheme.sky)
                                                .padding(.horizontal, 8.5)
                                                .padding(.vertical, 4)
                                                .background(Capsule().fill(AetherTheme.skySoft))
                                        }
                                        .buttonStyle(.plain)
                                        .help("将「\(parent.name)」切回「\(group.name)」自动调度")
                                    }
                                    Button {
                                        Task { await store.testAllDelays(in: group) }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "gauge.with.dots.needle.67percent")
                                                .font(.system(size: 10.5))
                                            Text("测速")
                                                .font(.system(size: 11.5, weight: .medium))
                                        }
                                        .foregroundStyle(AetherTheme.emerald)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Capsule().fill(AetherTheme.emeraldSoft))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(store.isTestingGroup)
                                }

                                LazyVGrid(columns: columns, spacing: 10) {
                                    ForEach(members, id: \.self) { member in
                                        let parentSelector = store.parentSelectorGroup(for: group, containing: member)
                                        NodeGridCard(
                                            groupName: group.name,
                                            nodeName: member,
                                            nodeInfo: store.allProxies[member],
                                            unlockReport: store.nodeUnlockReports[member],
                                            recommendedReason: recommendation?.nodeName == member ? recommendation?.reason : nil,
                                            isSelected: effectiveSelectedMember == member,
                                            selectionHint: isSelectorGroup
                                                ? "单击切换「\(group.name)」为此节点"
                                                : (parentSelector.map { "单击将「\($0.name)」切换为此节点" } ?? "自动策略组成员"),
                                            isTesting: store.testingNodes.contains(member),
                                            isProbingUnlock: store.probingUnlockNodes.contains(member),
                                            onSelect: {
                                                Task { await store.selectNode(in: group, node: member) }
                                            },
                                            onTest: {
                                                Task { await store.testDelay(for: member) }
                                            },
                                            onProbeUnlock: {
                                                Task { await store.probeAIUnlock(forNode: member) }
                                            }
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 92)
        }
    }

    private func filteredMembers(for group: MihomoProxyNode) -> [String] {
        var list = group.all ?? []
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty && !group.name.lowercased().contains(q) {
            list = list.filter { $0.lowercased().contains(q) }
        }
        if hideUnavailable {
            list = list.filter { name in
                if group.now == name || name == "DIRECT" || name == "REJECT" { return true }
                let info = store.allProxies[name]
                if info?.isGroup == true { return true }
                return (info?.latestDelay ?? 0) > 0
            }
        }
        if sortOrder == .latencyAsc {
            list.sort { a, b in
                let da = store.allProxies[a]?.latestDelay ?? Int.max
                let db = store.allProxies[b]?.latestDelay ?? Int.max
                if da != db { return da < db }
                return a.localizedStandardCompare(b) == .orderedAscending
            }
        }
        return list
    }

    private func localizedGroupType(_ type: String) -> String {
        switch type.lowercased() {
        case "selector": return "手动选择"
        case "fallback": return "自动 · 故障转移"
        case "urltest": return "自动 · 测速择优"
        case "smart": return "智能 · Smart"
        case "loadbalance": return "负载均衡"
        default: return type
        }
    }
}

// MARK: - Compact Per-Node AI Unlock Indicator Strip

private struct NodeUnlockMiniStrip: View {
    let report: NodeUnlockReport

    var body: some View {
        HStack(spacing: 6) {
            ForEach(report.results) { item in
                HStack(spacing: 3) {
                    Circle()
                        .fill(item.reachable ? AetherTheme.emerald : AetherTheme.coral)
                        .frame(width: 4.5, height: 4.5)
                    Text(item.id == "antigravity" ? "AGY" : item.name)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(item.reachable ? .secondary : AetherTheme.coral.opacity(0.85))
                }
            }
        }
    }
}

// MARK: - Premium Curated 2×2 Smart Node Card

private struct SmartCuratedNodeCard: View {
    let pick: NodeRecommender.CuratedNodePick
    let nodeInfo: MihomoProxyNode?
    let unlockReport: NodeUnlockReport?
    let isSelected: Bool
    let isTesting: Bool
    let isProbingUnlock: Bool
    let onSelect: () -> Void
    let onTest: () -> Void
    let onProbeUnlock: () -> Void

    @State private var hovering = false

    private var accent: Color {
        pick.role.isAIChannel ? AetherTheme.emerald : AetherTheme.sky
    }

    private var roleIcon: String {
        switch pick.role {
        case .aiPrimary: return "shield.lefthalf.filled.badge.checkmark"
        case .aiBackup: return "arrow.triangle.branch"
        case .dailyPrimary: return "bolt.fill"
        case .dailyBackup: return "globe.americas.fill"
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        ZStack(alignment: .topTrailing) {
            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 12) {
                    // Row 1: Role + Active / Optimal Pill
                    HStack(spacing: 6) {
                        HStack(spacing: 4.5) {
                            Image(systemName: roleIcon)
                                .font(.system(size: 10, weight: .semibold))
                            Text(pick.role.shortBadge)
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(accent.opacity(0.14)))

                        if isSelected {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(accent)
                                    .frame(width: 5.5, height: 5.5)
                                Text("当前使用")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(accent)
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 3.5)
                            .background(
                                Capsule()
                                    .fill(accent.opacity(0.10))
                                    .overlay(Capsule().strokeBorder(accent.opacity(0.30), lineWidth: 0.6))
                            )
                        } else if pick.role.isPrimary {
                            HStack(spacing: 2.5) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 8.5, weight: .bold))
                                Text("最优推荐")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(AetherTheme.amber)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(AetherTheme.amber.opacity(0.14)))
                        }

                        Spacer(minLength: 60)
                    }

                    // Row 2: Crisp Node Name + Human-Readable Reason
                    VStack(alignment: .leading, spacing: 5) {
                        Text(pick.nodeName)
                            .font(.system(size: 15.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text(pick.reason)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)

                        if let unlockReport {
                            NodeUnlockMiniStrip(report: unlockReport)
                                .padding(.top, 2)
                        }
                    }

                    Spacer(minLength: 2)

                    // Row 3: Protocol metadata + Switch hint
                    HStack(spacing: 6) {
                        if let t = nodeInfo?.type {
                            Text(t)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(RoundedRectangle(cornerRadius: 5).fill(AetherTheme.cardFill))
                        }
                        if nodeInfo?.udp == true {
                            Text("UDP")
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(RoundedRectangle(cornerRadius: 5).fill(AetherTheme.cardFill))
                        }

                        Button(action: onProbeUnlock) {
                            HStack(spacing: 3) {
                                if isProbingUnlock {
                                    ProgressView().controlSize(.mini).scaleEffect(0.6)
                                } else {
                                    Image(systemName: "checkmark.shield")
                                        .font(.system(size: 9.5, weight: .semibold))
                                }
                                Text(isProbingUnlock ? "检测中" : "测解锁")
                                    .font(.system(size: 9.5, weight: .medium))
                            }
                            .foregroundStyle(AetherTheme.emerald)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(AetherTheme.emeraldSoft))
                        }
                        .buttonStyle(.plain)
                        .disabled(isProbingUnlock)
                        .help("单独检测此节点的 Claude / OpenAI / Gemini / Antigravity 解锁（不切换当前线路）")

                        Spacer()

                        Text(isSelected ? "已启用" : (hovering ? "点击切换 →" : "点击启用"))
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? accent : (hovering ? Color.primary : Color.secondary.opacity(0.7)))
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, minHeight: 146, alignment: .topLeading)
                .background(
                    ZStack {
                        shape.fill(Color(nsColor: .controlBackgroundColor).opacity(isSelected ? 0.85 : (hovering ? 0.78 : 0.65)))
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    accent.opacity(isSelected ? 0.14 : (hovering ? 0.08 : 0.045)),
                                    accent.opacity(0.01)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        shape.strokeBorder(
                            isSelected
                                ? LinearGradient(colors: [accent.opacity(0.65), accent.opacity(0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                                : AetherTheme.specularRim,
                            lineWidth: isSelected ? 1.25 : 0.85
                        )
                    }
                )
                .shadow(
                    color: isSelected ? accent.opacity(0.14) : Color.black.opacity(hovering ? 0.06 : 0.025),
                    radius: isSelected ? 10 : 6,
                    y: isSelected ? 4 : 2
                )
                .contentShape(shape)
            }
            .buttonStyle(NodeCardPressStyle())
            .help("单击将「\(pick.targetGroupName)」切换为 \(pick.nodeName)")

            // Independent DelayBadge top-right (clicking tests latency without triggering selection)
            Button(action: onTest) {
                DelayBadge(delay: nodeInfo?.latestDelay, isTesting: isTesting)
                    .padding(.horizontal, 2)
                    .padding(.vertical, 2)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 16)
            .padding(.trailing, 16)
            .help("单击重新测速")
        }
        .scaleEffect(hovering ? 1.012 : 1.0)
        .animation(AetherTheme.springSnappy, value: hovering)
        .animation(AetherTheme.springSnappy, value: isSelected)
        .onHover { hovering = $0 }
    }
}

// MARK: - Compact Grid Card (All Nodes View)

private struct NodeGridCard: View {
    let groupName: String
    let nodeName: String
    let nodeInfo: MihomoProxyNode?
    let unlockReport: NodeUnlockReport?
    let recommendedReason: String?
    let isSelected: Bool
    let selectionHint: String
    let isTesting: Bool
    let isProbingUnlock: Bool
    let onSelect: () -> Void
    let onTest: () -> Void
    let onProbeUnlock: () -> Void

    @State private var hovering = false

    private var isLeafProxy: Bool {
        nodeInfo?.isGroup != true && !["DIRECT", "REJECT", "REJECT-DROP"].contains(nodeName.uppercased())
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(isSelected ? AetherTheme.emerald : Color.secondary.opacity(0.25))
                            .frame(width: 7, height: 7)
                        Text(nodeName)
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if let reason = recommendedReason {
                            HStack(spacing: 2.5) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 8.5, weight: .bold))
                                Text("系统推荐")
                                    .font(.system(size: 9.5, weight: .semibold))
                            }
                            .foregroundStyle(AetherTheme.amber)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(AetherTheme.amber.opacity(0.14)))
                            .fixedSize()
                            .help("系统推荐：\(reason)")
                        }
                        Spacer(minLength: 0)
                    }

                    if let unlockReport {
                        NodeUnlockMiniStrip(report: unlockReport)
                    }

                    HStack(spacing: 6) {
                        if let t = nodeInfo?.type {
                            Text(t)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(RoundedRectangle(cornerRadius: 4).fill(AetherTheme.cardFill))
                        }
                        if nodeInfo?.udp == true {
                            Text("UDP")
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(RoundedRectangle(cornerRadius: 4).fill(AetherTheme.cardFill))
                        }
                        if isProbingUnlock {
                            ProgressView().controlSize(.mini).scaleEffect(0.55)
                        }
                        Spacer(minLength: 48)
                    }
                    .frame(minHeight: 18)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(isSelected ? AetherTheme.emeraldSoft : (hovering ? AetherTheme.cardHoverFill : AetherTheme.cardFill))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(
                                    isSelected ? AetherTheme.emerald.opacity(0.45) : Color.clear,
                                    lineWidth: isSelected ? 1.0 : 0
                                )
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(NodeCardPressStyle())
            .help(selectionHint)
            .contextMenu {
                Button { onSelect() } label: { Label("切换到此节点", systemImage: "checkmark.circle") }
                Button { onTest() } label: { Label("测试延迟", systemImage: "gauge.with.dots.needle.67percent") }
                if isLeafProxy {
                    Button { onProbeUnlock() } label: { Label("检测 AI 解锁（不切线路）", systemImage: "checkmark.shield") }
                }
            }

            Button(action: onTest) {
                DelayBadge(delay: nodeInfo?.latestDelay, isTesting: isTesting)
                    .padding(.horizontal, 2)
                    .padding(.vertical, 2)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 10)
            .padding(.bottom, 9)
            .help("单击单独测速")
        }
        .scaleEffect(hovering ? 1.012 : 1.0)
        .animation(AetherTheme.springSnappy, value: hovering)
        .animation(AetherTheme.springSnappy, value: isSelected)
        .onHover { hovering = $0 }
    }
}

private struct NodeCardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1.0)
            .opacity(configuration.isPressed ? 0.86 : 1.0)
            .animation(.spring(response: 0.20, dampingFraction: 0.70), value: configuration.isPressed)
    }
}
