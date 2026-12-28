import SwiftUI

struct OverviewTabView: View {
    @Environment(ProxyStore.self) private var store
    @State private var showExitAuditSheet = false
    @State private var flushPulse = 0
    @State private var flushJustSucceeded = false
    @State private var auditPulse = 0

    var body: some View {
        VStack(spacing: 10) {
            topToolbarHeader

            // Frameless airy Vercel/Cloudflare-style flat dotted world map canvas
            framelessWorldMapStage
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            bottomShieldAndSubBar
        }
        .padding(.top, 30)
        .padding(.horizontal, 24)
        .padding(.bottom, 86)
        .sheet(isPresented: $showExitAuditSheet) {
            ExitHistoryAndAuditSheet()
                .environment(store)
        }
    }

    // MARK: - Top Floating Header

    private var topToolbarHeader: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Text("概览")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                HStack(spacing: 4) {
                    Text(store.activeCoreKind.displayName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(store.activeCoreKind == .concord ? AetherTheme.sky : AetherTheme.emerald)
                    Text(store.coreVersion)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(AetherTheme.cardFill))
            }

            Spacer()

            AetherGlassContainer(spacing: 8) {
                HStack(spacing: 8) {
                    // Unified minimalist glass pill for the 3 quick actions (flush DNS, audit, IP mask)
                    HStack(spacing: 2) {
                        OverviewToolbarIconButton(
                            systemName: flushJustSucceeded ? "checkmark" : "sparkles",
                            tint: flushJustSucceeded ? AetherTheme.emerald : nil,
                            isActive: flushJustSucceeded,
                            bounceTrigger: flushPulse,
                            helpText: "清空 Fake-IP / DNS 缓存 (⌘⇧F)"
                        ) {
                            flushPulse += 1
                            Task {
                                await store.flushFakeIPCache()
                                withAnimation(AetherTheme.springSnappy) {
                                    flushJustSucceeded = true
                                }
                                try? await Task.sleep(for: .seconds(1.1))
                                withAnimation(AetherTheme.springSnappy) {
                                    flushJustSucceeded = false
                                }
                            }
                        }

                        OverviewToolbarIconButton(
                            systemName: "shield.lefthalf.filled.badge.checkmark",
                            tint: store.hasPurityAlert ? AetherTheme.coral : nil,
                            isActive: store.hasPurityAlert,
                            bounceTrigger: auditPulse,
                            helpText: "出口历史与防泄露体检"
                        ) {
                            auditPulse += 1
                            showExitAuditSheet = true
                        }

                        OverviewToolbarIconButton(
                            systemName: store.maskIPAddresses ? "eye.slash" : "eye",
                            tint: store.maskIPAddresses ? AetherTheme.emerald : nil,
                            isActive: store.maskIPAddresses,
                            bounceTrigger: store.maskIPAddresses ? 1 : 0,
                            helpText: store.maskIPAddresses ? "显示完整 IP (⌘⇧H)" : "开启 IP 打码保护 (⌘⇧H)"
                        ) {
                            store.toggleMaskIPAddresses()
                        }
                    }
                    .padding(3.5)
                    .aetherGlassControl(in: Capsule(), interactive: false)

                    ModeSegmentedControl(selected: store.proxyMode) { mode in
                        Task { await store.setProxyMode(mode) }
                    }
                    .frame(width: 214)
                }
            }
        }
    }

    // MARK: - Frameless Flat Dotted World Map Stage (Plan B)

    private var resolvedAITarget: GeoPoint {
        GeoCoordinateResolver.resolve(
            colo: store.purityReport?.claudeColo,
            city: store.purityReport?.city,
            countryCode: store.purityReport?.countryCode,
            nodeName: store.aiChannelLeafName,
            preferCityOverColo: true,
            fallback: GeoPoint(lat: 38.90, lon: -77.04, label: "US")
        )
    }

    private var resolvedDailyTarget: GeoPoint? {
        guard store.dailyChannelGroupNode != nil else { return nil }
        return GeoCoordinateResolver.resolve(
            colo: store.purityReport?.dailyColo,
            city: nil,
            countryCode: nil,
            nodeName: store.dailyChannelLeafName,
            preferCityOverColo: false,
            fallback: GeoPoint(lat: 33.94, lon: -118.41, label: "LAX")
        )
    }

    private var framelessWorldMapStage: some View {
        let isWarn = store.aiChannelIsResidentialWarning && !store.hasPurityAlert
        let aiAccent: Color = store.hasPurityAlert ? AetherTheme.coral : (isWarn ? AetherTheme.amber : AetherTheme.emerald)
        let isDirect = store.proxyMode == .direct

        return VStack(spacing: 2) {
            // Top Floating Dual-IP Row (completely transparent, zero card background)
            HStack(alignment: .top, spacing: 16) {
                topLeftAIIPHeader(accent: aiAccent, isWarn: isWarn)
                Spacer(minLength: 16)
                topRightDailyIPHeader
            }
            .padding(.horizontal, 4)
            .padding(.top, 4)

            // Full-Bleed Flat Pale Dotted World Map + Live Trans-Pacific Arcs + Live Speed HUD
            ZStack(alignment: .bottomLeading) {
                WorldMapFlowView(
                    origin: GeoCoordinateResolver.localOrigin,
                    aiTarget: resolvedAITarget,
                    dailyTarget: resolvedDailyTarget,
                    isConnected: store.isConnected,
                    isDirectMode: isDirect,
                    isAnimating: store.isMainWindowVisible,
                    hasAlert: store.hasPurityAlert,
                    isWarning: isWarn
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                MapSpeedTelemetryOverlay()
                    .padding(.leading, 4)
                    .padding(.bottom, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Top-Left: Transparent AI Channel IP Header

    private func topLeftAIIPHeader(accent: Color, isWarn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                BreathingOrb(
                    isActive: store.isConnected && store.isMainWindowVisible && store.proxyMode != .direct,
                    color: accent,
                    size: 6.5
                )
                Text("反重力 · AI")
                    .font(.system(size: 12.5, weight: .semibold))
                DelayBadge(delay: store.aiChannelDelay, isTesting: store.isTestingGroup)

                if isWarn {
                    Text("非美区")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(AetherTheme.amber)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(AetherTheme.amber.opacity(0.14)))
                } else if let report = store.purityReport, let claudeIP = report.claudeIP {
                    HStack(spacing: 3) {
                        Image(systemName: report.isIPConsistent ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(report.isIPConsistent ? AetherTheme.emerald : AetherTheme.coral)
                        Text(report.isIPConsistent ? "一致" : "不一致(\(store.formattedIP(claudeIP)))")
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(report.isIPConsistent ? .secondary : AetherTheme.coral)
                    }
                }

                Button {
                    Task { await store.checkExitPurity(includeMatrix: true) }
                } label: {
                    Group {
                        if store.isCheckingPurity || store.isCheckingMatrix {
                            ProgressView().controlSize(.mini).scaleEffect(0.65)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(AetherTheme.emerald)
                        }
                    }
                    .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .disabled(store.isCheckingPurity)
                .help("重新检测出口纯净度与 AI 矩阵 (⌘⇧P)")
            }

            if let report = store.purityReport {
                HStack(spacing: 6) {
                    Text(store.formattedIP(report.ip))
                        .font(.system(size: 21, weight: .bold, design: .monospaced))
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

                Text(report.city.isEmpty ? store.aiChannelLeafName : "\(store.aiChannelLeafName) · \(report.city)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text(store.isCheckingPurity ? "检测中…" : (store.purityError ?? "—"))
                    .font(.system(size: 18, weight: .semibold, design: .monospaced))
                    .foregroundStyle(store.purityError != nil ? AetherTheme.coral : .secondary)
            }

            if !store.aiMatrixResults.isEmpty {
                HStack(spacing: 7) {
                    ForEach(store.aiMatrixResults.prefix(4)) { probe in
                        let dotColor: Color = switch probe.status {
                        case .available: AetherTheme.emerald
                        case .unsupportedRegion: AetherTheme.amber
                        case .blocked, .timeout, .failed: AetherTheme.coral
                        }
                        HStack(spacing: 3) {
                            Circle()
                                .fill(dotColor)
                                .frame(width: 4.5, height: 4.5)
                            Text(probe.name)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.top, 1)
                .onTapGesture { showExitAuditSheet = true }
                .help("单击查看完整 AI 连通性与出口历史")
            }
        }
    }

    // MARK: - Top-Right: Transparent Daily Overseas IP Header

    private var topRightDailyIPHeader: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 6) {
                DelayBadge(delay: store.dailyChannelDelay, isTesting: store.isTestingGroup)
                Text("日常海外")
                    .font(.system(size: 12.5, weight: .semibold))
                BreathingOrb(
                    isActive: store.isConnected && store.isMainWindowVisible && store.proxyMode != .direct,
                    color: AetherTheme.sky,
                    size: 6.5
                )
            }

            if let dailyGroup = store.dailyChannelGroupNode {
                HStack(spacing: 6) {
                    if let colo = store.purityReport?.dailyColo, !colo.isEmpty {
                        Text(colo)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(AetherTheme.sky)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(AetherTheme.skySoft))
                    }
                    Text(store.purityReport?.dailyIP.map { store.formattedIP($0) } ?? "—")
                        .font(.system(size: 21, weight: .bold, design: .monospaced))
                        .textSelection(.enabled)
                }

                Text(store.dailyChannelLeafName)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    ForEach((dailyGroup.all ?? []).prefix(3), id: \.self) { option in
                        let isSel = dailyGroup.now == option
                        Button {
                            Task {
                                await store.selectNode(group: dailyGroup.name, node: option)
                                await store.checkExitPurity(includeMatrix: false, includeClaudeTrace: false)
                            }
                        } label: {
                            Text(shortOptionLabel(option))
                                .font(.system(size: 10, weight: isSel ? .semibold : .medium))
                                .foregroundStyle(isSel ? AetherTheme.sky : .secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .background(
                                    Capsule()
                                        .fill(isSel ? AetherTheme.skySoft : AetherTheme.cardFill)
                                        .overlay(
                                            Capsule().strokeBorder(isSel ? AetherTheme.sky.opacity(0.32) : AetherTheme.hairline, lineWidth: 0.6)
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 1)
            } else {
                Button {
                    Task { await store.applyDualChannelHotReload() }
                } label: {
                    Text("启用双通道")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(AetherTheme.sky)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(AetherTheme.skySoft))
                }
                .buttonStyle(.plain)
                .disabled(store.isDaemonBusy)
            }
        }
    }

    // MARK: - Bottom Minimal Shield & Subscription Bar (Frameless)

    private var bottomShieldAndSubBar: some View {
        HStack(spacing: 6) {
            ShieldCapsule(title: "TUN", active: store.isTunEnabled)
            ShieldCapsule(title: "严格路由", active: store.isStrictRoute)
                .help(store.activeCoreKind == .concord ? "Concord 在 macOS 下由 auto-route 统一接管系统路由" : "TUN 严格路由接管")
            ShieldCapsule(title: "嗅探", active: store.isSnifferEnabled)
            ShieldCapsule(title: "禁IPv6", active: store.isIPv6Blocked)

            Spacer(minLength: 8)

            if let sub = store.selectedSubscription {
                HStack(spacing: 6) {
                    Text("\(sub.name) · \(sub.usageSummary)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if let expiry = sub.expirySummary {
                        let isSoon = (sub.remainingDays ?? 99) <= 7
                        Text(expiry)
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isSoon ? AetherTheme.coral : .secondary)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(isSoon ? AetherTheme.coral.opacity(0.14) : AetherTheme.cardFill))
                    }

                    if !sub.url.isEmpty {
                        Button {
                            Task { await store.updateSubscription(sub) }
                        } label: {
                            HStack(spacing: 3) {
                                if store.isUpdatingSubscription {
                                    ProgressView().controlSize(.mini).scaleEffect(0.65)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .font(.system(size: 9.5, weight: .semibold))
                                }
                                Text("更新")
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .foregroundStyle(AetherTheme.emerald)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(AetherTheme.emeraldSoft))
                        }
                        .buttonStyle(.plain)
                        .disabled(store.isUpdatingSubscription)
                    }
                }
            }
        }
        .padding(.horizontal, 4)
    }

    private func shortOptionLabel(_ name: String) -> String {
        if name.contains("高速直连") { return "高速直连" }
        if name.contains("反重力") || name.contains("家宽") { return "家宽" }
        return name.replacingOccurrences(of: "美国VPS直连-", with: "")
    }
}

// MARK: - Isolated Live Speed HUD on World Map (1Hz updates never invalidate map or overview)

private struct MapSpeedTelemetryOverlay: View {
    @Environment(ProxyStore.self) private var store

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5.5) {
                BreathingOrb(
                    isActive: store.isConnected && store.isMainWindowVisible,
                    color: store.hasPurityAlert ? AetherTheme.amber : AetherTheme.emerald,
                    size: 6
                )
                Text(store.isConnected
                     ? (store.hasPurityAlert ? "出口告警" : (store.proxyMode == .direct ? "直连中" : "已连接"))
                     : "未连接")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(store.hasPurityAlert ? AetherTheme.amber : .secondary)
            }

            Rectangle()
                .fill(AetherTheme.hairline)
                .frame(width: 1, height: 11)

            HStack(spacing: 10) {
                SmoothSpeedText(
                    bytesPerSec: store.currentDown,
                    fontSize: 11.5,
                    weight: .semibold,
                    color: AetherTheme.emerald,
                    prefix: "↓"
                )
                SmoothSpeedText(
                    bytesPerSec: store.currentUp,
                    fontSize: 11.5,
                    weight: .medium,
                    color: AetherTheme.sky,
                    prefix: "↑"
                )
            }

            Rectangle()
                .fill(AetherTheme.hairline)
                .frame(width: 1, height: 11)

            HStack(spacing: 6) {
                Text(String(format: "App %.0fM", store.appMemoryMB))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                if let coreMB = store.coreMemoryMB {
                    Text("·")
                        .font(.system(size: 10))
                        .foregroundStyle(.quaternary)
                    Text(String(format: "%@ %.0fM", store.activeCoreKind.displayName, coreMB))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            .help("实时物理内存占用：Aether 界面进程 / 当前活跃内核进程")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.45))
                .overlay(Capsule().strokeBorder(AetherTheme.specularRim, lineWidth: 0.65))
        )
    }
}

// MARK: - Tactile Overview Toolbar Icon Button

private struct OverviewToolbarIconButton: View {
    let systemName: String
    let tint: Color?
    let isActive: Bool
    let bounceTrigger: Int
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isActive ? (tint ?? .primary) : (isHovered ? .primary : .secondary))
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: bounceTrigger)
                .frame(width: 28, height: 26)
                .background {
                    if isActive, let tint {
                        Capsule()
                            .fill(tint.opacity(0.15))
                            .overlay(Capsule().strokeBorder(tint.opacity(0.28), lineWidth: 0.6))
                    } else if isHovered {
                        Capsule()
                            .fill(Color.primary.opacity(0.065))
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(OverviewTactilePressStyle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .help(helpText)
    }
}

private struct OverviewTactilePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.84 : 1.0)
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

