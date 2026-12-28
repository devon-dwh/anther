import SwiftUI

struct MainWindowView: View {
    @Environment(ProxyStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    let windowCoordinator: MainWindowCoordinator
    @State private var selectedTab: SidebarTab = .overview
    @State private var releaseNotesItem: AppReleaseInfo?
    @Namespace private var dockNS

    var body: some View {
        ZStack(alignment: .bottom) {
            // Quiet luxury ambient backdrop + ultra-subtle Aether prism watermark (0% animation CPU)
            ambientBackdrop

            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Zero-flicker floating macOS Liquid Glass Dock
            FloatingMacOSDock(selectedTab: $selectedTab, dockNS: dockNS)
                .padding(.bottom, 14)
                .zIndex(5)
        }
        .overlay(alignment: .top) {
            MainWindowToastOverlay()
                .padding(.top, 14)
                .zIndex(20)
        }
        .overlay(alignment: .topTrailing) {
            TopUpdateCompactPill(onOpenReleaseNotes: { release in
                releaseNotesItem = release
            })
            .padding(.top, 10)
            .padding(.trailing, 20)
            .zIndex(15)
        }
        .frame(minWidth: 860, minHeight: 620)
        .background(MainWindowAccessor(coordinator: windowCoordinator))
        .onAppear {
            store.activeTab = selectedTab
            store.setMainWindowVisible(true)
            windowCoordinator.fallbackOpenWindow = { openWindow(id: "main") }
        }
        .onDisappear {
            store.setMainWindowVisible(false)
        }
        .onChange(of: selectedTab) { _, newTab in
            store.activeTab = newTab
        }
        .background(ExternalReloadAlertHost())
        .sheet(item: $releaseNotesItem) { release in
            ReleaseNotesModal(release: release, isReady: store.updater.readyRelease?.version == release.version) {
                releaseNotesItem = nil
                if store.updater.readyRelease?.version == release.version {
                    store.updater.applyStagedUpdateAndRestart()
                } else {
                    store.updater.downloadAndStage(release, silent: false)
                }
            } onSkip: {
                releaseNotesItem = nil
                store.updater.skipVersion(release.version)
            }
        }
    }

    private var ambientBackdrop: some View {
        ZStack {
            ActiveVisualEffectBackdrop(material: .underWindowBackground, blendingMode: .behindWindow)
            Color(nsColor: .windowBackgroundColor).opacity(0.42)

            RadialGradient(
                colors: [AetherTheme.emerald.opacity(0.085), .clear],
                center: .topLeading,
                startRadius: 24,
                endRadius: 560
            )
            RadialGradient(
                colors: [AetherTheme.sky.opacity(0.06), .clear],
                center: .bottomTrailing,
                startRadius: 24,
                endRadius: 520
            )

            // Whisper-quiet ambient Aether prism watermark centered with refined depth
            AetherBrandWatermark(size: 380)
                .offset(y: -12)
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var detailContent: some View {
        switch selectedTab {
        case .overview:
            OverviewTabView()
        case .nodes:
            NodesTabView()
        case .connections:
            ConnectionsTabView()
        case .rules:
            RulesTabView()
        case .logs:
            LogsTabView()
        case .engine:
            EngineTabView()
        }
    }
}

// MARK: - Zero-Flicker macOS Floating Liquid Glass Dock (Pure GPU Transforms, Stationary Geometry, 0% Idle CPU)

private struct FloatingMacOSDock: View {
    @Environment(ProxyStore.self) private var store
    @Binding var selectedTab: SidebarTab
    let dockNS: Namespace.ID

    @State private var hoverX: CGFloat? = nil
    @State private var clickPulseTab: SidebarTab? = nil
    @State private var clickPulseCount: Int = 0

    private let tabs = SidebarTab.allCases
    private let slotWidth: CGFloat = 46
    private let slotSpacing: CGFloat = 6
    private let horizontalInset: CGFloat = 16
    private let influenceRadius: CGFloat = 94

    private func slotCenterX(for index: Int) -> CGFloat {
        horizontalInset + CGFloat(index) * (slotWidth + slotSpacing) + slotWidth * 0.5
    }

    private func waveStrength(for index: Int) -> CGFloat {
        guard let hx = hoverX else { return 0 }
        let dist = abs(hx - slotCenterX(for: index))
        guard dist < influenceRadius else { return 0 }
        let t = 1.0 - (dist / influenceRadius)
        return 0.5 * (1.0 - cos(.pi * t))
    }

    /// Pure GPU horizontal neighbor parting (zero layout width mutation -> zero feedback flicker!)
    private func horizontalSpread(for index: Int) -> CGFloat {
        guard let hx = hoverX else { return 0 }
        let dx = slotCenterX(for: index) - hx
        let dist = abs(dx)
        guard dist > 1, dist < influenceRadius else { return 0 }
        let normalized = dist / influenceRadius
        let sign: CGFloat = dx > 0 ? 1 : -1
        return sign * 6.5 * sin(.pi * normalized)
    }

    private var hoveredIndex: Int? {
        guard let hx = hoverX else { return nil }
        var bestIdx: Int?
        var bestDist: CGFloat = .greatestFiniteMagnitude
        for i in tabs.indices {
            let d = abs(hx - slotCenterX(for: i))
            if d < bestDist && d < (slotWidth + slotSpacing) * 0.58 {
                bestDist = d
                bestIdx = i
            }
        }
        return bestIdx
    }

    var body: some View {
        let activeHoverIdx = hoveredIndex

        HStack(spacing: slotSpacing) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                let isSelected = (selectedTab == tab)
                let wave = waveStrength(for: index)
                let scale = 1.0 + 0.30 * wave
                let lift = 9.0 * wave
                let spreadX = horizontalSpread(for: index)

                Button {
                    clickPulseTab = tab
                    clickPulseCount += 1
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.78)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 4) {
                        ZStack(alignment: .topTrailing) {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(
                                    isSelected
                                        ? AnyShapeStyle(
                                            LinearGradient(
                                                colors: [
                                                    AetherTheme.emerald.opacity(0.22),
                                                    AetherTheme.emerald.opacity(0.09)
                                                ],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                        : AnyShapeStyle(
                                            Color(nsColor: .controlBackgroundColor)
                                                .opacity(0.42 + 0.42 * Double(wave))
                                        )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(
                                            isSelected
                                                ? LinearGradient(
                                                    colors: [AetherTheme.emerald.opacity(0.55), AetherTheme.emerald.opacity(0.18)],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                                : AetherTheme.specularRim,
                                            lineWidth: isSelected ? 1.0 : 0.7
                                        )
                                )
                                .shadow(
                                    color: isSelected
                                        ? AetherTheme.emerald.opacity(0.18)
                                        : Color.black.opacity(0.04 + 0.08 * Double(wave)),
                                    radius: isSelected ? 6 : (2.5 + 5 * wave),
                                    y: isSelected ? 2 : (1 + 2.5 * wave)
                                )
                                .frame(width: 38, height: 38)
                                .overlay {
                                    Image(systemName: tab.icon)
                                        .font(.system(size: 16, weight: isSelected ? .semibold : .medium))
                                        .foregroundStyle(
                                            isSelected
                                                ? AetherTheme.emerald
                                                : Color.primary.opacity(0.46 + 0.42 * Double(wave))
                                        )
                                        .symbolEffect(.bounce, value: clickPulseTab == tab ? clickPulseCount : 0)
                                }

                            DockTabBadge(tab: tab, isSelected: isSelected)
                                .offset(x: 4, y: -4)
                        }
                        .scaleEffect(scale, anchor: .bottom)
                        .offset(x: spreadX, y: -lift)

                        // Genuine macOS Dock active indicator dot sliding smoothly via matchedGeometryEffect
                        ZStack {
                            Circle()
                                .fill(Color.clear)
                                .frame(width: 4.5, height: 4.5)
                            if isSelected {
                                Circle()
                                    .fill(AetherTheme.emerald)
                                    .frame(width: 4.5, height: 4.5)
                                    .shadow(color: AetherTheme.emerald.opacity(0.65), radius: 3)
                                    .matchedGeometryEffect(id: "dock_active_dot", in: dockNS)
                            }
                        }
                    }
                    .frame(width: slotWidth, height: 48, alignment: .bottom)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DockItemPressStyle())
            }
        }
        .padding(.horizontal, horizontalInset)
        .padding(.top, 7)
        .padding(.bottom, 5)
        .aetherGlassControl(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
        .shadow(color: Color.black.opacity(0.11), radius: 18, y: 6)
        // Single persistent floating tooltip pill that glides smoothly above the hovered icon (never flickers!)
        .overlay(alignment: .topLeading) {
            let displayIdx = activeHoverIdx ?? 0
            let labelX = slotCenterX(for: displayIdx)
            Text(tabs[displayIdx].rawValue)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
                .fixedSize()
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .aetherGlassControl(in: Capsule(), interactive: false)
                .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
                .position(x: labelX, y: -26)
                .opacity(activeHoverIdx != nil ? 1 : 0)
                .scaleEffect(activeHoverIdx != nil ? 1.0 : 0.90)
                .allowsHitTesting(false)
                .animation(.interactiveSpring(response: 0.22, dampingFraction: 0.84), value: activeHoverIdx)
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                withAnimation(.interactiveSpring(response: 0.20, dampingFraction: 0.82)) {
                    hoverX = location.x
                }
            case .ended:
                withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                    hoverX = nil
                }
            }
        }
    }
}

private struct DockItemPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.91 : 1.0, anchor: .bottom)
            .animation(.spring(response: 0.18, dampingFraction: 0.65), value: configuration.isPressed)
    }
}

