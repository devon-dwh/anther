import SwiftUI

struct EngineTabView: View {
    @Environment(ProxyStore.self) private var store
    @State private var newName = ""
    @State private var newURL = ""
    @State private var isAdding = false
    @State private var addError: String?
    @State private var showPrivacySheet = false

    // Custom HTTP attach popover / inline state
    @State private var showCustomHTTP = false
    @State private var customHost = "127.0.0.1"
    @State private var customPort = "9090"
    @State private var customSecret = ""

    // Custom AI rule input
    @State private var ruleMatchType: CustomRuleMatchType = .domainSuffix
    @State private var ruleValue = ""
    @State private var ruleTarget: CustomRuleTarget = .ai

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 14) {
                HStack {
                    Text("内核与订阅")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Spacer()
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
                        .padding(.vertical, 5)
                        .background(Capsule().fill(AetherTheme.cardFill))
                    }
                    .buttonStyle(.plain)
                }

                independentTunDaemonCard
                subscriptionManagementCard
                customRulesCard
                preferencesCard
                appUpdateCard
            }
            .padding(.top, 20)
            .padding(.trailing, 20)
            .padding(.bottom, 22)
            .padding(.leading, 8)
        }
        .sheet(isPresented: $showPrivacySheet) {
            PrivacyAndTermsSheet()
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

    // MARK: - System Preferences & AI Guard

    private var preferencesCard: some View {
        AetherCard(padding: 16, cornerRadius: 18) {
            HStack(spacing: 18) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("开机自动启动")
                            .font(.system(size: 13, weight: .medium))
                        Text("原生 macOS 登录项，后台近 0% CPU")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(
                        get: { store.launchAtLoginEnabled },
                        set: { store.setLaunchAtLogin($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Divider().frame(height: 30).opacity(0.4)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AI 出口飘移守护")
                            .font(.system(size: 13, weight: .medium))
                        Text("唤醒或切换后自动检测 IP 变化与一致性告警")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(
                        get: { store.ipDriftGuardEnabled },
                        set: { store.ipDriftGuardEnabled = $0 }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
            Button("下载 v\(release.version)") {
                store.updater.downloadAndStage(release, silent: false)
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

    // MARK: - Custom AI Routing Rules Card

    private var customRulesCard: some View {
        AetherCard(padding: 16, cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text("自定义分流规则")
                        .font(.system(size: 14, weight: .semibold))
                    Text("\(store.customRules.count)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(AetherTheme.cardFill))
                    Spacer()
                    Text("高优先级生效 · 支持连接页右键快速添加")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }

                HStack(spacing: 8) {
                    Picker("", selection: $ruleMatchType) {
                        ForEach(CustomRuleMatchType.allCases) { t in
                            Text(t.label).tag(t)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 78)

                    TextField(ruleMatchType == .domainSuffix ? "例如 api.example.com" : "例如 Cursor", text: $ruleValue)
                        .textFieldStyle(.roundedBorder)

                    Picker("", selection: $ruleTarget) {
                        ForEach(CustomRuleTarget.allCases) { target in
                            Text(target.label).tag(target)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 106)

                    Button("添加并应用") {
                        let v = ruleValue
                        ruleValue = ""
                        Task {
                            await store.addCustomRule(matchType: ruleMatchType, value: v, target: ruleTarget, applyImmediately: true)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AetherTheme.emerald)
                    .disabled(ruleValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isDaemonBusy)
                }

                if !store.customRules.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(store.customRules) { rule in
                            HStack(spacing: 8) {
                                Text(rule.matchType.label)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(RoundedRectangle(cornerRadius: 4).fill(AetherTheme.cardFill))
                                Text(rule.value)
                                    .font(.system(size: 12, design: .monospaced))
                                    .lineLimit(1)
                                Spacer()
                                Text(rule.target.label)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(ruleBadgeColor(rule.target))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(ruleBadgeColor(rule.target).opacity(0.14)))
                                Button {
                                    Task { await store.removeCustomRule(id: rule.id, applyImmediately: true) }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AetherTheme.cardFill))
                        }
                    }
                }
            }
        }
    }

    private func ruleBadgeColor(_ target: CustomRuleTarget) -> Color {
        switch target {
        case .ai: return AetherTheme.emerald
        case .daily: return AetherTheme.sky
        case .direct: return .secondary
        case .reject: return AetherTheme.coral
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
                        "底层网络转发基于开源 Mihomo 内核（内置于 Aether.app/Contents/Helpers/mihomo）。启用独立 TUN 时，系统会通过标准 macOS LaunchDaemon（/Library/LaunchDaemons/com.jisoo.aether.daemon.plist）以最小权限拉起该内核创建系统虚拟网卡。控制套接字（/var/run/aether/mihomo.sock）仅限当前登录用户（UID 独占，chmod 600）访问，不开放任何公网控制端口。"
                    )
                    section(
                        "双通道分流机制",
                        "反重力（Antigravity）及相关 AI 工具（Claude、Codex、ChatGPT、Gemini 的桌面端、CLI 与网页端及 Google 认证域名）锁定经由美国家宽渠道转发；其他海外流量经由日常规则通道转发；中国大陆域名、IP 与局域网流量直连，并默认阻断 IPv6 旁路与海外 UDP 443（QUIC）。"
                    )
                    section(
                        "节能与休眠策略",
                        "当主窗口与菜单栏小窗全部关闭时，Aether 会自动停止实时流量流、日志流与连接轮询，后台不产生定时唤醒；系统休眠与唤醒时自动挂起与恢复连接。随时可在「内核与订阅」页面一键卸载守护服务，不留系统残留。"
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
