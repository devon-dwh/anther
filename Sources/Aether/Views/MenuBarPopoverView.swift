import SwiftUI

struct MenuBarPopoverView: View {
    @Environment(ProxyStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    var onOpenMainWindow: (() -> Void)?
    @State private var expandedGroup: String?

    var body: some View {
        VStack(spacing: 11) {
            headerBar

            popoverUpdateStrip

            ModeSegmentedControl(selected: store.proxyMode) { mode in
                Task { await store.setProxyMode(mode) }
            }

            dualChannelSummaryCard

            PopoverSpeedSparklineCard()

            quickNodesSection

            shieldFooterBar
        }
        .padding(14)
        .frame(width: 356)
        .background(.ultraThinMaterial)
        .onAppear {
            store.setPopoverVisible(true)
            if expandedGroup == nil {
                expandedGroup = store.orderedGroups.first?.name
            }
        }
        .onChange(of: store.orderedGroups.first?.name) { _, firstName in
            if expandedGroup == nil, let firstName {
                expandedGroup = firstName
            }
        }
        .onDisappear {
            store.setPopoverVisible(false)
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            BreathingOrb(
                isActive: store.isConnected && store.isPopoverVisible,
                color: store.hasPurityAlert ? AetherTheme.coral : AetherTheme.emerald,
                size: 8
            )

            VStack(alignment: .leading, spacing: 1) {
                Text("Aether")
                    .font(.system(size: 14.5, weight: .bold, design: .rounded))
                Text(store.proxyMode == .direct
                     ? "直连模式（已关闭代理）"
                     : (store.purityReport.map { "\(store.formattedIP($0.ip)) · \($0.countryCode)" } ?? store.activeExitNodeName))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(store.hasPurityAlert ? AetherTheme.coral : .secondary)
                    .lineLimit(1)
                    .onTapGesture {
                        store.toggleMaskIPAddresses()
                    }
                    .help("单击切换 IP 打码显示")
            }

            Spacer()

            AetherGlassContainer(spacing: 5) {
                HStack(spacing: 5) {
                    Button {
                        store.copyShellProxyCommand()
                    } label: {
                        Image(systemName: "terminal")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 25, height: 25)
                            .aetherGlassControl(in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .help("复制终端代理命令")

                    Button {
                        Task { await store.flushFakeIPCache() }
                    } label: {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 25, height: 25)
                            .aetherGlassControl(in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .help("清空 Fake-IP / DNS 缓存")

                    Button {
                        dismiss()
                        if let onOpenMainWindow {
                            onOpenMainWindow()
                        } else {
                            openWindow(id: "main")
                            NSApp.activate(ignoringOtherApps: true)
                        }
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 25, height: 25)
                            .aetherGlassControl(in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .help("打开主窗口")

                    Menu {
                        if store.isUsingAetherDaemon {
                            Text("独立 TUN 守护进程会在后台继续运行")
                            Button("仅退出界面") {
                                NSApplication.shared.terminate(nil)
                            }
                        } else if store.isUsingStandaloneEngine {
                            Button("停止独立代理并退出", role: .destructive) {
                                NSApplication.shared.terminate(nil)
                            }
                        } else {
                            Button("退出 Aether") {
                                NSApplication.shared.terminate(nil)
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 25, height: 25)
                            .aetherGlassControl(in: Circle(), interactive: true)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("更多与退出选项")
                }
            }
        }
    }

    // MARK: - Update Strip (Only rendered when an update is ready or available)

    @ViewBuilder
    private var popoverUpdateStrip: some View {
        if let ready = store.updater.readyRelease {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(AetherTheme.emerald)
                Text("v\(ready.version) 已就绪")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Button("重启更新") {
                    store.updater.applyStagedUpdateAndRestart()
                }
                .buttonStyle(.borderedProminent)
                .tint(AetherTheme.emerald)
                .controlSize(.mini)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(AetherTheme.emeraldSoft)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AetherTheme.emerald.opacity(0.3), lineWidth: 0.6))
            )
        } else if let available = store.updater.availableRelease {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11.5))
                    .foregroundStyle(AetherTheme.sky)
                Text("发现新版本 v\(available.version)")
                    .font(.system(size: 11.5, weight: .medium))
                Spacer()
                Button("下载") {
                    store.updater.downloadAndStage(available, silent: false)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(AetherTheme.skySoft)
            )
        }
    }

    // MARK: - Dual Channel Compact Strip

    private var dualChannelSummaryCard: some View {
        HStack(spacing: 8) {
            AetherCard(padding: 10, cornerRadius: 13, accentTint: AetherTheme.emerald) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("反重力 · AI")
                            .font(.system(size: 11, weight: .semibold))
                        Spacer()
                        DelayBadge(delay: store.aiChannelDelay, isTesting: store.isTestingGroup)
                    }
                    Text(store.aiChannelLeafName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            AetherCard(padding: 10, cornerRadius: 13, accentTint: AetherTheme.sky) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("日常海外")
                            .font(.system(size: 11, weight: .semibold))
                        Spacer()
                        DelayBadge(delay: store.dailyChannelDelay, isTesting: store.isTestingGroup)
                    }
                    Text(store.dailyChannelLeafName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: - Quick Nodes Picker

    private var quickNodesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.orderedGroups.isEmpty {
                AetherCard(padding: 12, cornerRadius: 12) {
                    HStack {
                        Text("未连接")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("重连") {
                            Task { await store.connectInitial() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 7) {
                        ForEach(store.orderedGroups) { group in
                            PopoverGroupRow(
                                group: group,
                                isExpanded: expandedGroup == group.name,
                                onToggle: {
                                    withAnimation(AetherTheme.springSnappy) {
                                        expandedGroup = (expandedGroup == group.name) ? nil : group.name
                                    }
                                }
                            )
                        }
                    }
                }
                .frame(maxHeight: 168)
            }
        }
    }

    // MARK: - Footer

    private var shieldFooterBar: some View {
        HStack(spacing: 6) {
            ShieldCapsule(title: "TUN", active: store.isTunEnabled)
            ShieldCapsule(title: "严格路由", active: store.isStrictRoute)
            ShieldCapsule(title: "嗅探", active: store.isSnifferEnabled)
            ShieldCapsule(title: "禁IPv6", active: store.isIPv6Blocked)
        }
    }
}

private struct PopoverSpeedSparklineCard: View {
    @Environment(ProxyStore.self) private var store

    var body: some View {
        AetherCard(padding: 11, cornerRadius: 13) {
            VStack(spacing: 8) {
                HStack {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(AetherTheme.emerald)
                        SmoothSpeedText(
                            bytesPerSec: store.currentDown,
                            fontSize: 13,
                            weight: .semibold,
                            color: .primary
                        )
                    }
                    Spacer()
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(AetherTheme.sky)
                        SmoothSpeedText(
                            bytesPerSec: store.currentUp,
                            fontSize: 13,
                            weight: .semibold,
                            color: .primary
                        )
                    }
                }
                TrafficSparklineCanvas(
                    points: store.speedHistory,
                    isActive: store.isConnected && store.isPopoverVisible,
                    height: 36
                )
            }
        }
    }
}

private struct PopoverGroupRow: View {
    @Environment(ProxyStore.self) private var store
    let group: MihomoProxyNode
    let isExpanded: Bool
    let onToggle: () -> Void

