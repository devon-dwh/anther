import SwiftUI
import AppKit

private enum ConnectionsSubTab: String, CaseIterable, Identifiable {
    case active = "实时连接"
    case recent = "最近请求"
    case dns = "DNS 查询"

    var id: String { rawValue }
}

private enum ConnectionChannelFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case ai = "反重力·AI"
    case daily = "日常海外"
    case direct = "直连"

    var id: String { rawValue }
}

private enum ConnectionSortMode: String, CaseIterable, Identifiable {
    case speed = "实时速率"
    case traffic = "总流量"
    case newest = "最新"

    var id: String { rawValue }
}

private struct ProcessConnectionGroup: Identifiable {
    let id: String
    let processName: String
    let connections: [MihomoConnection]
    let totalDown: Int64
    let totalUp: Int64
    let speedDown: Int64
    let speedUp: Int64
    let channels: [String]
}

struct ConnectionsTabView: View {
    @Environment(ProxyStore.self) private var store
    @State private var subTab: ConnectionsSubTab = .active
    @State private var filterText = ""
    @State private var channelFilter: ConnectionChannelFilter = .all
    @State private var sortMode: ConnectionSortMode = .traffic
    @State private var groupByProcess = false
    @State private var dnsQueryInput = ""
    @State private var dnsQueryType = "A"
    @Namespace private var connTabNS

    private static let aiChainTokens: Set<String> = [
        DualChannelConfigGenerator.aiChannelGroup,
        DualChannelConfigGenerator.aiAutoGroup,
        "🔒反重力·AI家宽",
        "🇺🇸美国家宽-206"
    ]

    private static let dailyChainTokens: Set<String> = [
        DualChannelConfigGenerator.dailyChannelGroup,
        DualChannelConfigGenerator.dailyFastGroup,
        "⚡日常海外"
    ]

    private func channelMatches(_ conn: MihomoConnection) -> Bool {
        switch channelFilter {
        case .all:
            return true
        case .direct:
            return conn.chains.first == "DIRECT"
        case .ai:
            return conn.chains.contains { Self.aiChainTokens.contains($0) }
        case .daily:
            return conn.chains.first != "DIRECT"
                && !conn.chains.contains { Self.aiChainTokens.contains($0) }
                && (conn.chains.contains { Self.dailyChainTokens.contains($0) } || conn.chains.count > 0)
        }
    }

    private var filtered: [MihomoConnection] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = store.connections.filter { c in
            guard channelMatches(c) else { return false }
            guard !q.isEmpty else { return true }
            return c.metadata.displayHost.lowercased().contains(q)
                || (c.metadata.process?.lowercased().contains(q) ?? false)
                || c.displayRule.lowercased().contains(q)
                || c.displayChain.lowercased().contains(q)
        }

