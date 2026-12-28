import Foundation
import AppKit
import SwiftUI

extension ProxyStore {
    // MARK: - Rule Providers, Backups & Diagnostics

    func refreshRuleProviders() async {
        guard let client else { return }
        if let providers = try? await client.fetchRuleProviders() {
            self.ruleProviders = providers
        }
    }

    func updateAllRuleProviders() async {
        guard let client, !isUpdatingRuleProviders else { return }
        isUpdatingRuleProviders = true
        defer { isUpdatingRuleProviders = false }

        if ruleProviders.isEmpty {
            await refreshRuleProviders()
        }
        guard !ruleProviders.isEmpty else {
            showToast("未发现可更新的规则集", isError: true)
            return
        }
        var updated = 0
        for p in ruleProviders {
            if (try? await client.updateRuleProvider(name: p.name)) != nil {
                updated += 1
            }
        }
        await refreshRuleProviders()
        showToast("已更新 \(updated)/\(ruleProviders.count) 个规则集")
    }

    func exportFullBackupData() throws -> Data {
        let subEntries: [FullBackupBundle.SubscriptionBackupEntry] = subscriptions.map { sub in
            let yaml = sub.url.isEmpty ? (try? String(contentsOfFile: sub.localPath, encoding: .utf8)) : nil
            return FullBackupBundle.SubscriptionBackupEntry(name: sub.name, url: sub.url, localYAML: yaml)
        }
        let bundle = FullBackupBundle(
            version: 1,
            exportedAt: Date(),
            preferredCore: preferredCore,
            customRules: customRules,
            rulePolicy: rulePolicy,
            subscriptions: subEntries,
            ipDriftGuardEnabled: ipDriftGuardEnabled,
            maskIPAddresses: maskIPAddresses,
            showMenuBarSpeed: showMenuBarSpeed,
            subscriptionAutoUpdate: subscriptionAutoUpdate
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(bundle)
    }

    func importFullBackupData(_ data: Data) async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let bundle = try decoder.decode(FullBackupBundle.self, from: data)
        withAnimation(AetherTheme.springSnappy) {
            self.preferredCore = bundle.preferredCore
            self.customRules = bundle.customRules
            self.rulePolicy = bundle.rulePolicy
            self.ipDriftGuardEnabled = bundle.ipDriftGuardEnabled
            self.maskIPAddresses = bundle.maskIPAddresses
            self.showMenuBarSpeed = bundle.showMenuBarSpeed
            self.subscriptionAutoUpdate = bundle.subscriptionAutoUpdate
        }
        saveCustomRules()
        saveRulePolicy()

        var restoredCount = 0
        for entry in bundle.subscriptions {
            if !entry.url.isEmpty {
                if !subscriptions.contains(where: { $0.url == entry.url }) {
                    if let downloaded = try? await standaloneManager.downloadSubscription(
                        name: entry.name,
                        urlString: entry.url,
                        proxyPortFallback: activeProxyFallbackPort
                    ) {
                        subscriptions.append(downloaded)
                        restoredCount += 1
                    }
                }
            } else if let rawYAML = entry.localYAML, !rawYAML.isEmpty,
                      rawYAML.utf8.count <= StandaloneEngineManager.maxSubscriptionBytes {
                let id = UUID()
                let fileURL = standaloneManager.profilesDir.appendingPathComponent("\(id.uuidString).yaml")
                try? Data(rawYAML.utf8).write(to: fileURL, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
                do {
                    try await DualChannelConfigGenerator.validateSubscriptionYAML(at: fileURL.path)
                    subscriptions.append(SubscriptionProfile(id: id, name: entry.name, url: "", localPath: fileURL.path, updatedAt: Date()))
                    restoredCount += 1
                } catch {
                    try? FileManager.default.removeItem(at: fileURL)
                }
            }
        }
        if selectedSubscriptionID == nil { selectedSubscriptionID = subscriptions.first?.id }
        saveSubscriptions()
        showToast("已恢复完整备份（\(bundle.customRules.count) 条规则、\(restoredCount) 个新订阅）")
    }

    func importLocalYAML(from url: URL) async {
        do {
            let profile = try await standaloneManager.importLocalYAMLFile(from: url)
            subscriptions.append(profile)
            selectedSubscriptionID = profile.id
            saveSubscriptions()
            showToast("已导入本地配置：\(profile.name)")
        } catch {
            showToast("导入本地 YAML 失败：\(error.localizedDescription)", isError: true)
        }
    }

    func handleIncomingURL(_ incomingURL: URL) async {
        guard let parsed = DNSLogParser.parseSubscriptionURLScheme(incomingURL) else {
            return
        }
        do {
            try await addSubscription(name: parsed.name ?? "", url: parsed.url)
        } catch {
            showToast("链接导入订阅失败：\(error.localizedDescription)", isError: true)
        }
    }

    func exportRulesBackupData() throws -> Data {
        let bundle = RulesBackupBundle(
            version: 1,
            exportedAt: Date(),
            customRules: customRules,
            rulePolicy: rulePolicy
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(bundle)
    }

    func importRulesBackupData(_ data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let bundle = try decoder.decode(RulesBackupBundle.self, from: data)
        withAnimation(AetherTheme.springSnappy) {
            self.customRules = bundle.customRules
            self.rulePolicy = bundle.rulePolicy
        }
        saveCustomRules()
        saveRulePolicy()
        showToast("已导入 \(bundle.customRules.count) 条规则与策略（点击「立即应用」生效）")
    }

    func loadSanitizedRuntimeYAML() -> String {
        let candidatePaths: [String] = [
            isUsingAetherDaemon ? DaemonManager.runtimeConfigPath : "",
            standaloneManager.runtimeDir.appendingPathComponent("config.yaml").path,
            DaemonManager.runtimeConfigPath
        ].filter { !$0.isEmpty }

        for path in candidatePaths {
            if let raw = try? String(contentsOfFile: path, encoding: .utf8), !raw.isEmpty {
                return DualChannelConfigGenerator.sanitizeYAMLForDisplay(raw)
            }
        }
        return "# 当前未找到本地运行态 config.yaml（可能正在接管外部客户端内核）"
    }

    func buildSanitizedDiagnosticsReport() -> String {
        let now = ISO8601DateFormatter().string(from: Date())
        let aiExit = purityReport.map { "\(IPMasker.mask($0.ip)) (\($0.countryCode), score: \($0.fraudScore.map(String.init) ?? "N/A"), consistent: \($0.isIPConsistent))" } ?? "N/A"
        let lines: [String] = [
            "=== Aether Sanitized Diagnostics ===",
            "Timestamp: \(now)",
            "App Version: v\(updater.currentVersion)",
            "Core Version: \(coreVersion)",
            "Endpoint: \(endpointLabel)",
            "Engine Mode: \(isUsingAetherDaemon ? "Aether TUN Daemon" : (isUsingStandaloneEngine ? "Standalone" : "Attach"))",
            "Proxy Mode: \(proxyMode.rawValue)",
            "TUN Enabled: \(isTunEnabled) (stack: \(runtimeConfig?.tun?.stack ?? "none"), strict-route: \(isStrictRoute))",
            "Sniffer: \(isSnifferEnabled), IPv6 Blocked: \(isIPv6Blocked), Enforce TLS Verify: \(rulePolicy.enforceTLSValidation)",
            "AI Strategy: \(rulePolicy.aiStrategy.rawValue), Route All Google to AI: \(rulePolicy.routeAllGoogleToAI)",
            "Insecure TLS Nodes (skip-cert-verify): \(leakAudit?.insecureTLSNodeCount ?? 0)",
            "Memory Footprint: App \(String(format: "%.1f MB", appMemoryMB)), Core \(coreMemoryMB.map { String(format: "%.1f MB", $0) } ?? "N/A")",
            "AI Exit (masked): \(aiExit)",
            "AI Channel Leaf: \(aiChannelLeafName) (\(aiChannelDelay.map { "\($0)ms" } ?? "N/A"))",
            "Daily Channel Leaf: \(dailyChannelLeafName) (\(dailyChannelDelay.map { "\($0)ms" } ?? "N/A"))",
            "Custom Rules Count: \(customRules.count) (enabled: \(customRules.filter(\.enabled).count))",
            "Active Connections: \(connections.count)",
            "Rule Providers: \(ruleProviders.map { "\($0.name)(\($0.ruleCount ?? 0))" }.joined(separator: ", "))",
            "",
            "--- Recent Kernel Warnings/Errors ---",
            logEntries
                .filter { $0.type.lowercased() == "warning" || $0.type.lowercased() == "error" }
                .suffix(25)
                .map { "[\($0.type.uppercased())] \($0.payload)" }
                .joined(separator: "\n")
        ]
        return lines.joined(separator: "\n")
    }

    func flushFakeIPCache() async {
        guard let client else {
            showToast("未连接到内核", isError: true)
            return
        }
        do {
            try await client.flushFakeIPCache()
            showToast("已清空 Fake-IP 与 DNS 缓存")
        } catch {
            showToast("清理缓存失败：\(error.localizedDescription)", isError: true)
        }
    }

    func copyShellProxyCommand() {
        let port = runtimeConfig?.mixedPort ?? StandaloneEngineManager.defaultMixedPort
        _ = SystemMetrics.copyShellProxyCommand(port: port)
        showToast("已复制终端代理命令（端口 \(port)）")
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try SystemMetrics.setLaunchAtLogin(enabled)
            launchAtLoginEnabled = SystemMetrics.isLaunchAtLoginEnabled
            showToast(enabled ? "已开启开机自启" : "已关闭开机自启")
        } catch {
            launchAtLoginEnabled = SystemMetrics.isLaunchAtLoginEnabled
            showToast("开机自启设置失败（需在 Aether.app 中运行）", isError: true)
        }
    }

    // MARK: - Custom AI Rules & Visual Policy Management

    static func sanitizeRuleValue(_ raw: String, type: CustomRuleMatchType) -> String? {
        var value = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: ",", with: "")
        guard !value.isEmpty else { return nil }

        switch type {
        case .domain, .domainSuffix:
            if value.contains("://"), let url = URL(string: value), let host = url.host, !host.isEmpty {
                value = host
            } else if let slash = value.firstIndex(of: "/") {
                value = String(value[..<slash])
            }
            if value.hasPrefix("*.") { value = String(value.dropFirst(2)) }
            if value.hasPrefix(".") { value = String(value.dropFirst()) }
            value = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !value.isEmpty, !value.contains(" ") else { return nil }
            return value

        case .ipCIDR:
            if !value.contains("/") {
                if CIDRMatcher.isValidIPv4(value) { return "\(value)/32" }
                if CIDRMatcher.isValidIPv6(value) { return "\(value)/128" }
                return nil
            }
            guard CIDRMatcher.isValidCIDR(value) else { return nil }
            return value

        case .domainKeyword, .processName:
            return value
        }
    }