private struct DockTabBadge: View {
    @Environment(ProxyStore.self) private var store
    let tab: SidebarTab
    let isSelected: Bool

    var body: some View {
        if tab == .connections && !store.connections.isEmpty {
            Text(store.connections.count > 99 ? "99+" : "\(store.connections.count)")
                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .padding(.horizontal, 4.5)
                .padding(.vertical, 1)
                .background(Capsule().fill(AetherTheme.sky))
                .shadow(color: AetherTheme.sky.opacity(0.35), radius: 2, y: 1)
        } else if tab == .rules && store.hasPendingRuleChanges {
            Circle()
                .fill(AetherTheme.amber)
                .frame(width: 7.5, height: 7.5)
                .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1))
        } else if tab == .logs && isSelected && !store.isLogsPaused {
            Circle()
                .fill(AetherTheme.emerald)
                .frame(width: 7, height: 7)
                .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1))
        }
    }
}

// MARK: - Isolated Subviews (Prevent 1Hz telemetry from invalidating MainWindowView & active detail tabs)

private struct MainWindowToastOverlay: View {
    @Environment(ProxyStore.self) private var store

    var body: some View {
        if let toast = store.activeToast {
            AetherToastBanner(toast: toast) {
                withAnimation(AetherTheme.springSnappy) {
                    store.activeToast = nil
                }
            }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

private struct ExternalReloadAlertHost: View {
    @Environment(ProxyStore.self) private var store

    var body: some View {
        Color.clear
            .alert(
                "确认覆写外部内核配置？",
                isPresented: Binding(
                    get: { store.pendingExternalReloadConfirmation },
                    set: { if !$0 { store.cancelExternalDualChannelHotReload() } }
                )
            ) {
                Button("取消", role: .cancel) {
                    store.cancelExternalDualChannelHotReload()
                }
                Button("备份并应用双通道", role: .destructive) {
                    Task { await store.confirmExternalDualChannelHotReload() }
                }
            } message: {
                Text("当前连接的是外部内核（\(store.endpointLabel)）。应用双通道配置将覆写其运行态规则与代理组，并重置现有代理连接（直连会话将保留）。建议改用「独立 TUN 服务」以免影响原客户端配置。")
            }
    }
}

private struct TopUpdateCompactPill: View {
    @Environment(ProxyStore.self) private var store
    let onOpenReleaseNotes: (AppReleaseInfo) -> Void

    var body: some View {
        switch store.updater.status {
        case .readyToRestart(let release):
            HStack(spacing: 6) {
                Button {
                    onOpenReleaseNotes(release)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(AetherTheme.emerald)
                        Text("v\(release.version)")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    }
                }
                .buttonStyle(.plain)
                .help("查看更新日志")

                Button("重启更新") {
                    store.updater.applyStagedUpdateAndRestart()
                }
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7.5)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(AetherTheme.emerald))
                .buttonStyle(.plain)
            }
            .padding(.leading, 9)
            .padding(.trailing, 4)
            .padding(.vertical, 3.5)
            .aetherGlassControl(in: Capsule(), tint: AetherTheme.emerald, interactive: false)

        case .available(let release):
            Button {
                onOpenReleaseNotes(release)
            } label: {
                HStack(spacing: 4.5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10))
                        .foregroundStyle(AetherTheme.sky)
                    Text("新版本 v\(release.version)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AetherTheme.sky)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .aetherGlassControl(in: Capsule(), tint: AetherTheme.sky, interactive: true)
            }
            .buttonStyle(.plain)

        case .downloading(let version, let progress):
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini).scaleEffect(0.65)
                Text("下载 v\(version) \(Int(progress * 100))%")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .aetherGlassControl(in: Capsule(), interactive: false)

        case .verifying(let version):
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini).scaleEffect(0.65)
                Text("校验 v\(version)…")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .aetherGlassControl(in: Capsule(), interactive: false)

        default:
            EmptyView()
        }
    }
}

private struct ReleaseNotesModal: View {
    @Environment(\.dismiss) private var dismiss
    let release: AppReleaseInfo
    let isReady: Bool
    let onPrimaryAction: () -> Void
    let onSkip: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Aether v\(release.version)")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                    Text(isReady ? "已完成 SHA-256 与签名校验，随时可重启替换" : "来自 GitHub Releases")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            Divider()

            ScrollView {
                Text(release.releaseNotes.isEmpty ? "包含稳定性修复与体验优化。" : release.releaseNotes)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }

            HStack {
                Button("忽略此版本", action: onSkip)
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("打开发布页") {
                    NSWorkspace.shared.open(release.htmlURL)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button(isReady ? "重启并更新" : "下载更新", action: onPrimaryAction)
                    .buttonStyle(.borderedProminent)
                    .tint(AetherTheme.emerald)
                    .controlSize(.small)
            }
        }
        .padding(20)
        .frame(width: 440, height: 340)
    }
}
