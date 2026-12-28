import SwiftUI
import AppKit
import UniformTypeIdentifiers

private enum RulesSubTab: String, CaseIterable, Identifiable {
    case custom = "自定义规则"
    case policy = "防护与策略"
    case inspect = "测算与生效"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .custom: return "list.bullet"
        case .policy: return "shield.lefthalf.filled"
        case .inspect: return "magnifyingglass"
        }
    }
}

struct RulesTabView: View {
    @Environment(ProxyStore.self) private var store
    @State private var subTab: RulesSubTab = .custom
    @Namespace private var subTabNS

    // Rule builder state
    @State private var matchType: CustomRuleMatchType = .domainSuffix
    @State private var ruleValue: String = ""
    @State private var target: CustomRuleTarget = .ai

    // Built-in AI list disclosure
    @State private var showBuiltInAI = false

    // Rule tester & kernel rules filter
    @State private var testQuery: String = ""
    @State private var kernelSearch: String = ""
    @State private var kernelTargetFilter: String = "ALL"
    @State private var portText: String = "7890"

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                headerBar
                    .padding(.top, 30)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 14)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 14) {
                        switch subTab {
                        case .custom:
                            customRulesSection
                        case .policy:
                            policySettingsSection
                        case .inspect:
                            inspectAndTestSection
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, store.hasPendingRuleChanges ? 150 : 92)
                }
            }

            if store.hasPendingRuleChanges {
                pendingApplyGlassBar
                    .padding(.bottom, 86)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear {
            portText = "\(store.rulePolicy.mixedPort)"
            if store.activeKernelRules.isEmpty && store.isConnected {
                Task { await store.refreshKernelRules() }
            }
        }
        .onChange(of: subTab) { _, next in
            if next == .inspect && store.isConnected {
                Task { await store.refreshKernelRules() }
            }
        }
        .onChange(of: store.rulePolicy.mixedPort) { _, newPort in
            let str = "\(newPort)"
            if portText != str { portText = str }
        }
    }

    // MARK: - Header with Liquid Glass Segmented Switcher

    private var headerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Text("规则")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                if !store.customRules.isEmpty {
                    Text("\(store.customRules.filter(\.enabled).count) 条自定义")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(AetherTheme.emerald)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(AetherTheme.emeraldSoft))
                }
            }

            Spacer()

            AetherGlassContainer(spacing: 4) {
                HStack(spacing: 3) {
                    ForEach(RulesSubTab.allCases) { tab in
                        let isSel = subTab == tab
                        Button {
                            withAnimation(AetherTheme.springSnappy) {
                                subTab = tab
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: tab.icon)
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(tab.rawValue)
                                    .font(.system(size: 11.5, weight: isSel ? .semibold : .medium))
                            }
                            .foregroundStyle(isSel ? Color.primary : Color.secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background {
                                if isSel {
                                    Capsule()
                                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.95))
                                        .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                                        .overlay(Capsule().strokeBorder(AetherTheme.specularRim, lineWidth: 0.6))
                                        .matchedGeometryEffect(id: "rules_subtab", in: subTabNS)
                                }
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3.5)
                .aetherGlassControl(in: Capsule(), interactive: false)
            }
        }
    }

    // MARK: - SubTab 1: Custom Visual Rules

    private var customRulesSection: some View {
        VStack(spacing: 14) {
            AetherCard(padding: 16, cornerRadius: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("添加分流规则")
                            .font(.system(size: 14, weight: .semibold))
                        Spacer()
                        Text("自上而下优先匹配，也可在「连接」页右键秒加")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 8) {
                        Picker("", selection: $matchType) {
                            ForEach(CustomRuleMatchType.allCases) { t in
                                Text(t.label).tag(t)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 96)

                        TextField(matchType.placeholder, text: $ruleValue)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { submitNewRule() }

                        if matchType == .processName {
                            Menu {
                                let apps = store.runningAppProcessNames()
                                if apps.isEmpty {
                                    Text("未检测到运行中的应用")
                                } else {
                                    ForEach(apps, id: \.self) { appName in
                                        Button(appName) { ruleValue = appName }
                                    }
                                }
                            } label: {
                                Label("选应用", systemImage: "macwindow")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }

                        Picker("", selection: $target) {
                            ForEach(CustomRuleTarget.allCases) { t in
                                Text(t.label).tag(t)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 104)

                        Button("添加") {
                            submitNewRule()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AetherTheme.emerald)
                        .disabled(ruleValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    // One-click common domestic direct bypass presets
                    HStack(spacing: 6) {
                        Text("常用不走代理：")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        AetherFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                            directQuickAddChip("微信", type: .processName, value: "WeChat")
                            directQuickAddChip("QQ", type: .processName, value: "QQ")
                            directQuickAddChip("企业微信", type: .processName, value: "WeCom")
                            directQuickAddChip("钉钉", type: .processName, value: "DingTalk")
                            directQuickAddChip("飞书", type: .processName, value: "Feishu")
                            directQuickAddChip("网易云", type: .processName, value: "NeteaseMusic")
                            directQuickAddChip("苹果服务", type: .domainSuffix, value: "apple.com")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            AetherCard(padding: 16, cornerRadius: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("已配置的规则")
                            .font(.system(size: 14, weight: .semibold))
                        Spacer()
                        HStack(spacing: 6) {
                            Button {
                                importRulesFromJSON()
                            } label: {
                                Label("导入", systemImage: "square.and.arrow.down")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(Capsule().fill(AetherTheme.cardFill))
                            }
                            .buttonStyle(.plain)

                            Button {
                                exportRulesToJSON()
                            } label: {
                                Label("导出", systemImage: "square.and.arrow.up")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(Capsule().fill(AetherTheme.cardFill))
                            }
                            .buttonStyle(.plain)

                            Button {
                                store.restoreDefaultCustomRules()
                            } label: {
                                Text("补充默认规则")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(Capsule().fill(AetherTheme.cardFill))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if store.customRules.isEmpty {
                        VStack(spacing: 8) {
                            Text("当前没有自定义规则，可点击上方「常用不走代理」或「补充默认规则」快速添加")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                    } else {
                        VStack(spacing: 7) {
                            ForEach(Array(store.customRules.enumerated()), id: \.element.id) { index, rule in
                                customRuleRow(rule: rule, index: index, total: store.customRules.count)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func directQuickAddChip(_ title: String, type: CustomRuleMatchType, value: String) -> some View {
        let alreadyAdded = store.customRules.contains {
            $0.matchType == type && $0.value.caseInsensitiveCompare(value) == .orderedSame && $0.target == .direct
        }
        return Button {
            guard !alreadyAdded else { return }
            Task { await store.addCustomRule(matchType: type, value: value, target: .direct, applyImmediately: false) }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: alreadyAdded ? "checkmark.circle.fill" : "plus.circle")
                    .font(.system(size: 10))
                    .foregroundStyle(alreadyAdded ? AetherTheme.emerald : .secondary)
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(alreadyAdded ? AetherTheme.emerald : .primary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(alreadyAdded ? AetherTheme.emeraldSoft : AetherTheme.cardFill))
        }
        .buttonStyle(.plain)
        .disabled(alreadyAdded)
    }

    private func customRuleRow(rule: CustomRuleItem, index: Int, total: Int) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { rule.enabled },
                set: { _ in store.toggleCustomRule(id: rule.id) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)

            Text(rule.matchType.label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2.5)
                .background(RoundedRectangle(cornerRadius: 5).fill(AetherTheme.cardFill))

            Text(rule.value)
                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                .foregroundStyle(rule.enabled ? .primary : .tertiary)
                .strikethrough(!rule.enabled, color: .secondary)
                .lineLimit(1)

            Spacer()

            Menu {
                ForEach(CustomRuleTarget.allCases) { option in
                    Button {
                        store.updateCustomRuleTarget(id: rule.id, target: option)
                    } label: {
                        if option == rule.target {
                            Label(option.label, systemImage: "checkmark")
                        } else {
                            Text(option.label)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(rule.target.label)
                        .font(.system(size: 11, weight: .semibold))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                }
                .foregroundStyle(targetColor(rule.target))
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(targetColor(rule.target).opacity(0.14)))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            HStack(spacing: 2) {
                Button {
                    store.moveCustomRule(id: rule.id, delta: -1)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(index == 0 ? .quaternary : .secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .disabled(index == 0)

                Button {
                    store.moveCustomRule(id: rule.id, delta: 1)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(index == total - 1 ? .quaternary : .secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .disabled(index == total - 1)
            }

            Button {
                Task { await store.removeCustomRule(id: rule.id, applyImmediately: false) }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(rule.enabled ? 0.65 : 0.35))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AetherTheme.hairline, lineWidth: 0.6))
        )
    }

    private func submitNewRule() {
        let v = ruleValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        ruleValue = ""
        Task { await store.addCustomRule(matchType: matchType, value: v, target: target, applyImmediately: false) }
    }

    private func exportRulesToJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "aether-rules-backup.json"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try store.exportRulesBackupData()
            try data.write(to: url, options: .atomic)
            store.showToast("已导出规则与策略到 \(url.lastPathComponent)")
        } catch {
            store.showToast("导出失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func importRulesFromJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            try store.importRulesBackupData(data)
        } catch {
            store.showToast("导入失败：\(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - SubTab 2: Visual Anti-Leak & Proxy Policy Switches

    private var policySettingsSection: some View {
        VStack(spacing: 14) {
            AetherCard(padding: 16, cornerRadius: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("AI 防泄露与核心分流开关")
                        .font(.system(size: 14, weight: .semibold))

                    policyToggleRow(
                        title: "阻断海外 QUIC（UDP 443）",
                        subtitle: "防止浏览器通过 HTTP/3 绕过代理或产生不稳定连接，强烈建议开启",
                        binding: Binding(
                            get: { store.rulePolicy.blockQUIC },
                            set: { v in store.updateRulePolicy { $0.blockQUIC = v } }
                        )
                    )
                    Divider().opacity(0.35)
                    policyToggleRow(
                        title: "阻断浏览器 / 系统 DoH & DoT 旁路",
                        subtitle: "拦截 Chrome / Firefox / Apple Private Relay 及 853 端口加密 DNS 绕行，防止分流失效",
                        binding: Binding(
                            get: { store.rulePolicy.blockDoH },
                            set: { v in store.updateRulePolicy { $0.blockDoH = v } }
                        )
                    )
                    Divider().opacity(0.35)
                    policyToggleRow(
                        title: "禁止 IPv6 流量",
                        subtitle: "避免本机 IPv6 泄漏真实位置或导致 AI 服务出口 IP 不一致",
                        binding: Binding(
                            get: { store.rulePolicy.blockIPv6 },
                            set: { v in store.updateRulePolicy { $0.blockIPv6 = v } }
                        )
                    )
                    Divider().opacity(0.35)
                    policyToggleRow(
                        title: "域名嗅探（Sniffer）",
                        subtitle: "从 TLS / HTTP 流量还原真实域名，提高按域名分流的准确率",
                        binding: Binding(
                            get: { store.rulePolicy.snifferEnabled },
                            set: { v in store.updateRulePolicy { $0.snifferEnabled = v } }
                        )
                    )
                    Divider().opacity(0.35)
                    policyToggleRow(
                        title: "严格路由（Strict Route）",
                        subtitle: "TUN 模式下接管所有系统出站流量，防止应用绕开虚拟网卡",
                        binding: Binding(
                            get: { store.rulePolicy.strictRoute },
                            set: { v in store.updateRulePolicy { $0.strictRoute = v } }
                        )
                    )
                    Divider().opacity(0.35)
                    policyToggleRow(
                        title: "强制校验代理节点 TLS 证书",
                        subtitle: "关闭节点 skip-cert-verify 以防中间人劫持（若使用自签证书节点请保持关闭）",
                        binding: Binding(
                            get: { store.rulePolicy.enforceTLSValidation },
                            set: { v in store.updateRulePolicy { $0.enforceTLSValidation = v } }
                        )
                    )
                    Divider().opacity(0.35)
                    policyToggleRow(
                        title: "Google 全家桶走 AI 通道",
                        subtitle: "默认关闭以节省 AI 家宽流量（Gemini / AI Studio / Antigravity / Google 登录仍始终走 AI 通道）",
                        binding: Binding(
                            get: { store.rulePolicy.routeAllGoogleToAI },
                            set: { v in store.updateRulePolicy { $0.routeAllGoogleToAI = v } }
                        )
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            AetherCard(padding: 16, cornerRadius: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("配置托管模式与双通道匹配（适配任意订阅）")
                        .font(.system(size: 14, weight: .semibold))

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("订阅配置托管模式")
                                .font(.system(size: 13, weight: .medium))
                            Text(store.rulePolicy.hostingMode.description)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 12)
                        Picker("", selection: Binding(
                            get: { store.rulePolicy.hostingMode },
                            set: { v in store.updateRulePolicy { $0.hostingMode = v } }
                        )) {
                            ForEach(ConfigHostingMode.allCases) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 168)
                    }

                    if store.rulePolicy.hostingMode == .dualChannel {
                        Divider().opacity(0.35)

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("AI 通道选路策略")
                                    .font(.system(size: 13, weight: .medium))
                                Text("默认手动锁定单节点（杜绝短时抖动引发 Claude 双跳 IP）；故障转移仅在断联时自动切换")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 12)
                            Picker("", selection: Binding(
                                get: { store.rulePolicy.aiStrategy },
                                set: { v in store.updateRulePolicy { $0.aiStrategy = v } }
                            )) {
                                ForEach(AIChannelStrategy.allCases) { s in
                                    Text(s.label).tag(s)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 168)
                        }

                        Divider().opacity(0.35)

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("AI 通道节点关键词 / 正则")
                                    .font(.system(size: 13, weight: .medium))
                                Text("留空自动匹配美国家宽 / US 节点，可填如：家宽|住宅|US")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 12)
                            TextField("自动识别", text: Binding(
                                get: { store.rulePolicy.aiNodeFilterPattern },
                                set: { v in store.updateRulePolicy { $0.aiNodeFilterPattern = v } }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(width: 190)
                        }

                        Divider().opacity(0.35)

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("日常海外节点关键词 / 正则")
                                    .font(.system(size: 13, weight: .medium))
                                Text("留空自动使用非 AI 节点，可填如：香港|日本|新加坡|直连")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 12)
                            TextField("自动识别", text: Binding(
                                get: { store.rulePolicy.dailyNodeFilterPattern },
                                set: { v in store.updateRulePolicy { $0.dailyNodeFilterPattern = v } }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(width: 190)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            AetherCard(padding: 16, cornerRadius: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Text("本地代理端口与局域网共享")
                            .font(.system(size: 14, weight: .semibold))
                        Text("支持零断流热更新")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(AetherTheme.emerald)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(AetherTheme.emeraldSoft))
                    }

                    policyToggleRow(
                        title: "允许局域网设备连接（allow-lan）",
                        subtitle: "开启后同一 Wi-Fi 下的手机或平板可通过本机 IP + 端口共享代理",
                        binding: Binding(
                            get: { store.rulePolicy.allowLan },
                            set: { v in store.updateRulePolicy { $0.allowLan = v } }
                        )
                    )
                    Divider().opacity(0.35)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("本地混合代理端口（HTTP + SOCKS5）")
                                .font(.system(size: 13, weight: .medium))
                            Text("默认 7890，修改后点击底部「应用并生效」切换")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        TextField("7890", text: $portText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(width: 84)
                            .onChange(of: portText) { _, val in
                                let digits = val.filter(\.isNumber)
                                if digits != val {
                                    portText = digits
                                    return
                                }
                                if let p = Int(digits), (1024...65535).contains(p), p != store.rulePolicy.mixedPort {
                                    store.updateRulePolicy { $0.mixedPort = p }
                                }
                            }
                            .onSubmit {
                                if let p = Int(portText), (1024...65535).contains(p) {
                                    store.updateRulePolicy { $0.mixedPort = p }
                                } else {
                                    portText = "\(store.rulePolicy.mixedPort)"
                                    store.showToast("端口范围需在 1024–65535 之间", isError: true)
                                }
                            }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Built-in AI Protection List (read-only transparency)
            AetherCard(padding: 16, cornerRadius: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        withAnimation(AetherTheme.springSnappy) { showBuiltInAI.toggle() }
                    } label: {
                        HStack {
                            Text("内置「反重力 · AI」自动防护清单")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text("\(DualChannelConfigGenerator.builtInAIProcesses.count) 进程 · \(DualChannelConfigGenerator.builtInAIDomains.count) 域名")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(AetherTheme.emerald)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(AetherTheme.emeraldSoft))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(showBuiltInAI ? 90 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showBuiltInAI {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("受保护进程（自动走家宽出口）")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            AetherFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                                ForEach(DualChannelConfigGenerator.builtInAIProcesses, id: \.self) { proc in
                                    Text(proc)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(Capsule().fill(AetherTheme.emeraldSoft))
                                }
                            }

                            Text("受保护核心域名")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.top, 4)
                            AetherFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                                ForEach(DualChannelConfigGenerator.builtInAIDomains, id: \.self) { dom in
                                    Text(dom)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(Capsule().fill(AetherTheme.cardFill))
                                }
                            }
                        }
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func policyToggleRow(title: String, subtitle: String, binding: Binding<Bool>) -> some View {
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

    // MARK: - SubTab 3: Rule Hit Tester & Active Kernel Rules

    private var inspectAndTestSection: some View {
        VStack(spacing: 14) {
            AetherCard(padding: 16, cornerRadius: 18, accentTint: AetherTheme.sky) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("分流命中测算")
                        .font(.system(size: 14, weight: .semibold))

                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        TextField("输入任意域名或进程名，例如 claude.ai、github.com、Cursor…", text: $testQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                        if !testQuery.isEmpty {
                            Button { testQuery = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(AetherTheme.cardFill)
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AetherTheme.hairline, lineWidth: 0.6))
                    )

                    if let res = store.simulateRuleMatch(input: testQuery) {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                                .foregroundStyle(AetherTheme.emerald)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("最终走向：")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                    Text(res.targetChannel)
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(AetherTheme.emerald)
                                    Text(res.sourceLabel)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(AetherTheme.cardFill))
                                }
                                Text("命中规则：\(res.matchedRule)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(AetherTheme.emeraldSoft))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            AetherCard(padding: 16, cornerRadius: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text("内核当前生效规则")
                            .font(.system(size: 14, weight: .semibold))
                        Text("\(filteredKernelRules.count) / \(store.activeKernelRules.count)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                        TextField("过滤规则…", text: $kernelSearch)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 170)
                        Picker("", selection: $kernelTargetFilter) {
                            Text("全部").tag("ALL")
                            Text("反重力·AI").tag(DualChannelConfigGenerator.aiChannelGroup)
                            Text("日常海外").tag(DualChannelConfigGenerator.dailyChannelGroup)
                            Text("DIRECT").tag("DIRECT")
                            Text("REJECT").tag("REJECT")
                        }
                        .labelsHidden()
                        .frame(width: 104)
                        Button {
                            Task { await store.refreshKernelRules() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    if store.isLoadingKernelRules {
                        HStack {
                            Spacer()
                            ProgressView().controlSize(.small)
                            Spacer()
                        }
                        .padding(.vertical, 18)
                    } else if filteredKernelRules.isEmpty {
                        Text(store.isConnected ? "没有匹配的规则" : "内核未连接")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                    } else {
                        LazyVStack(spacing: 5) {
                            ForEach(Array(filteredKernelRules.prefix(200).enumerated()), id: \.offset) { _, r in
                                HStack(spacing: 8) {
                                    Text(r.type)
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 106, alignment: .leading)
                                    Text(r.payload.isEmpty ? "—" : r.payload)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(r.proxy)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(proxyColor(r.proxy))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(proxyColor(r.proxy).opacity(0.13)))
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5.5)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(AetherTheme.cardFill))
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var filteredKernelRules: [MihomoRuleItem] {
        let q = kernelSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.activeKernelRules.filter { r in
            if kernelTargetFilter != "ALL" && r.proxy != kernelTargetFilter { return false }
            if q.isEmpty { return true }
            return r.payload.lowercased().contains(q)
                || r.type.lowercased().contains(q)
                || r.proxy.lowercased().contains(q)
        }
    }

    // MARK: - Floating Liquid Glass Pending Apply Bar

    private var pendingApplyGlassBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AetherTheme.emerald)
            Text("有未生效的规则或策略改动")
                .font(.system(size: 12, weight: .medium))

            Button {
                store.discardPendingRuleChanges()
            } label: {
                Text("放弃改动")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(Capsule().fill(AetherTheme.cardFill))
            }
            .buttonStyle(.plain)
            .disabled(store.isDaemonBusy)

            Button {
                Task { await store.applyPendingRuleChanges() }
            } label: {
                HStack(spacing: 5) {
                    if store.isDaemonBusy {
                        ProgressView().controlSize(.mini).scaleEffect(0.75)
                    }
                    Text("立即应用")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 5.5)
                .background(Capsule().fill(AetherTheme.emerald))
            }
            .buttonStyle(.plain)
            .disabled(store.isDaemonBusy || !store.isConnected)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 8.5)
        .aetherGlassControl(in: Capsule(), tint: AetherTheme.emerald, interactive: false)
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
    }

    private func targetColor(_ t: CustomRuleTarget) -> Color {
        switch t {
        case .ai: return AetherTheme.emerald
        case .daily: return AetherTheme.sky
        case .direct: return .secondary
        case .reject: return AetherTheme.coral
        }
    }

    private func proxyColor(_ name: String) -> Color {
        if name == DualChannelConfigGenerator.aiChannelGroup { return AetherTheme.emerald }
        if name == DualChannelConfigGenerator.dailyChannelGroup { return AetherTheme.sky }
        if name == "REJECT" { return AetherTheme.coral }
        return .secondary
    }
}