    func addCustomRule(matchType: CustomRuleMatchType, value: String, target: CustomRuleTarget, applyImmediately: Bool = false) async {
        guard let cleaned = Self.sanitizeRuleValue(value, type: matchType) else {
            showToast(matchType == .ipCIDR ? "IP 网段格式无效（例如 192.168.1.0/24）" : "规则内容格式无效，请检查输入", isError: true)
            return
        }

        if let idx = customRules.firstIndex(where: { $0.matchType == matchType && $0.value.caseInsensitiveCompare(cleaned) == .orderedSame }) {
            customRules[idx].target = target
            customRules[idx].enabled = true
        } else {
            customRules.insert(CustomRuleItem(matchType: matchType, value: cleaned, target: target, enabled: true), at: 0)
        }
        saveCustomRules()

        if applyImmediately && isConnected {
            await applyDualChannelHotReload()
            showToast("规则已生效：\(cleaned) → \(target.label)")
        } else {
            showToast("已加入规则列表（可点击底部「立即应用」或「放弃改动」）")
        }
    }

    func toggleCustomRule(id: UUID) {
        guard let idx = customRules.firstIndex(where: { $0.id == id }) else { return }
        customRules[idx].enabled.toggle()
        saveCustomRules()
    }

    func updateCustomRuleTarget(id: UUID, target: CustomRuleTarget) {
        guard let idx = customRules.firstIndex(where: { $0.id == id }) else { return }
        customRules[idx].target = target
        saveCustomRules()
    }

