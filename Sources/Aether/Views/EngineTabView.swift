import SwiftUI

struct EngineTabView: View {
    @Environment(ProxyStore.self) private var store
    @State private var newName = ""
    @State private var newURL = ""
    @State private var isAdding = false
    @State private var addError: String?
    @State private var showPrivacySheet = false
    @State private var showConfigSheet = false
    @State private var sanitizedYAMLText = ""

    // Custom HTTP attach inline state
    @State private var showCustomHTTP = false
    @State private var customHost = "127.0.0.1"
    @State private var customPort = "9090"
    @State private var customSecret = ""

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 14) {
                HStack {
                    Text("内核与订阅")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Spacer()
                    AetherGlassContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            Button {
                                sanitizedYAMLText = store.loadSanitizedRuntimeYAML()
                                showConfigSheet = true
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "doc.plaintext")
                                        .font(.system(size: 11))
                                    Text("生效配置")
                                        .font(.system(size: 11.5, weight: .medium))
                                }
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .aetherGlassControl(in: Capsule(), interactive: true)
                            }
                            .buttonStyle(.plain)
                            .help("查看自动脱敏后的运行态 config.yaml")

                            Button {
                                let report = store.buildSanitizedDiagnosticsReport()
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(report, forType: .string)
                                store.showToast("已复制脱敏诊断报告到剪贴板")
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "stethoscope")
                                        .font(.system(size: 11))
                                    Text("诊断报告")
                                        .font(.system(size: 11.5, weight: .medium))
                                }
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .aetherGlassControl(in: Capsule(), interactive: true)
                            }
                            .buttonStyle(.plain)
                            .help("复制脱敏诊断信息用于排查问题")

                            Button {
                                showPrivacySheet = true
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "doc.text")
                                        .font(.system(size: 11))
                                    Text("隐私与协议")
                                        .font(.system(size: 11.5, weight: .medium))
                                }
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .aetherGlassControl(in: Capsule(), interactive: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                independentTunDaemonCard
                subscriptionManagementCard
                preferencesCard
                appUpdateCard
            }
            .padding(.top, 30)
            .padding(.horizontal, 24)
            .padding(.bottom, 92)
        }
        .sheet(isPresented: $showPrivacySheet) {
            PrivacyAndTermsSheet()
        }
        .sheet(isPresented: $showConfigSheet) {
            SanitizedConfigViewerSheet(yamlText: sanitizedYAMLText)
        }
        .onAppear {
            if store.isConnected && store.ruleProviders.isEmpty {
                Task { await store.refreshRuleProviders() }
            }
        }
    }

    // MARK: - Independent TUN & Engine Mode Card

    private var independentTunDaemonCard: some View {
        AetherCard(padding: 16, cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text("独立 TUN 服务")
                                .font(.system(size: 14.5, weight: .semibold))
                            Text(store.isUsingAetherDaemon ? "运行中" : (store.isDaemonInstalled ? "已安装" : "未安装"))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(store.isUsingAetherDaemon ? AetherTheme.emerald : .secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(store.isUsingAetherDaemon ? AetherTheme.emeraldSoft : AetherTheme.cardFill))
                        }
                        Text(store.endpointLabel)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    Button {
                        Task { await store.connectInitial() }
                    } label: {
                        Label("自动发现", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(AetherTheme.cardFill))
                    }
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(AetherTheme.springSnappy) {
                            showCustomHTTP.toggle()
                        }
                    } label: {
                        Label("外部 API", systemImage: "network")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(showCustomHTTP ? AetherTheme.sky : .secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(showCustomHTTP ? AetherTheme.skySoft : AetherTheme.cardFill))
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 8) {
                    Button {
                        Task { await store.installIndependentTunDaemon() }
                    } label: {
                        HStack(spacing: 5) {
                            if store.isDaemonBusy {
                                ProgressView().controlSize(.mini)
                            }
                            Text(store.isUsingAetherDaemon ? "重载并重启服务" : "安装独立 TUN 服务")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7.5)
                        .background(Capsule().fill(AetherTheme.emerald))
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isDaemonBusy)

                    Button {
                        Task { await store.applyDualChannelHotReload() }
                    } label: {
                        Text("热重载配置")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7.5)
                            .background(Capsule().fill(AetherTheme.cardFill))
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isDaemonBusy || !store.isConnected)

                    Button {
                        Task { await store.updateAllRuleProviders() }
                    } label: {
                        HStack(spacing: 4) {
                            if store.isUpdatingRuleProviders {
                                ProgressView().controlSize(.mini).scaleEffect(0.75)
                            }
                            Text(store.ruleProviders.isEmpty ? "更新规则集" : "更新规则集(\(store.ruleProviders.count))")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7.5)
                        .background(Capsule().fill(AetherTheme.cardFill))
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isUpdatingRuleProviders || !store.isConnected)

                    if store.isUsingStandaloneEngine {
                        Button {
                            store.stopStandalone()
                        } label: {
                            Text("停止系统代理内核")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(AetherTheme.amber)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7.5)
                                .background(Capsule().fill(AetherTheme.amber.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                    } else if !store.isUsingAetherDaemon {
                        Button {
                            Task {
                                if let profile = store.selectedSubscription {
                                    await store.startStandalone(profile: profile)
                                } else {
                                    await store.switchEngineMode(.standalone)
                                }
                            }
                        } label: {
                            Text("免密系统代理启动")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(AetherTheme.sky)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7.5)
                                .background(Capsule().fill(AetherTheme.skySoft))
                        }
                        .buttonStyle(.plain)
                        .disabled(store.isDaemonBusy)
                    }

                    if store.isDaemonInstalled {
                        Button {
                            Task { await store.uninstallTunDaemon() }
                        } label: {
                            Text("卸载")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(AetherTheme.coral)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7.5)
                                .background(Capsule().fill(AetherTheme.coral.opacity(0.12)))
                        }
                        .buttonStyle(.plain)
                        .disabled(store.isDaemonBusy)
                    }
                }

                if showCustomHTTP {
                    HStack(spacing: 8) {
                        TextField("Host", text: $customHost)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 120)
                        TextField("Port", text: $customPort)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 72)
                        SecureField("Secret（可选）", text: $customSecret)
                            .textFieldStyle(.roundedBorder)
                        Button("接入") {
                            Task {
                                await store.connectCustomHTTP(
                                    host: customHost,
                                    port: Int(customPort) ?? 9090,
                                    secret: customSecret.isEmpty ? nil : customSecret
                                )
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AetherTheme.sky)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if let feedback = store.daemonFeedback {
                    Text(feedback)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(feedback.contains("失败") || feedback.contains("取消") ? AetherTheme.coral : AetherTheme.emerald)
                }
            }
        }
    }

    // MARK: - System Preferences & Privacy Guard

    private var preferencesCard: some View {
        AetherCard(padding: 16, cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 11) {
                preferenceToggleRow(
                    title: "开机自动启动",
                    subtitle: "原生 macOS 登录项，后台近 0% CPU",
                    binding: Binding(
                        get: { store.launchAtLoginEnabled },
                        set: { store.setLaunchAtLogin($0) }
                    )
                )

                Divider().opacity(0.35)

                preferenceToggleRow(
                    title: "AI 出口飘移守护",
                    subtitle: "唤醒或切换节点后自动检测 IP 变化与一致性告警",
                    binding: Binding(
                        get: { store.ipDriftGuardEnabled },
                        set: { store.ipDriftGuardEnabled = $0 }
                    )
                )

                Divider().opacity(0.35)

                preferenceToggleRow(
                    title: "IP 打码隐私显示",
                    subtitle: "隐藏概览、菜单栏与连接中的真实 IP（如 206.•••.•••.179），支持 ⌘⇧H 快捷切换",
                    binding: Binding(
                        get: { store.maskIPAddresses },
                        set: { newVal in
                            withAnimation(AetherTheme.springSnappy) {
                                store.maskIPAddresses = newVal
                            }
                        }
                    )
                )

                Divider().opacity(0.35)

                preferenceToggleRow(
                    title: "菜单栏显示实时网速",
                    subtitle: "默认关闭以保持后台 0% 唤醒；开启后在顶部状态栏图标旁显示实时峰值速率",
                    binding: Binding(
                        get: { store.showMenuBarSpeed },
                        set: { store.showMenuBarSpeed = $0 }
                    )
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func preferenceToggleRow(title: String, subtitle: String, binding: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Toggle("", isOn: binding)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Native Auto Update Card

    private var appUpdateCard: some View {
        AetherCard(padding: 16, cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 7) {
                            Text("应用自动升级")
                                .font(.system(size: 14, weight: .semibold))
                            Text("v\(store.updater.currentVersion)")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(AetherTheme.emerald)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(AetherTheme.emeraldSoft))
                        }
                        Text(updateStatusSubtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 12)

                    HStack(spacing: 6) {
                        Text("自动检查")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Toggle("", isOn: Binding(
                            get: { store.updater.autoCheckEnabled },
                            set: { store.updater.autoCheckEnabled = $0 }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }

                    updateActionButton
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if case .downloading(_, let progress) = store.updater.status {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .tint(AetherTheme.emerald)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var updateStatusSubtitle: String {
        switch store.updater.status {
        case .idle:
            return "GitHub Releases + SHA-256 校验 + 原子替换重启"
        case .checking:
            return "正在检查最新版本…"
        case .upToDate:
            return "当前已是最新版本"
        case .available(let release):
            return "发现新版本 v\(release.version)"
        case .downloading(let version, let progress):
            return "正在后台下载 v\(version)（\(Int(progress * 100))%）…"
        case .verifying(let version):
            return "正在校验 v\(version) SHA-256 与代码签名…"
        case .readyToRestart(let release):
            return "v\(release.version) 校验通过，点击重启即可完成无感升级"
        case .installing(let version):
            return "正在替换并重启到 v\(version)…"
        case .failed(let msg):
            return msg
        }
    }

    @ViewBuilder
    private var updateActionButton: some View {
        switch store.updater.status {
        case .readyToRestart:
            Button("重启更新") {
                store.updater.applyStagedUpdateAndRestart()
            }
            .buttonStyle(.borderedProminent)
            .tint(AetherTheme.emerald)
            .controlSize(.small)

        case .available(let release):
            Button(store.updater.canSelfReplaceCurrentBundle ? "下载 v\(release.version)" : "前往 GitHub") {
                if store.updater.canSelfReplaceCurrentBundle {
                    store.updater.downloadAndStage(release, silent: false)
                } else {
                    NSWorkspace.shared.open(release.htmlURL)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(AetherTheme.sky)
            .controlSize(.small)

        case .checking, .downloading, .verifying, .installing:
            ProgressView()
                .controlSize(.small)

        default:
            Button("检查更新") {
                store.updater.checkForUpdates(userInitiated: true)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    // MARK: - Subscriptions Card

    private var subscriptionManagementCard: some View {
        AetherCard(padding: 16, cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("订阅")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    HStack(spacing: 6) {
                        Text("自动更新")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Picker("", selection: Binding(
                            get: { store.subscriptionAutoUpdate },
                            set: { store.subscriptionAutoUpdate = $0 }
                        )) {
                            ForEach(SubscriptionAutoUpdateInterval.allCases) { opt in
                                Text(opt.label).tag(opt)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 96)
                    }
                    if store.locateSourceSubscriptionPath() != nil && store.subscriptions.isEmpty {
                        Text("已发现本机订阅")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(AetherTheme.emerald)
                    }
                }

                HStack(spacing: 8) {
                    TextField("名称", text: $newName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 110)
                    TextField("订阅 URL", text: $newURL)
                        .textFieldStyle(.roundedBorder)
                    Button(isAdding ? "添加中…" : "添加") {
                        Task {
                            isAdding = true
                            addError = nil
                            defer { isAdding = false }
                            do {
                                try await store.addSubscription(name: newName, url: newURL)
                                newName = ""
                                newURL = ""
                            } catch {
                                addError = error.localizedDescription
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AetherTheme.emerald)
                    .disabled(newURL.trimmingCharacters(in: .whitespaces).isEmpty || isAdding)
                }

                if let addError {
                    Text(addError)
                        .font(.system(size: 11.5))
                        .foregroundStyle(AetherTheme.coral)
                }

                ForEach(store.subscriptions) { profile in
                    let isSel = store.selectedSubscription?.id == profile.id
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Button {
                                store.selectedSubscriptionID = profile.id
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: isSel ? "largecircle.fill.circle" : "circle")
                                        .foregroundStyle(isSel ? AetherTheme.emerald : .secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 8) {
                                            Text(profile.name)
                                                .font(.system(size: 13, weight: .semibold))
                                            Text(profile.usageSummary)
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(AetherTheme.emerald)
                                            if let expiry = profile.expirySummary {
                                                let soon = (profile.remainingDays ?? 99) <= 7
                                                Text(expiry)
                                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                                    .foregroundStyle(soon ? AetherTheme.coral : .secondary)
                                                    .padding(.horizontal, 5.5)
                                                    .padding(.vertical, 1.5)
                                                    .background(Capsule().fill(soon ? AetherTheme.coral.opacity(0.14) : AetherTheme.cardFill))
                                            }
                                        }
                                        if let updated = profile.updatedAt {
                                            Text("更新于 \(updated.formatted(date: .abbreviated, time: .shortened))")
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if !profile.url.isEmpty {
                                Button {
                                    Task { await store.updateSubscription(profile) }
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

                            Button(role: .destructive) {
                                store.deleteSubscription(profile)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }

                        if let ratio = profile.usageRatio {
                            let barColor = ratio > 0.95 ? AetherTheme.coral : (ratio > 0.80 ? AetherTheme.amber : AetherTheme.emerald)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(AetherTheme.cardFill)
                                    Capsule()
                                        .fill(barColor)
                                        .frame(width: max(4, geo.size.width * ratio))
                                }
                            }
                            .frame(height: 4)
                        }
                    }
                    .padding(11)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(isSel ? AetherTheme.emeraldSoft.opacity(0.6) : AetherTheme.cardFill))
                }
            }
        }
    }
}

// MARK: - Sanitized Runtime YAML Viewer Sheet

private struct SanitizedConfigViewerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let yamlText: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("当前生效配置（已自动脱敏）")
                        .font(.system(size: 15.5, weight: .bold, design: .rounded))
                    Text("已隐藏节点密码、UUID、密钥与订阅链接")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("复制") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(yamlText, forType: .string)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("关闭") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(AetherTheme.emerald)
                    .controlSize(.small)
            }

            Divider()

            ScrollView([.vertical, .horizontal]) {
                Text(yamlText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(AetherTheme.cardFill))
        }
        .padding(18)
        .frame(width: 640, height: 480)
    }
}

// MARK: - Privacy & Service Transparency Modal

private struct PrivacyAndTermsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("隐私与服务说明")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    section(
                        "本地运行与零数据上传",
                        "Aether 为纯本地运行的 macOS 客户端，不收集、不上传任何浏览记录、订阅链接或个人隐私数据。所有配置文件与规则集均保存在本机应用目录中，守护服务配置以 600 权限保护。"
                    )
                    section(
                        "开源内核与权限范围",
                        "底层网络转发基于开源 Mihomo 内核（GPL-3.0，内置于 Aether.app/Contents/Helpers/mihomo）。启用独立 TUN 时，系统会通过标准 macOS LaunchDaemon（/Library/LaunchDaemons/com.jisoo.aether.daemon.plist）仅安装内置内核并以 SAFE_PATHS 限制其读写边界。控制套接字目录（/var/run/aether）权限 0700、套接字权限 0600 仅限当前登录用户访问，不开放任何公网控制端口。"
                    )
                    section(
                        "双通道分流机制",
                        "反重力（Antigravity）及相关 AI 工具（Claude、Codex、ChatGPT、Gemini 的桌面端、CLI 与网页端及 Google 认证域名）默认采用 fallback 故障转移锁定经由美国家宽渠道转发（防跳 IP 风控）；其他海外流量经由日常规则通道转发；中国大陆域名、IP 与局域网流量直连，并默认阻断 IPv6 旁路与海外 UDP 443（QUIC）。"
                    )
                    section(
                        "节能与休眠策略",
                        "当主窗口与菜单栏小窗全部关闭、最小化或被其他窗口完全遮挡时，Aether 会自动停止实时流量流、日志流、核心动画与连接轮询，后台不产生定时唤醒；系统休眠与唤醒时自动挂起与恢复连接。随时可在「内核与订阅」页面一键卸载守护服务，不留系统残留。"
                    )
                    section(
                        "透明自动升级",
                        "若开启自动检查更新，Aether 仅定期访问 GitHub Releases API 查询版本号，不上传任何设备标识或使用数据。所有更新包均强制经过 HTTPS 仓库白名单、SHA-256 完整性与非空代码签名 Team ID 强一致校验（Ad-hoc 构建不执行原地替换），替换失败自动回滚。"
                    )
                }
                .padding(.vertical, 4)
            }
        }
        .padding(20)
        .frame(width: 480, height: 390)
    }

    private func section(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(body)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineSpacing(3.5)
        }
    }
}
