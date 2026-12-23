import SwiftUI

struct MainWindowView: View {
    @Environment(ProxyStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    let windowCoordinator: MainWindowCoordinator
    @State private var selectedTab: SidebarTab = .overview
    @State private var releaseNotesItem: AppReleaseInfo?
    @Namespace private var navNS

    var body: some View {
        ZStack(alignment: .bottom) {
            // Subtle static ambient backdrop so Apple Liquid Glass refracts with quiet depth (0% animation CPU)
            ambientBackdrop

            HStack(spacing: 12) {
                floatingLiquidSidebar
                    .padding(.vertical, 12)
                    .padding(.leading, 12)

                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let toast = store.activeToast {
                AetherToastBanner(toast: toast) {
                    withAnimation(AetherTheme.springSnappy) {
                        store.activeToast = nil
                    }
                }
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(10)
            }
        }
        .frame(minWidth: 920, minHeight: 620)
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

    @ViewBuilder
    private var sidebarUpdateCard: some View {
        switch store.updater.status {
        case .readyToRestart(let release):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(AetherTheme.emerald)
                    Text("v\(release.version) 已就绪")
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    Button {
                        releaseNotesItem = release
                    } label: {
                        Image(systemName: "doc.text")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("查看更新日志")
                }
                Button {
                    store.updater.applyStagedUpdateAndRestart()
                } label: {
                    Text("重启并更新")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(AetherTheme.emerald))
                }
                .buttonStyle(.plain)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AetherTheme.emeraldSoft)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AetherTheme.emerald.opacity(0.35), lineWidth: 0.7))
            )

        case .available(let release):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11))
                        .foregroundStyle(AetherTheme.sky)
                    Text("新版本 v\(release.version)")
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    Button {
                        releaseNotesItem = release
                    } label: {
                        Image(systemName: "doc.text")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    store.updater.downloadAndStage(release, silent: false)
                } label: {
                    Text("下载更新")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(AetherTheme.sky))
                }
                .buttonStyle(.plain)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AetherTheme.skySoft)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AetherTheme.sky.opacity(0.35), lineWidth: 0.7))
            )

        case .downloading(let version, let progress):
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("下载 v\(version)")
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                    Text("\(Int(progress * 100))%")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(AetherTheme.emerald)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AetherTheme.cardFill))

        case .verifying(let version):
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini).scaleEffect(0.75)
                Text("校验 v\(version) 签名…")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AetherTheme.cardFill))

        default:
            EmptyView()
        }
    }

    private var ambientBackdrop: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            RadialGradient(
                colors: [AetherTheme.emerald.opacity(0.09), .clear],
                center: .topLeading,
                startRadius: 20,
                endRadius: 520
            )
            RadialGradient(
                colors: [AetherTheme.sky.opacity(0.06), .clear],
                center: .bottomTrailing,
                startRadius: 20,
                endRadius: 480
            )
        }
        .ignoresSafeArea()
    }

    // MARK: - Apple macOS Tahoe/27 Floating Liquid Glass Sidebar

    private var floatingLiquidSidebar: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Brand header (respects hidden-titlebar traffic lights clearance)
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [AetherTheme.emerald, Color(red: 0.04, green: 0.52, blue: 0.42)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 34, height: 34)
                        .shadow(color: AetherTheme.emerald.opacity(0.28), radius: 6, y: 2)
                    Image(systemName: "wind")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("Aether")
                        .font(.system(size: 15.5, weight: .bold, design: .rounded))
                    Text(store.isUsingAetherDaemon ? "TUN" : (store.isUsingStandaloneEngine ? "Standalone" : "Proxy"))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(store.isUsingAetherDaemon ? AetherTheme.emerald : .secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 26)

            // Floating Liquid Glass Navigation Pills
            AetherGlassContainer(spacing: 6) {
                VStack(spacing: 4) {
                    ForEach(SidebarTab.allCases) { tab in
                        let isSelected = selectedTab == tab
                        Button {
                            withAnimation(AetherTheme.springSnappy) {
                                selectedTab = tab
                            }
                        } label: {
                            HStack(spacing: 9) {
                                Image(systemName: tab.icon)
                                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? AetherTheme.emerald : Color.secondary)
                                    .frame(width: 18)
                                Text(tab.rawValue)
                                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                Spacer()
                                if tab == .connections && !store.connections.isEmpty {
                                    Text("\(store.connections.count)")
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6.5)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(AetherTheme.cardFill))
                                } else if tab == .rules && store.hasPendingRuleChanges {
                                    Circle()
                                        .fill(AetherTheme.amber)
                                        .frame(width: 6.5, height: 6.5)
                                } else if tab == .logs && selectedTab == .logs && !store.isLogsPaused {
                                    Circle()
                                        .fill(AetherTheme.emerald)
                                        .frame(width: 6, height: 6)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.88))
                                        .shadow(color: .black.opacity(0.06), radius: 4, y: 1)
                                        .overlay(Capsule().strokeBorder(AetherTheme.specularRim, lineWidth: 0.7))
                                        .matchedGeometryEffect(id: "sidebar_sel", in: navNS)
                                }
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer()

            sidebarUpdateCard

            // Mini bottom speed & efficiency capsule
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    BreathingOrb(
                        isActive: store.isConnected && store.isMainWindowVisible,
                        color: store.hasPurityAlert ? AetherTheme.amber : AetherTheme.emerald,
                        size: 7
                    )
                    Text(store.isConnected ? (store.hasPurityAlert ? "出口告警" : (store.proxyMode == .direct ? "直连中" : "已连接")) : "未连接")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(store.hasPurityAlert ? AetherTheme.amber : .primary)
                    Spacer()
                    Text(String(format: "%.0f MB", store.appMemoryMB))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                HStack {
                    SmoothSpeedText(
                        bytesPerSec: store.currentDown,
                        fontSize: 10.5,
                        weight: .regular,
                        color: AetherTheme.emerald,
                        prefix: "↓"
                    )
                    Spacer()
                    SmoothSpeedText(
                        bytesPerSec: store.currentUp,
                        fontSize: 10.5,
                        weight: .regular,
                        color: AetherTheme.sky,
                        prefix: "↑"
                    )
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(AetherTheme.specularRim, lineWidth: 0.65)
                    )
            )
        }
        .padding(12)
        .frame(width: 214)
        .aetherGlassPanel(cornerRadius: 20)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch selectedTab {
        case .overview:
            OverviewTabView()
                .transition(.opacity)
        case .nodes:
            NodesTabView()
                .transition(.opacity)
        case .connections:
            ConnectionsTabView()
                .transition(.opacity)
        case .rules:
            RulesTabView()
                .transition(.opacity)
        case .logs:
            LogsTabView()
                .transition(.opacity)
        case .engine:
            EngineTabView()
                .transition(.opacity)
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
