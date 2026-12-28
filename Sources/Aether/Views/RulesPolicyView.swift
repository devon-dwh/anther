import SwiftUI

/// Extracted Policy & Advanced Overrides sub-tab for RulesTabView.
struct RulesPolicyView: View {
    @Environment(ProxyStore.self) private var store
    @State private var portText: String = "7890"
    @State private var showBuiltInAI = false
    @State private var showAdvancedOverrides = false
    @State private var newFakeIPFilter: String = ""
    @State private var newExcludeCIDR: String = ""
    @State private var isValidatingMergeYAML = false
    @State private var mergeValidationMessage: (text: String, isError: Bool)?

    private var activeOverrideCount: Int {
        var count = 0
        if store.rulePolicy.tunStack != .mixed { count += 1 }
        count += store.rulePolicy.extraFakeIPFilters.count
        count += store.rulePolicy.extraRouteExcludeCIDRs.count
        if !store.rulePolicy.advancedMergeYAML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            count += 1
        }
        return count
    }

    var body: some View {
        VStack(spacing: 14) {
            antiLeakCard
            hostingAndDualChannelCard
            advancedOverridesCard
            localPortCard
            builtInAIListCard
        }
        .onAppear {
            portText = "\(store.rulePolicy.mixedPort)"
            if activeOverrideCount > 0 {
                showAdvancedOverrides = true
            }
        }
        .onChange(of: store.rulePolicy.mixedPort) { _, newPort in
            let str = "\(newPort)"
            if portText != str { portText = str }
        }
    }

    // MARK: - Anti-Leak & Core Toggles

    private var antiLeakCard: some View {
        AetherCard(padding: 16, cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 12) {
                Text("防泄露与核心分流")
                    .font(.system(size: 14, weight: .semibold))

                policyToggleRow(
                    title: "阻断海外 QUIC（UDP 443）",
                    subtitle: "防止 HTTP/3 绕过代理或连接不稳定",
                    binding: Binding(
                        get: { store.rulePolicy.blockQUIC },
                        set: { v in store.updateRulePolicy { $0.blockQUIC = v } }
                    )
                )
                Divider().opacity(0.35)
                policyToggleRow(
                    title: "阻断 DoH / DoT 旁路",
                    subtitle: "拦截浏览器加密 DNS、Apple Private Relay 及 853 端口",
                    binding: Binding(
                        get: { store.rulePolicy.blockDoH },
                        set: { v in store.updateRulePolicy { $0.blockDoH = v } }
                    )
                )
                Divider().opacity(0.35)
                policyToggleRow(
                    title: "禁止 IPv6 流量",
                    subtitle: "防止本机 IPv6 泄漏真实位置或出口不一致",
                    binding: Binding(
                        get: { store.rulePolicy.blockIPv6 },
                        set: { v in store.updateRulePolicy { $0.blockIPv6 = v } }
                    )
                )
                Divider().opacity(0.35)
                policyToggleRow(
                    title: "域名嗅探（Sniffer）",
                    subtitle: "从 TLS / HTTP 还原真实域名，提升分流准确率",
                    binding: Binding(
                        get: { store.rulePolicy.snifferEnabled },
                        set: { v in store.updateRulePolicy { $0.snifferEnabled = v } }
                    )
                )
                Divider().opacity(0.35)
                policyToggleRow(
                    title: "严格路由（Strict Route）",
                    subtitle: "TUN 模式下接管全部系统出站流量",
                    binding: Binding(
                        get: { store.rulePolicy.strictRoute },
                        set: { v in store.updateRulePolicy { $0.strictRoute = v } }
                    )
                )
                Divider().opacity(0.35)
                policyToggleRow(
                    title: "强制校验代理节点 TLS 证书",
                    subtitle: "关闭 skip-cert-verify 防中间人（自签节点请保持关闭）",
                    binding: Binding(
                        get: { store.rulePolicy.enforceTLSValidation },
                        set: { v in store.updateRulePolicy { $0.enforceTLSValidation = v } }
                    )
                )
                Divider().opacity(0.35)
                policyToggleRow(
                    title: "Google 全家桶走 AI 通道",
                    subtitle: "关闭可省 AI 流量（Gemini / Antigravity / 登录域仍走 AI）",
                    binding: Binding(
                        get: { store.rulePolicy.routeAllGoogleToAI },
                        set: { v in store.updateRulePolicy { $0.routeAllGoogleToAI = v } }
                    )
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Hosting Mode & Dual-Channel Strategy

    private var hostingAndDualChannelCard: some View {
        AetherCard(padding: 16, cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 12) {
                Text("托管模式与双通道")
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
                    .frame(width: 176)
                }

                if store.rulePolicy.hostingMode == .dualChannel {
                    Divider().opacity(0.35)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AI 通道选路策略")
                                .font(.system(size: 13, weight: .medium))
                            Text("推荐手动锁定单节点，避免抖动触发跳 IP")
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
                        .frame(width: 176)
                    }

                    Divider().opacity(0.35)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AI 通道节点正则")
                                .font(.system(size: 13, weight: .medium))
                            Text("留空自动匹配家宽 / US，如：家宽|住宅|US")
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
                            Text("日常海外节点正则")
                                .font(.system(size: 13, weight: .medium))
                            Text("留空自动使用非 AI 节点，如：日本|新加坡|直连")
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
    }

    // MARK: - Advanced Network Overrides (TUN Stack / Fake-IP Filter / Exclude CIDRs / YAML Merge)

    private var advancedOverridesCard: some View {
        AetherCard(padding: 16, cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    withAnimation(AetherTheme.springSnappy) { showAdvancedOverrides.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Text("高级网络覆写")
                            .font(.system(size: 14, weight: .semibold))
                        Text("TUN 栈 · Fake-IP · 排除网段 · YAML Merge")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        if activeOverrideCount > 0 {
                            Text("\(activeOverrideCount) 项已配")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(AetherTheme.sky)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(AetherTheme.skySoft))
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(showAdvancedOverrides ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showAdvancedOverrides {
                    Divider().opacity(0.35)

                    // 1. TUN Stack selector
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("TUN 协议栈（Mihomo）")
                                .font(.system(size: 13, weight: .medium))
                            Text("Mixed 平衡速度与兼容；System 最省 CPU；gVisor 兼容 Docker / VPN")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 12)
                        Picker("", selection: Binding(
                            get: { store.rulePolicy.tunStack },
                            set: { v in store.updateRulePolicy { $0.tunStack = v } }
                        )) {
                            ForEach(TunStackMode.allCases) { stack in
                                Text(stack.label).tag(stack)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 176)
                    }

                    Divider().opacity(0.35)

                    // 2. Extra Fake-IP Filter entries
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            VStack(alignment: .leading, spacing: 1.5) {
                                Text("追加 Fake-IP 豁免（fake-ip-filter）")
                                    .font(.system(size: 13, weight: .medium))
                                Text("命中域名返回真实 IP，适合内网系统、游戏或特殊客户端")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }

                        HStack(spacing: 8) {
                            TextField("例如 +.corp.example.com 或 *.dev.local", text: $newFakeIPFilter)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                                .onSubmit { addFakeIPFilter() }
                            Button("添加") { addFakeIPFilter() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(newFakeIPFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        if !store.rulePolicy.extraFakeIPFilters.isEmpty {
                            AetherFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                                ForEach(store.rulePolicy.extraFakeIPFilters, id: \.self) { item in
                                    removableChip(item, tint: AetherTheme.sky) {
                                        store.updateRulePolicy { $0.extraFakeIPFilters.removeAll { $0 == item } }
                                    }
                                }
                            }
                        }
                    }

                    Divider().opacity(0.35)

                    // 3. Extra Route Exclude CIDRs
                    VStack(alignment: .leading, spacing: 7) {
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text("追加 TUN 排除网段（route-exclude-address）")
                                .font(.system(size: 13, weight: .medium))
                            Text("绕过 TUN 虚拟网卡直通物理路由，解决公司 VPN / Docker 网段冲突")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }

                        HStack(spacing: 8) {
                            TextField("例如 198.19.0.0/16 或 10.200.0.0/16", text: $newExcludeCIDR)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                                .onSubmit { addExcludeCIDR() }
                            Button("添加") { addExcludeCIDR() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(newExcludeCIDR.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        if !store.rulePolicy.extraRouteExcludeCIDRs.isEmpty {
                            AetherFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                                ForEach(store.rulePolicy.extraRouteExcludeCIDRs, id: \.self) { cidr in
                                    removableChip(cidr, tint: AetherTheme.emerald) {
                                        store.updateRulePolicy { $0.extraRouteExcludeCIDRs.removeAll { $0 == cidr } }
                                    }
                                }
                            }
                        }
                    }

                    Divider().opacity(0.35)

                    // 4. Advanced Merge YAML snippet
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            VStack(alignment: .leading, spacing: 1.5) {
                                Text("高级 YAML Merge 覆写")
                                    .font(.system(size: 13, weight: .medium))
                                Text("递归合并到最终配置，支持 prepend-rules / append-rules（控制口受保护不可覆写）")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                validateMergeSnippet()
                            } label: {
                                HStack(spacing: 4) {
                                    if isValidatingMergeYAML {
                                        ProgressView().controlSize(.mini).scaleEffect(0.7)
                                    }
                                    Text("校验语法")
                                        .font(.system(size: 11, weight: .medium))
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(isValidatingMergeYAML || store.rulePolicy.advancedMergeYAML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            if !store.rulePolicy.advancedMergeYAML.isEmpty {
                                Button("清空") {
                                    mergeValidationMessage = nil
                                    store.updateRulePolicy { $0.advancedMergeYAML = "" }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }

                        ZStack(alignment: .topLeading) {
                            TextEditor(text: Binding(
                                get: { store.rulePolicy.advancedMergeYAML },
                                set: { v in
                                    mergeValidationMessage = nil
                                    store.updateRulePolicy { $0.advancedMergeYAML = v }
                                }
                            ))
                            .font(.system(size: 11.5, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .frame(height: 112)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(AetherTheme.cardFill)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(AetherTheme.hairline, lineWidth: 0.7)
                                    )
                            )

                            if store.rulePolicy.advancedMergeYAML.isEmpty {
                                Text("# 示例：\ntun:\n  mtu: 1500\nprepend-rules:\n  - DOMAIN-SUFFIX,internal.corp,DIRECT")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 10)
                                    .allowsHitTesting(false)
                            }
                        }

                        if let msg = mergeValidationMessage {
                            Text(msg.text)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(msg.isError ? AetherTheme.coral : AetherTheme.emerald)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Local Mixed Port & Allow LAN

    private var localPortCard: some View {
        AetherCard(padding: 16, cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("本地代理端口与局域网共享")
                        .font(.system(size: 14, weight: .semibold))
                    Text("零断流热更新")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AetherTheme.emerald)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(AetherTheme.emeraldSoft))
                }

                policyToggleRow(
                    title: "允许局域网设备连接（allow-lan）",
                    subtitle: "同一 Wi-Fi 下手机或平板可通过本机 IP + 端口共享代理",
                    binding: Binding(
                        get: { store.rulePolicy.allowLan },
                        set: { v in store.updateRulePolicy { $0.allowLan = v } }
                    )
                )
                Divider().opacity(0.35)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("本地混合端口（HTTP + SOCKS5）")
                            .font(.system(size: 13, weight: .medium))
                        Text("默认 7890，修改后点击底部「立即应用」生效")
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
    }

    // MARK: - Built-in AI Protection List

    private var builtInAIListCard: some View {
        AetherCard(padding: 16, cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(AetherTheme.springSnappy) { showBuiltInAI.toggle() }
                } label: {
                    HStack {
                        Text("内置「反重力 · AI」防护清单")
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
                        Text("受保护进程")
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

    // MARK: - Helpers

    private func addFakeIPFilter() {
        let cleaned = newFakeIPFilter
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
        guard !cleaned.isEmpty, !cleaned.contains(" ") else {
            store.showToast("请输入有效的域名或通配符（不含空格）", isError: true)
            return
        }
        newFakeIPFilter = ""
        store.updateRulePolicy { policy in
            if !policy.extraFakeIPFilters.contains(cleaned) {
                policy.extraFakeIPFilters.append(cleaned)
            }
        }
    }

    private func addExcludeCIDR() {
        guard let normalized = ProxyStore.sanitizeRuleValue(newExcludeCIDR, type: .ipCIDR) else {
            store.showToast("IP 网段格式无效（例如 10.200.0.0/16）", isError: true)
            return
        }
        newExcludeCIDR = ""
        store.updateRulePolicy { policy in
            if !policy.extraRouteExcludeCIDRs.contains(normalized) {
                policy.extraRouteExcludeCIDRs.append(normalized)
            }
        }
    }

    private func validateMergeSnippet() {
        let yaml = store.rulePolicy.advancedMergeYAML
        isValidatingMergeYAML = true
        Task {
            defer { isValidatingMergeYAML = false }
            do {
                try await DualChannelConfigGenerator.validateMergeYAML(yaml)
                mergeValidationMessage = ("语法校验通过（点击底部「立即应用」生效）", false)
            } catch {
                mergeValidationMessage = (error.localizedDescription, true)
            }
        }
    }

    private func removableChip(_ text: String, tint: Color, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(tint)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(tint.opacity(0.8))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.13)))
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
}
