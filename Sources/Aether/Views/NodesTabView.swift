import SwiftUI

struct NodesTabView: View {
    @Environment(ProxyStore.self) private var store
    @State private var searchText = ""
    @State private var sortOrder: NodeSortOrder = .original
    @State private var hideUnavailable = false

    private let columns = [
        GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 10)
    ]

    var body: some View {
        VStack(spacing: 0) {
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

                    Button {
                        Task { await store.refreshCoreSnapshot() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                            .aetherGlassControl(in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .help("刷新节点列表")
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 20)
            .padding(.top, 20)
            .padding(.bottom, 12)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 16) {
                    ForEach(store.orderedGroups) { group in
                        let members = filteredMembers(for: group)
                        if !members.isEmpty || (searchText.isEmpty && !hideUnavailable) {
                            AetherCard(padding: 16, cornerRadius: 16) {
                                VStack(alignment: .leading, spacing: 12) {
                                    HStack(spacing: 8) {
                                        Text(group.name)
                                            .font(.system(size: 14, weight: .semibold))
                                        Text(group.type)
                                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(AetherTheme.cardFill))
                                        if let now = group.now {
                                            Text("当前：\(now)")
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(AetherTheme.emerald)
                                                .lineLimit(1)
                                        }
                                        Spacer()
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
                                            NodeGridCard(
                                                groupName: group.name,
                                                nodeName: member,
                                                nodeInfo: store.allProxies[member],
                                                isSelected: group.now == member,
                                                isSelectable: group.type.lowercased() == "selector",
                                                isTesting: store.testingNodes.contains(member),
                                                onSelect: {
                                                    Task { await store.selectNode(group: group.name, node: member) }
                                                },
                                                onTest: {
                                                    Task { await store.testDelay(for: member) }
                                                }
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.leading, 8)
                .padding(.trailing, 20)
                .padding(.bottom, 22)
            }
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
}

private struct NodeGridCard: View {
    let groupName: String
    let nodeName: String
    let nodeInfo: MihomoProxyNode?
    let isSelected: Bool
    let isSelectable: Bool
    let isTesting: Bool
    let onSelect: () -> Void
    let onTest: () -> Void

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(isSelected ? AetherTheme.emerald : Color.secondary.opacity(0.25))
                    .frame(width: 7, height: 7)
                Text(nodeName)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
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
                Spacer()
                Button(action: onTest) {
                    DelayBadge(delay: nodeInfo?.latestDelay, isTesting: isTesting)
                }
                .buttonStyle(.plain)
                .help("单击测试此节点延迟")
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isSelected ? AetherTheme.emeraldSoft : (hovering ? AetherTheme.cardHoverFill : AetherTheme.cardFill))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(
                            isSelected ? AetherTheme.emerald.opacity(0.45) : AetherTheme.hairline,
                            lineWidth: isSelected ? 1.0 : 0.6
                        )
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .onTapGesture {
            if isSelectable { onSelect() } else { onTest() }
        }
        .scaleEffect(hovering ? 1.012 : 1.0)
        .animation(AetherTheme.springSnappy, value: hovering)
        .animation(AetherTheme.springSnappy, value: isSelected)
        .onHover { hovering = $0 }
    }
}