// MARK: - AI Exit History & Anti-Leak Audit Sheet

private struct ExitHistoryAndAuditSheet: View {
    @Environment(ProxyStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("AI 出口历史与防泄露体检")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                    Text("追踪 AI 通道出口变化，一键核查 IPv6 旁路、AI 矩阵与出口一致性")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            Divider()

            if !store.aiMatrixResults.isEmpty {
                AetherFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(store.aiMatrixResults) { probe in
                        let tint: Color = switch probe.status {
                        case .available: AetherTheme.emerald
                        case .unsupportedRegion: AetherTheme.amber
                        case .blocked, .timeout, .failed: AetherTheme.coral
                        }
                        HStack(spacing: 4) {
                            Circle()
                                .fill(tint)
                                .frame(width: 5.5, height: 5.5)
                            Text(probe.name)
                                .font(.system(size: 10.5, weight: .medium))
                            if probe.status == .available, let ms = probe.latencyMs {
                                Text("\(ms) ms")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(probe.detail ?? probe.status.label)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(tint)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(tint.opacity(0.12)))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("防泄露一键体检")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button {
                        Task { await store.closeAIConnections() }
                    } label: {
                        Label("清理 AI 会话", systemImage: "bolt.slash")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!store.isConnected)

                    Button {
                        Task { await store.runLeakAudit() }
                    } label: {
                        HStack(spacing: 5) {
                            if store.isRunningLeakAudit {
                                ProgressView().controlSize(.mini).scaleEffect(0.75)
                            }
                            Text(store.isRunningLeakAudit ? "体检中…" : "开始体检")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AetherTheme.emerald)
                    .controlSize(.small)
                    .disabled(store.isRunningLeakAudit)
                }

                if let audit = store.leakAudit {
                    AetherFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                        auditBadge(
                            title: audit.ipv6Leaked ? "IPv6 泄露" : "IPv6 已阻断",
                            ok: !audit.ipv6Leaked
                        )
                        auditBadge(
                            title: audit.ipConsistent ? "出口一致" : "出口不一致",
                            ok: audit.ipConsistent
                        )
                        auditBadge(
                            title: audit.tunActive ? "TUN 接管" : "非 TUN",
                            ok: audit.tunActive
                        )
                        auditBadge(
                            title: audit.strictRoute ? "严格路由" : "未开严格路由",
                            ok: audit.strictRoute
                        )
                        if let isolated = audit.dualChannelIsolated {
                            auditBadge(
                                title: isolated ? "双通道隔离" : "共用同出口",
                                ok: isolated
                            )
                        }
                        auditBadge(
                            title: audit.insecureTLSNodeCount == 0 ? "TLS 校验安全" : "\(audit.insecureTLSNodeCount) 节点跳过证书",
                            ok: audit.insecureTLSNodeCount == 0
                        )
                    }
                    if let v6 = audit.ipv6Address {
                        Text("检测到可连通的 IPv6 地址：\(store.formattedIP(v6))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(AetherTheme.coral)
                    }
                    if audit.insecureTLSNodeCount > 0 {
                        Text("提示：订阅中存在跳过 TLS 证书验证的节点，可在「规则 → 防护与策略」开启强制校验（自签证书节点除外）。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("点击「开始体检」同步检测 IP 纯净度、Claude 出口一致性、6 项 AI 连通性与真实 IPv6 旁路。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AetherTheme.cardFill))

            HStack {
                Text("近期 AI 出口记录（\(store.exitHistory.count)）")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if !store.exitHistory.isEmpty {
                    Button("清空记录") {
                        store.clearExitHistory()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                }
            }

            if store.exitHistory.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Text("暂无历史记录，完成出口检测后将自动留存")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(store.exitHistory) { item in
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(item.claudeConsistent ? AetherTheme.emerald : AetherTheme.coral)
                                    .frame(width: 6.5, height: 6.5)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(store.formattedIP(item.ip))
                                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                        Text(item.countryCode)
                                            .font(.system(size: 9.5, weight: .bold))
                                            .foregroundStyle(AetherTheme.emerald)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(AetherTheme.emeraldSoft))
                                        if let score = item.fraudScore {
                                            Text("分 \(score)")
                                                .font(.system(size: 9.5, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Text("\(item.nodeName) · \(item.organization)")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(item.timestamp.formatted(date: .abbreviated, time: .shortened))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(AetherTheme.cardFill))
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 520, height: 470)
    }

    private func auditBadge(title: String, ok: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(ok ? AetherTheme.emerald : AetherTheme.coral)
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(ok ? .primary : AetherTheme.coral)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(ok ? AetherTheme.emeraldSoft : AetherTheme.coral.opacity(0.12)))
    }
}