        switch sortMode {
        case .traffic:
            return base.sorted { ($0.download + $0.upload) > ($1.download + $1.upload) }
        case .speed:
            return base.sorted { a, b in
                let sa = store.connectionSpeeds[a.id] ?? (0, 0)
                let sb = store.connectionSpeeds[b.id] ?? (0, 0)
                let ta = sa.down + sa.up
                let tb = sb.down + sb.up
                if ta != tb { return ta > tb }
                return (a.download + a.upload) > (b.download + b.upload)
            }
        case .newest:
            return base.sorted { $0.start > $1.start }
        }
    }

    private var groupedByProcess: [ProcessConnectionGroup] {
        var buckets: [String: [MihomoConnection]] = [:]
        for conn in filtered {
            let name = (conn.metadata.process?.isEmpty == false) ? conn.metadata.process! : "系统 / 未知进程"
            buckets[name, default: []].append(conn)
        }
        let groups = buckets.map { (name, list) -> ProcessConnectionGroup in
            var tDown: Int64 = 0
            var tUp: Int64 = 0
            var sDown: Int64 = 0
            var sUp: Int64 = 0
            var channelSet: Set<String> = []
            for c in list {
                tDown += c.download
                tUp += c.upload
                if let sp = store.connectionSpeeds[c.id] {
                    sDown += sp.down
                    sUp += sp.up
                }
                if c.chains.first == "DIRECT" {
                    channelSet.insert("DIRECT")
                } else if c.chains.contains(where: { Self.aiChainTokens.contains($0) }) {
                    channelSet.insert(DualChannelConfigGenerator.aiChannelGroup)
                } else if let top = c.chains.last {
                    channelSet.insert(top)
                }
            }
            return ProcessConnectionGroup(
                id: name,
                processName: name,
                connections: list,
                totalDown: tDown,
                totalUp: tUp,
                speedDown: sDown,
                speedUp: sUp,
                channels: Array(channelSet).sorted()
            )
        }

        switch sortMode {
        case .speed:
            return groups.sorted { ($0.speedDown + $0.speedUp) > ($1.speedDown + $1.speedUp) }
        case .traffic, .newest:
            return groups.sorted { ($0.totalDown + $0.totalUp) > ($1.totalDown + $1.totalUp) }
        }
    }

    private var filteredRecent: [ClosedConnectionRecord] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.recentClosedConnections }
        return store.recentClosedConnections.filter {
            $0.host.lowercased().contains(q)
                || ($0.process?.lowercased().contains(q) ?? false)
                || $0.rule.lowercased().contains(q)
                || $0.chain.lowercased().contains(q)
        }
    }

    private var filteredDNS: [DNSQueryRecord] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.dnsQueryLogs }
        return store.dnsQueryLogs.filter {
            $0.domain.lowercased().contains(q)
                || $0.answer.lowercased().contains(q)
                || $0.upstream.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                // Header + 3-Segment View Switcher (Live / Recent / DNS)
                HStack(spacing: 12) {
                    Text("连接")
                        .font(.system(size: 20, weight: .bold, design: .rounded))

                    AetherGlassContainer(spacing: 4) {
                        HStack(spacing: 3) {
                            ForEach(ConnectionsSubTab.allCases) { tab in
                                let isSel = subTab == tab
                                Button {
                                    withAnimation(AetherTheme.springSnappy) {
                                        subTab = tab
                                    }
                                } label: {
                                    HStack(spacing: 4.5) {
                                        Text(tab.rawValue)
                                            .font(.system(size: 11.5, weight: isSel ? .semibold : .medium))
                                        Text("\(subTabCount(tab))")
                                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(isSel ? AetherTheme.emerald : .secondary)
                                    }
                                    .foregroundStyle(isSel ? Color.primary : Color.secondary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5.5)
                                    .background {
                                        if isSel {
                                            Capsule()
                                                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.95))
                                                .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                                                .matchedGeometryEffect(id: "conn_subtab", in: connTabNS)
                                        }
                                    }
                                    .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(3)
                        .aetherGlassControl(in: Capsule(), interactive: false)
                    }

                    Spacer()
                }

                AetherGlassContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            TextField(
                                subTab == .dns ? "过滤域名、解析结果或上游 DNS…" : "过滤域名、进程、规则或链路…（右键可快速加规则）",
                                text: $filterText
                            )
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            Capsule()
                                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
                        )

                        if subTab == .active {
                            Button {
                                withAnimation(AetherTheme.springSnappy) {
                                    groupByProcess.toggle()
                                }
                            } label: {
                                Label("按进程", systemImage: groupByProcess ? "square.stack.3d.up.fill" : "square.stack.3d.up")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(groupByProcess ? AetherTheme.emerald : .secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .aetherGlassControl(in: Capsule(), tint: groupByProcess ? AetherTheme.emerald : nil, interactive: true)
                            }
                            .buttonStyle(.plain)
                            .help("按应用进程聚合查看各通道流量")

                            Menu {
                                ForEach(ConnectionSortMode.allCases) { mode in
                                    Button {
                                        sortMode = mode
                                    } label: {
                                        if mode == sortMode {
                                            Label(mode.rawValue, systemImage: "checkmark")
                                        } else {
                                            Text(mode.rawValue)
                                        }
                                    }
                                }
                            } label: {
                                Label(sortMode.rawValue, systemImage: "arrow.up.arrow.down")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .aetherGlassControl(in: Capsule(), interactive: true)
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()

                            Button(role: .destructive) {
                                Task { await store.closeAllConnections() }
                            } label: {
                                Label("断开全部", systemImage: "xmark.circle")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(AetherTheme.coral)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .aetherGlassControl(in: Capsule(), tint: AetherTheme.coral, interactive: true)
                            }
                            .buttonStyle(.plain)
                        } else if subTab == .recent {
                            Button {
                                store.clearRecentConnections()
                            } label: {
                                Label("清空历史", systemImage: "trash")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .aetherGlassControl(in: Capsule(), interactive: true)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button {
                                store.clearDNSQueryLogs()
                            } label: {
                                Label("清空记录", systemImage: "trash")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .aetherGlassControl(in: Capsule(), interactive: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if subTab == .active {
                    // Channel filter pills strip
                    HStack(spacing: 6) {
                        ForEach(ConnectionChannelFilter.allCases) { f in
                            let isSel = channelFilter == f
                            let tint = filterColor(f)
                            Button {
                                withAnimation(AetherTheme.springSnappy) {
                                    channelFilter = f
                                }
                            } label: {
                                Text(f.rawValue)
                                    .font(.system(size: 11, weight: isSel ? .semibold : .medium))
                                    .foregroundStyle(isSel ? tint : .secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule()
                                            .fill(isSel ? tint.opacity(0.14) : AetherTheme.cardFill)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                        Text(groupByProcess ? "\(groupedByProcess.count) 个进程 · \(filtered.count) 条连接" : "\(filtered.count) 条连接")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                } else if subTab == .dns {
                    // On-demand instant DNS query bar for Fake-IP / leak verification
                    HStack(spacing: 8) {
                        TextField("输入域名即时查询内核 DNS（如 claude.ai / baidu.com）", text: $dnsQueryInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .onSubmit {
                                Task { await store.performDNSLookup(domain: dnsQueryInput, type: dnsQueryType) }
                            }
                        Picker("", selection: $dnsQueryType) {
                            Text("A").tag("A")
                            Text("AAAA").tag("AAAA")
                        }
                        .labelsHidden()
                        .frame(width: 72)
                        Button {
                            Task { await store.performDNSLookup(domain: dnsQueryInput, type: dnsQueryType) }
                        } label: {
                            HStack(spacing: 4) {
                                if store.isDNSLookupBusy {
                                    ProgressView().controlSize(.mini).scaleEffect(0.7)
                                }
                                Text("即时解析")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AetherTheme.emerald)
                        .disabled(dnsQueryInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isDNSLookupBusy || !store.isConnected)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 30)
            .padding(.bottom, 10)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 7) {
                    switch subTab {
                    case .active:
                        if groupByProcess {
                            ForEach(groupedByProcess) { group in
                                ProcessGroupRowView(
                                    group: group,
                                    maskIP: store.maskIPAddresses,
                                    onAddRule: { target in
                                        guard group.processName != "系统 / 未知进程" else { return }
                                        Task {
                                            await store.addCustomRule(
                                                matchType: .processName,
                                                value: group.processName,
                                                target: target,
                                                applyImmediately: true
                                            )
                                        }
                                    },
                                    onCloseProcess: {
                                        Task { await store.closeConnectionsForProcess(group.processName) }
                                    }
                                )
                            }
                        } else {
                            ForEach(filtered) { conn in
                                let sp = store.connectionSpeeds[conn.id] ?? (0, 0)
                                ConnectionRowView(
                                    conn: conn,
                                    speedDown: sp.down,
                                    speedUp: sp.up,
                                    maskIP: store.maskIPAddresses,
                                    onClose: {
                                        Task { await store.closeConnection(id: conn.id) }
                                    },
                                    onAddRule: { matchType, value, target in
                                        Task { await store.addCustomRule(matchType: matchType, value: value, target: target, applyImmediately: true) }
                                    },
                                    onCopyHost: { host in
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(host, forType: .string)
                                        store.showToast("已复制：\(host)")
                                    }
                                )
                            }
                        }

                    case .recent:
                        if filteredRecent.isEmpty {
                            emptyPlaceholder(
                                icon: "clock.arrow.circlepath",
                                title: "暂无已关闭连接记录",
                                subtitle: "短连接关闭后会自动留存在内存环形缓冲（最多 300 条），方便排查一闪而过的请求"
                            )
                        } else {
                            ForEach(filteredRecent) { rec in
                                RecentConnectionRowView(
                                    record: rec,
                                    maskIP: store.maskIPAddresses,
                                    onAddRule: { matchType, value, target in
                                        Task { await store.addCustomRule(matchType: matchType, value: value, target: target, applyImmediately: true) }
                                    }
                                )
                            }
                        }

                    case .dns:
                        if filteredDNS.isEmpty {
                            emptyPlaceholder(
                                icon: "network.badge.shield.half.filled",
                                title: "正在监听 DNS 解析事件…",
                                subtitle: "新发起的 DNS 解析会自动展示在此，也可在上方输入域名点击「即时解析」验证 Fake-IP 与分流"
                            )
                        } else {
                            ForEach(filteredDNS) { rec in
                                DNSQueryRowView(record: rec, maskIP: store.maskIPAddresses)
                            }
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 92)
            }
        }
        .onChange(of: subTab) { _, next in
            store.isWatchingDNSLogs = (next == .dns)
        }
        .onAppear {
            store.isWatchingDNSLogs = (subTab == .dns)
        }
        .onDisappear {
            store.isWatchingDNSLogs = false
        }
    }

    private func subTabCount(_ tab: ConnectionsSubTab) -> Int {
        switch tab {
        case .active: return store.connections.count
        case .recent: return store.recentClosedConnections.count
        case .dns: return store.dnsQueryLogs.count
        }
    }

    private func emptyPlaceholder(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 24))
                .foregroundStyle(.secondary.opacity(0.6))
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 54)
    }

    private func filterColor(_ f: ConnectionChannelFilter) -> Color {
        switch f {
        case .all: return .primary
        case .ai: return AetherTheme.emerald
        case .daily: return AetherTheme.sky
        case .direct: return .secondary
        }
    }
}

private struct ProcessGroupRowView: View {
    let group: ProcessConnectionGroup
    let maskIP: Bool
    let onAddRule: (CustomRuleTarget) -> Void
    let onCloseProcess: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(AetherTheme.springSnappy) {
                        expanded.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                        Image(systemName: "app.dashed")
                            .font(.system(size: 13))
                            .foregroundStyle(AetherTheme.emerald)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(group.processName)
                                    .font(.system(size: 13, weight: .semibold))
                                Text("\(group.connections.count) 条")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(AetherTheme.cardFill))
                            }
                            HStack(spacing: 5) {
                                ForEach(group.channels, id: \.self) { ch in
                                    let isAI = ch == DualChannelConfigGenerator.aiChannelGroup
                                    let isDirect = ch == "DIRECT"
                                    Text(ch)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(isAI ? AetherTheme.emerald : (isDirect ? .secondary : AetherTheme.sky))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(isAI ? AetherTheme.emeraldSoft : (isDirect ? AetherTheme.cardFill : AetherTheme.skySoft)))
                                }
                            }
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                VStack(alignment: .trailing, spacing: 2) {
                    if group.speedDown > 0 || group.speedUp > 0 {
                        Text("↓ \(ByteFormatter.speed(group.speedDown))  ↑ \(ByteFormatter.speed(group.speedUp))")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(AetherTheme.emerald)
                    }
                    Text("累计 ↓ \(ByteFormatter.size(group.totalDown))  ↑ \(ByteFormatter.size(group.totalUp))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            if expanded {
                VStack(spacing: 4) {
                    ForEach(group.connections.prefix(20)) { conn in
                        HStack(spacing: 8) {
                            Text(maskIP ? IPMasker.maskIfIP(conn.metadata.displayHost) : conn.metadata.displayHost)
                                .font(.system(size: 11, design: .monospaced))
                                .lineLimit(1)
                            Spacer()
                            Text(conn.displayChain)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text("↓ \(ByteFormatter.size(conn.download))")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(AetherTheme.cardFill))
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.68))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(AetherTheme.hairline, lineWidth: 0.6))
        )
        .contextMenu {
            if group.processName != "系统 / 未知进程" {
                Button("进程「\(group.processName)」加入「反重力·AI」") { onAddRule(.ai) }
                Button("进程「\(group.processName)」加入「日常海外」") { onAddRule(.daily) }
                Button("进程「\(group.processName)」加入直连 (DIRECT)") { onAddRule(.direct) }
                Divider()
            }
            Button("断开此进程全部连接", role: .destructive, action: onCloseProcess)
        }
    }
}

private struct ConnectionRowView: View {
    let conn: MihomoConnection
    let speedDown: Int64
    let speedUp: Int64
    let maskIP: Bool
    let onClose: () -> Void
    let onAddRule: (CustomRuleMatchType, String, CustomRuleTarget) -> Void
    let onCopyHost: (String) -> Void
    @State private var hovering = false

    private var isDirect: Bool {
        conn.chains.first == "DIRECT"
    }

    private var hasDomainHost: Bool {
        if let h = conn.metadata.host, !h.isEmpty { return true }
        return false
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(maskIP ? IPMasker.maskIfIP(conn.metadata.displayHost) : conn.metadata.displayHost)
                        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                    if let port = conn.metadata.destinationPort {
                        Text(":\(port)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                    if let net = conn.metadata.network?.uppercased() {
                        Text(net)
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4).fill(AetherTheme.cardFill))
                    }
                }

                HStack(spacing: 8) {
                    if let proc = conn.metadata.process, !proc.isEmpty {
                        Label(proc, systemImage: "app.dashed")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text(conn.displayRule)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 3) {
                Text(conn.displayChain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isDirect ? Color.secondary : AetherTheme.emerald)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(isDirect ? AetherTheme.cardFill : AetherTheme.emeraldSoft))
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if speedDown > 0 || speedUp > 0 {
                        Text("↓\(ByteFormatter.speed(speedDown))")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(AetherTheme.emerald)
                    }
                    Text("↓ \(ByteFormatter.size(conn.download))  ↑ \(ByteFormatter.size(conn.upload))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            if hovering {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(AetherTheme.cardHoverFill))
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.68))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(AetherTheme.hairline, lineWidth: 0.6))
        )
        .contextMenu {
            if hasDomainHost, let host = conn.metadata.host {
                Button("域名加入「反重力·AI」通道") {
                    onAddRule(.domainSuffix, host, .ai)
                }
                Button("域名加入「日常海外」通道") {
                    onAddRule(.domainSuffix, host, .daily)
                }
                Button("域名加入直连 (DIRECT)") {
                    onAddRule(.domainSuffix, host, .direct)
                }
                Divider()
            }
            if let proc = conn.metadata.process, !proc.isEmpty {
                Button("进程「\(proc)」加入「反重力·AI」") {
                    onAddRule(.processName, proc, .ai)
                }
                Button("进程「\(proc)」加入直连 (DIRECT)") {
                    onAddRule(.processName, proc, .direct)
                }
                Divider()
            }
            Button("复制地址") {
                onCopyHost(conn.metadata.displayHost)
            }
            Button("断开此连接", role: .destructive) {
                onClose()
            }
        }
        .onHover { isHovering in
            withAnimation(.easeOut(duration: 0.16)) {
                hovering = isHovering
            }
        }
    }
}

// MARK: - Recent Closed Connection Row

private struct RecentConnectionRowView: View {
    let record: ClosedConnectionRecord
    let maskIP: Bool
    let onAddRule: (CustomRuleMatchType, String, CustomRuleTarget) -> Void

    private var hasDomainHost: Bool {
        !record.host.isEmpty && record.host.contains(".") && !CIDRMatcher.isValidIPv4(record.host)
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(maskIP ? IPMasker.maskIfIP(record.host) : record.host)
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                    Text(record.network)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(AetherTheme.cardFill))
                    if let proc = record.process, !proc.isEmpty {
                        Text(proc)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(AetherTheme.cardFill))
                    }
                }
                HStack(spacing: 8) {
                    Text(record.rule)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text("•")
                        .foregroundStyle(.quaternary)
                    Text(record.chain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(record.chain.contains("DIRECT") ? .secondary : AetherTheme.emerald)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(record.closedAt.formatted(date: .omitted, time: .standard))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                Text("↓ \(ByteFormatter.size(record.download))  ↑ \(ByteFormatter.size(record.upload))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.62))
        )
        .contextMenu {
            if hasDomainHost {
                Button("域名加入「反重力·AI」通道") { onAddRule(.domainSuffix, record.host, .ai) }
                Button("域名加入「日常海外」通道") { onAddRule(.domainSuffix, record.host, .daily) }
                Button("域名加入直连 (DIRECT)") { onAddRule(.domainSuffix, record.host, .direct) }
            }
            if let proc = record.process, !proc.isEmpty {
                Button("进程「\(proc)」加入「反重力·AI」") { onAddRule(.processName, proc, .ai) }
                Button("进程「\(proc)」加入直连 (DIRECT)") { onAddRule(.processName, proc, .direct) }
            }
        }
    }
}

// MARK: - DNS Query Diagnostic Row

private struct DNSQueryRowView: View {
    let record: DNSQueryRecord
    let maskIP: Bool

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(record.domain)
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                    Text(record.recordType)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(AetherTheme.sky)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(AetherTheme.skySoft))
                    Text(record.isFakeIP ? "Fake-IP" : "真实解析")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(record.isFakeIP ? AetherTheme.emerald : AetherTheme.amber)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(record.isFakeIP ? AetherTheme.emeraldSoft : AetherTheme.amber.opacity(0.14)))
                }

                Text(maskIP ? IPMasker.maskIfIP(record.answer) : record.answer)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(record.upstream)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(record.timestamp.formatted(date: .omitted, time: .standard))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.62))
        )
    }
}