    func moveCustomRule(id: UUID, delta: Int) {
        guard let idx = customRules.firstIndex(where: { $0.id == id }) else { return }
        let targetIdx = idx + delta
        guard customRules.indices.contains(targetIdx) else { return }
        withAnimation(AetherTheme.springSnappy) {
            customRules.swapAt(idx, targetIdx)
        }
        saveCustomRules()
    }

    func removeCustomRule(id: UUID, applyImmediately: Bool = false) async {
        customRules.removeAll { $0.id == id }
        saveCustomRules()
        if applyImmediately && isConnected {
            await applyDualChannelHotReload()
        }
    }

    func updateRulePolicy(_ mutate: (inout RulePolicySettings) -> Void) {
        mutate(&rulePolicy)
        saveRulePolicy()
    }

    func discardPendingRuleChanges() {
        withAnimation(AetherTheme.springSnappy) {
            customRules = committedCustomRules
            rulePolicy = committedRulePolicy
        }
        saveCustomRules()
        saveRulePolicy()
        showToast("已还原未生效的改动")
    }

    func applyPendingRuleChanges() async {
        // Fast path: if only live-patchable settings (`mixedPort`, `allowLan`, `blockIPv6`) changed,
        // apply in-place via `PATCH /configs` without regenerating YAML or dropping connections!
        if isConnected,
           let client,
           customRules == committedCustomRules,
           rulePolicy.matchesStructuralConfig(committedRulePolicy) {
            do {
                let portChanged = rulePolicy.mixedPort != committedRulePolicy.mixedPort
                try await client.patchRuntimeSettings(
                    mixedPort: portChanged ? rulePolicy.mixedPort : nil,
                    allowLan: rulePolicy.allowLan != committedRulePolicy.allowLan ? rulePolicy.allowLan : nil,
                    ipv6: rulePolicy.blockIPv6 != committedRulePolicy.blockIPv6 ? !rulePolicy.blockIPv6 : nil
                )
                if portChanged && isUsingStandaloneEngine && proxyMode != .direct {
                    await standaloneManager.setSystemProxyEnabled(true, port: rulePolicy.mixedPort)
                }
                committedRulePolicy = rulePolicy
                await refreshCoreSnapshot()
                Task { await self.persistCurrentConfigToDiskSilently() }
                showToast("已原地热更新配置（零断流）")
                return
            } catch {
                // Fall back to full reload if core rejects live patch
            }
        }
        await applyDualChannelHotReload()
        await refreshKernelRules()
    }