    var body: some View {
        AetherCard(padding: 9.5, cornerRadius: 12) {
            VStack(spacing: 7) {
                HStack(spacing: 7) {
                    Button(action: onToggle) {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            Text(group.name)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                            Spacer()
                            Text(group.now ?? "")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        Task { await store.testAllDelays(in: group) }
                    } label: {
                        Image(systemName: "gauge.with.dots.needle.67percent")
                            .font(.system(size: 10))
                            .foregroundStyle(AetherTheme.emerald)
                            .frame(width: 21, height: 21)
                            .background(Circle().fill(AetherTheme.emeraldSoft))
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isTestingGroup)
                }

                if isExpanded, let members = group.all {
                    let recommendation = NodeRecommender.recommend(
                        for: group,
                        allProxies: store.allProxies,
                        aiStrategy: store.rulePolicy.aiStrategy
                    )
                    let isSelector = group.type.lowercased() == "selector"
                    let owningParent = store.owningSelectorGroup(for: group)
                    let effectiveNow: String? = {
                        if isSelector { return group.now }
                        if let pNow = owningParent?.now, pNow != group.name {
                            return members.contains(pNow) ? pNow : nil
                        }
                        return group.now
                    }()
                    VStack(spacing: 4) {
                        ForEach(members, id: \.self) { member in
                            let isSelected = effectiveNow == member
                            let nodeInfo = store.allProxies[member]
                            let isRecommended = recommendation?.nodeName == member

                            Button {
                                Task { await store.selectNode(in: group, node: member) }
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(isSelected ? AetherTheme.emerald : Color.clear)
                                        .frame(width: 5.5, height: 5.5)
                                    Text(member)
                                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                        .lineLimit(1)
                                    if isRecommended {
                                        Text("推荐")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(AetherTheme.amber)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(AetherTheme.amber.opacity(0.14)))
                                            .fixedSize()
                                    }
                                    Spacer(minLength: 4)
                                    DelayBadge(
                                        delay: nodeInfo?.latestDelay,
                                        isTesting: store.testingNodes.contains(member)
                                    )
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isSelected ? AetherTheme.emeraldSoft : AetherTheme.cardFill)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(isRecommended
                                  ? "系统推荐：\(recommendation?.reason ?? "")"
                                  : (isSelector ? "单击切换为此节点" : "自动策略组（由内核自动选择）"))
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }
}
