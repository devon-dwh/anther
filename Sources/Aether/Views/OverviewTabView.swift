import SwiftUI

struct OverviewTabView: View {
    @Environment(ProxyStore.self) private var store

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 14) {
                topToolbarHeader

                if store.hasTunConflictWarning {
                    tunConflictWarningBanner
                }

                // Strict 2x2 Apple Bento Grid: exact 50/50 column widths & matched row heights
                Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 14) {
                    GridRow {
                        antigravityAIChannelCard
                            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        dailyOverseasChannelCard
                            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    GridRow {
                        liveTrafficCard
                            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        aiShieldAuditCard
                            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
            }
            .padding(.top, 20)
            .padding(.trailing, 20)
            .padding(.bottom, 22)
            .padding(.leading, 8)
        }
    }

    // MARK: - Top Floating Header

    private var topToolbarHeader: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Text("概览")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                Text(store.coreVersion)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(AetherTheme.cardFill))
            }

            Spacer()

            ModeSegmentedControl(selected: store.proxyMode) { mode in
                Task { await store.setProxyMode(mode) }
            }
            .frame(width: 224)
        }
    }

    // MARK: - Channel 1: Antigravity & AI Residential Channel

    private var antigravityAIChannelCard: some View {
        AetherCard(padding: 16, cornerRadius: 18, accentTint: store.hasPurityAlert ? AetherTheme.coral : AetherTheme.emerald) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    BreathingOrb(
                        isActive: store.isConnected && store.isMainWindowVisible,
                        color: store.hasPurityAlert ? AetherTheme.coral : AetherTheme.emerald,
                        size: 8
                    )
                    Text("反重力 · AI")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    DelayBadge(delay: store.aiChannelDelay, isTesting: store.isTestingGroup)
                }

                HStack(alignment: .center, spacing: 10) {
                    if let report = store.purityReport {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(report.ip)
                                    .font(.system(size: 18, weight: .bold, design: .monospaced))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .textSelection(.enabled)
                                Text(report.countryCode)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(AetherTheme.emerald)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(AetherTheme.emeraldSoft))
                                if let score = report.fraudScore {
                                    let scoreColor = score <= 15 ? AetherTheme.emerald : (score <= 35 ? AetherTheme.amber : AetherTheme.coral)
                                    Text("\(score)")
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundStyle(scoreColor)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(scoreColor.opacity(0.14)))
                                }
                            }
                            let locationSubtitle = report.city.isEmpty
                                ? store.aiChannelLeafName
                                : "\(store.aiChannelLeafName) · \(report.city)"
                            Text(locationSubtitle)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    } else if let err = store.purityError {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("检测失败")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(AetherTheme.coral)
                            Text(err)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    } else {
                        Text(store.isCheckingPurity ? "检测中…" : "—")
                            .font(.system(size: 14, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button {
                        Task { await store.checkExitPurity(includeMatrix: true) }
                    } label: {
                        Group {
                            if store.isCheckingPurity || store.isCheckingMatrix {
                                ProgressView().controlSize(.mini).scaleEffect(0.75)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(AetherTheme.emerald)
                            }
                        }
                        .frame(width: 28, height: 28)
                        .aetherGlassControl(in: Circle(), tint: AetherTheme.emerald, interactive: true)
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isCheckingPurity)
                    .help("重新检测出口纯净度与 AI 矩阵 (⌘⇧P)")
                }

                // AI Reachability Matrix Strip (responsive wrapping so narrow windows never clip or skew Bento columns)
                if !store.aiMatrixResults.isEmpty {
                    AetherFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                        ForEach(store.aiMatrixResults) { probe in
                            HStack(spacing: 3.5) {
                                Circle()
                                    .fill(probe.reachable ? AetherTheme.emerald : AetherTheme.coral)
                                    .frame(width: 5, height: 5)
                                Text(probe.name)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .fixedSize()
                                if let ms = probe.latencyMs, probe.reachable {
                                    Text("\(ms)")
                                        .font(.system(size: 9, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .fixedSize()
                                }
                            }
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule()
                                    .fill(probe.reachable ? AetherTheme.emeraldSoft : AetherTheme.coral.opacity(0.12))
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Spacer(minLength: 2)

                if let report = store.purityReport, let claudeIP = report.claudeIP {
                    HStack(spacing: 5) {
                        Image(systemName: report.isIPConsistent ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(report.isIPConsistent ? AetherTheme.emerald : AetherTheme.coral)
                        Text(report.isIPConsistent ? "出口一致 · \(report.claudeColo ?? "OK")" : "出口不一致 (\(claudeIP))")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(report.isIPConsistent ? .secondary : AetherTheme.coral)
                    }
                    .frame(height: 22, alignment: .leading)
                } else {
                    Color.clear.frame(height: 22)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: - Channel 2: Daily Overseas Channel

    private var dailyOverseasChannelCard: some View {
        AetherCard(padding: 16, cornerRadius: 18, accentTint: AetherTheme.sky) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    BreathingOrb(isActive: store.isConnected && store.isMainWindowVisible, color: AetherTheme.sky, size: 8)
                    Text("日常海外")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    DelayBadge(delay: store.dailyChannelDelay, isTesting: store.isTestingGroup)
                }

                if let dailyGroup = store.dailyChannelGroupNode {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(store.purityReport?.dailyIP ?? store.dailyChannelLeafName)
                                .font(.system(size: 18, weight: .bold, design: .monospaced))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .textSelection(.enabled)
                            if let colo = store.purityReport?.dailyColo, !colo.isEmpty {
                                Text(colo)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(AetherTheme.sky)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(AetherTheme.skySoft))
                            }
                        }

                        Text(store.dailyChannelLeafName)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 6) {
                        ForEach((dailyGroup.all ?? []).prefix(3), id: \.self) { option in
                            let isSel = dailyGroup.now == option
                            Button {
                                Task {
                                    await store.selectNode(group: dailyGroup.name, node: option)
                                    await store.checkExitPurity(includeMatrix: false)
                                }
                            } label: {
                                Text(shortOptionLabel(option))
                                    .font(.system(size: 11, weight: isSel ? .semibold : .medium))
                                    .foregroundStyle(isSel ? AetherTheme.sky : .secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule()
                                            .fill(isSel ? AetherTheme.skySoft : AetherTheme.cardFill)
                                            .overlay(
                                                Capsule().strokeBorder(isSel ? AetherTheme.sky.opacity(0.35) : AetherTheme.hairline, lineWidth: 0.6)
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(height: 24, alignment: .leading)
                } else {
                    Spacer(minLength: 4)
                    Button {
                        Task { await store.applyDualChannelHotReload() }
                    } label: {
                        HStack(spacing: 6) {
                            if store.isDaemonBusy {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.triangle.branch")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            Text("启用双通道")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(AetherTheme.sky)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(AetherTheme.skySoft))
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isDaemonBusy)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: - Live Traffic Waveform Card

    private var liveTrafficCard: some View {
        AetherCard(padding: 16, cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("流量")
                        .font(.system(size: 13.5, weight: .semibold))
                    Spacer()
                    Text("\(store.connections.count) 连接")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 22) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("下行")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Text(ByteFormatter.speed(store.currentDown))
                            .font(.system(size: 20, weight: .semibold, design: .monospaced))
                            .foregroundStyle(AetherTheme.emerald)
                            .contentTransition(.numericText())
                        Text(ByteFormatter.size(store.totalDownload))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("上行")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Text(ByteFormatter.speed(store.currentUp))
                            .font(.system(size: 20, weight: .semibold, design: .monospaced))
                            .foregroundStyle(AetherTheme.sky)
                            .contentTransition(.numericText())
                        Text(ByteFormatter.size(store.totalUpload))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                }

                Spacer(minLength: 4)

                TrafficSparklineCanvas(points: store.speedHistory, height: 78)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: - Shield Status + Quick Tools + Subscription Usage Card

    private var aiShieldAuditCard: some View {
        AetherCard(padding: 16, cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("防护状态")
                        .font(.system(size: 13.5, weight: .semibold))
                    Spacer()
                    AetherGlassContainer(spacing: 5) {
                        HStack(spacing: 5) {
                            Button {
                                store.copyShellProxyCommand()
                            } label: {
                                Image(systemName: "terminal")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24, height: 24)
                                    .aetherGlassControl(in: Circle(), interactive: true)
                            }
                            .buttonStyle(.plain)
                            .help("复制终端代理命令 (⌘⇧C)")

                            Button {
                                Task { await store.flushFakeIPCache() }
                            } label: {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24, height: 24)
                                    .aetherGlassControl(in: Circle(), interactive: true)
                            }
                            .buttonStyle(.plain)
                            .help("清空 Fake-IP / DNS 缓存 (⌘⇧F)")
                        }
                    }
                }

                auditRow("TUN", detail: store.runtimeConfig?.tun?.stack ?? "关闭", ok: store.isTunEnabled)
                auditRow("严格路由", detail: store.isStrictRoute ? "开启" : "关闭", ok: store.isStrictRoute)
                auditRow("域名嗅探", detail: store.isSnifferEnabled ? "开启" : "关闭", ok: store.isSnifferEnabled)
                auditRow("IPv6 阻断", detail: store.isIPv6Blocked ? "开启" : "关闭", ok: store.isIPv6Blocked)

                Spacer(minLength: 4)

                if let sub = store.selectedSubscription {
                    Divider().opacity(0.4)
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("订阅 · \(sub.name)")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .lineLimit(1)
                                if let expiry = sub.expirySummary {
                                    let isSoon = (sub.remainingDays ?? 99) <= 7
                                    Text(expiry)
                                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(isSoon ? AetherTheme.coral : .secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(isSoon ? AetherTheme.coral.opacity(0.14) : AetherTheme.cardFill))
                                }
                            }
                            Text(sub.usageSummary)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !sub.url.isEmpty {
                            Button {
                                Task { await store.updateSubscription(sub) }
                            } label: {
                                HStack(spacing: 4) {
                                    if store.isUpdatingSubscription {
                                        ProgressView().controlSize(.mini).scaleEffect(0.75)
                                    } else {
                                        Image(systemName: "arrow.triangle.2.circlepath")
                                            .font(.system(size: 10.5, weight: .semibold))
                                    }
                                    Text("更新")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundStyle(AetherTheme.emerald)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4.5)
                                .background(Capsule().fill(AetherTheme.emeraldSoft))
                            }
                            .buttonStyle(.plain)
                            .disabled(store.isUpdatingSubscription)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func auditRow(_ title: String, detail: String, ok: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 12))
                .foregroundStyle(ok ? AetherTheme.emerald : .secondary)
            Text(title)
                .font(.system(size: 12, weight: .medium))
            Spacer()
            Text(detail)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    private func shortOptionLabel(_ name: String) -> String {
        if name.contains("高速直连") { return "高速直连" }
        if name.contains("反重力") || name.contains("家宽") { return "家宽" }
        return name.replacingOccurrences(of: "美国VPS直连-", with: "")
    }

    private var tunConflictWarningBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundStyle(AetherTheme.coral)
            VStack(alignment: .leading, spacing: 2) {
                Text("TUN 虚拟网卡未接管（被其他代理后台服务抢占）")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("检测到重启后 Clash Verge 等旧服务抢占了系统路由，导致连接数为 0 且 AI 走错线路。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                Task { await store.installIndependentTunDaemon() }
            } label: {
                HStack(spacing: 5) {
                    if store.isDaemonBusy {
                        ProgressView().controlSize(.mini).scaleEffect(0.75)
                    }
                    Text("一键接管并禁用冲突服务")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(AetherTheme.coral))
            }
            .buttonStyle(.plain)
            .disabled(store.isDaemonBusy)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AetherTheme.coral.opacity(0.10))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(AetherTheme.coral.opacity(0.32), lineWidth: 0.8))
        )
    }
}