    func refreshKernelRules() async {
        guard let client else { return }
        isLoadingKernelRules = true
        defer { isLoadingKernelRules = false }
        if let rules = try? await client.fetchRules() {
            self.activeKernelRules = rules
        }
    }

    func simulateRuleMatch(input: String) -> RuleSimulationResult? {
        let q = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return nil }

        for rule in customRules where rule.enabled {
            let v = rule.value.lowercased()
            let hit: Bool
            switch rule.matchType {
            case .domain: hit = (q == v)
            case .domainSuffix: hit = (q == v || q.hasSuffix("." + v))
            case .domainKeyword: hit = q.contains(v)
            case .ipCIDR: hit = (q == v || CIDRMatcher.matches(ip: q, cidr: v))
            case .processName: hit = (q == v)
            }
            if hit {
                return RuleSimulationResult(
                    query: input,
                    matchedRule: rule.mihomoRuleString,
                    targetChannel: rule.target.label,
                    sourceLabel: "自定义规则"
                )
            }
        }

        for rule in activeKernelRules {
            let t = rule.type.replacingOccurrences(of: "-", with: "").uppercased()
            let p = rule.payload.lowercased()
            let hit: Bool
            switch t {
            case "DOMAIN": hit = (q == p)
            case "DOMAINSUFFIX": hit = (q == p || q.hasSuffix("." + p))
            case "DOMAINKEYWORD": hit = q.contains(p)
            case "IPCIDR", "IPCIDR6": hit = (q == p || CIDRMatcher.matches(ip: q, cidr: p))
            case "PROCESSNAME": hit = (q == p)
            default: hit = false
            }
            if hit {
                return RuleSimulationResult(
                    query: input,
                    matchedRule: "\(rule.type),\(rule.payload)",
                    targetChannel: rule.proxy,
                    sourceLabel: "内核规则"
                )
            }
        }

        if DualChannelConfigGenerator.builtInAIDomains.contains(where: { q == $0.lowercased() || q.hasSuffix("." + $0.lowercased()) }) {
            return RuleSimulationResult(
                query: input,
                matchedRule: "内置 AI 防护域名清单",
                targetChannel: DualChannelConfigGenerator.aiChannelGroup,
                sourceLabel: "内置 AI 规则"
            )
        }
        if DualChannelConfigGenerator.builtInAIProcesses.contains(where: { q == $0.lowercased() }) {
            return RuleSimulationResult(
                query: input,
                matchedRule: "内置 AI 进程清单",
                targetChannel: DualChannelConfigGenerator.aiChannelGroup,
                sourceLabel: "内置 AI 规则"
            )
        }
        if q.hasSuffix(".cn") || q.hasSuffix(".local") || q.hasSuffix(".lan") {
            return RuleSimulationResult(
                query: input,
                matchedRule: "RULE-SET,china/private-domain",
                targetChannel: "DIRECT",
                sourceLabel: "国内/局域网规则集"
            )
        }
        return RuleSimulationResult(
            query: input,
            matchedRule: "MATCH（兜底规则）",
            targetChannel: DualChannelConfigGenerator.dailyChannelGroup,
            sourceLabel: "默认日常通道"
        )
    }

    func runningAppProcessNames() -> [String] {
        let names = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { $0.executableURL?.lastPathComponent ?? $0.localizedName }
        return Array(Set(names)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    func performDNSLookup(domain: String, type: String = "A") async {
        let cleaned = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let client, !isDNSLookupBusy else { return }
        isDNSLookupBusy = true
        defer { isDNSLookupBusy = false }

        do {
            let resp = try await client.queryDNS(domain: cleaned, type: type)
            let answers = (resp.Answer ?? []).compactMap(\.data)
            let joined = answers.isEmpty ? "无记录 (Status \(resp.Status ?? -1))" : answers.joined(separator: ", ")
            let isFake = answers.contains { $0.hasPrefix("198.18.") || $0.hasPrefix("198.19.") }
            let record = DNSQueryRecord(
                domain: cleaned,
                recordType: type,
                answer: joined,
                upstream: isFake ? "Fake-IP Pool" : "Core DNS",
                isFakeIP: isFake,
                rawPayload: "query \(cleaned) \(type) -> \(joined)"
            )
            dnsQueryLogs.insert(record, at: 0)
            if dnsQueryLogs.count > maxDNSQueryLogs {
                dnsQueryLogs.removeLast(dnsQueryLogs.count - maxDNSQueryLogs)
            }
        } catch {
            showToast("DNS 查询失败：\(error.localizedDescription)", isError: true)
        }
    }

    func clearRecentConnections() {
        recentClosedConnections.removeAll()
    }

    func clearDNSQueryLogs() {
        dnsQueryLogs.removeAll()
    }

    static let defaultCustomRules: [CustomRuleItem] = [
        CustomRuleItem(matchType: .processName, value: "WeChat", target: .direct),
        CustomRuleItem(matchType: .processName, value: "QQ", target: .direct),
        CustomRuleItem(matchType: .processName, value: "Feishu", target: .direct),
        CustomRuleItem(matchType: .domainSuffix, value: "weixin.qq.com", target: .direct),
        CustomRuleItem(matchType: .domainSuffix, value: "qq.com", target: .direct),
        CustomRuleItem(matchType: .domainSuffix, value: "github.com", target: .daily)
    ]

    func restoreDefaultCustomRules() {
        var merged = customRules
        for item in Self.defaultCustomRules {
            let exists = merged.contains {
                $0.matchType == item.matchType && $0.value.caseInsensitiveCompare(item.value) == .orderedSame
            }
            if !exists {
                merged.append(item)
            }
        }
        withAnimation(AetherTheme.springSnappy) {
            customRules = merged
        }
        saveCustomRules()
        showToast("已补充默认直连与常用规则（点击底部「立即应用」生效）")
    }
}
