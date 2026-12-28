import Foundation
import SwiftUI
@preconcurrency import UserNotifications

extension ProxyStore {
    // MARK: - Exit IP Purity Verification + AI Reachability Matrix + IP Drift Guard

    var hasPurityAlert: Bool {
        if let report = purityReport, !report.isIPConsistent {
            return true
        }
        if let score = purityReport?.fraudScore, score > 35 {
            return true
        }
        return false
    }

    /// True when connected with an AI channel active, yet the selected node does not appear to be a US/residential node.
    var aiChannelIsResidentialWarning: Bool {
        guard isConnected, proxyMode != .direct, aiChannelGroupNode != nil else { return false }
        if let report = purityReport {
            return report.countryCode.uppercased() != "US"
        }
        let leaf = aiChannelLeafName
        guard !leaf.isEmpty, leaf != "未选择" else { return false }
        let keywords = ["家宽", "住宅", "ISP", "Static", "静态", "美国", "US", "🇺🇸", "America"]
        return !keywords.contains { leaf.localizedCaseInsensitiveContains($0) }
    }

    var activeProbeProxyPort: Int? {
        guard isConnected, !isTunEnabled, proxyMode != .direct else { return nil }
        return runtimeConfig?.mixedPort ?? StandaloneEngineManager.defaultMixedPort
    }

    func checkExitPurity(includeMatrix: Bool = false, includeClaudeTrace: Bool = true) async {
        guard !isCheckingPurity else { return }
        isCheckingPurity = true
        purityError = nil
        defer { isCheckingPurity = false }

        if let report = await ExitProbeService.probeExitPurity(
            proxyPort: activeProbeProxyPort,
            includeClaudeTrace: includeClaudeTrace
        ) {
            self.purityReport = report
            evaluateIPDrift(report: report)
        } else {
            self.purityError = "检测超时或无法连接出口检测节点"
        }

        if includeMatrix {
            await checkAIMatrix()
        }
    }

    func checkAIMatrix() async {
        guard !isCheckingMatrix else { return }
        isCheckingMatrix = true
        defer { isCheckingMatrix = false }
        self.aiMatrixResults = await ExitProbeService.probeAIMatrix(proxyPort: activeProbeProxyPort)
    }

    func probeAIUnlock(forNode nodeName: String) async {
        guard let client, !probingUnlockNodes.contains(nodeName) else { return }
        probingUnlockNodes.insert(nodeName)
        defer { probingUnlockNodes.remove(nodeName) }

        let report = await ExitProbeService.probeSingleNodeAIUnlock(nodeName: nodeName, client: client)
        nodeUnlockReports[nodeName] = report
        let okCount = report.results.filter(\.reachable).count
        showToast("「\(nodeName)」AI 解锁检测完成：\(okCount)/\(report.results.count) 项可用")
    }

    func formattedIP(_ ip: String) -> String {
        maskIPAddresses ? IPMasker.mask(ip) : ip
    }

    func formattedHost(_ host: String) -> String {
        maskIPAddresses ? IPMasker.maskIfIP(host) : host
    }

    func toggleMaskIPAddresses() {
        withAnimation(AetherTheme.springSnappy) {
            maskIPAddresses.toggle()
        }
        showToast(maskIPAddresses ? "已开启 IP 打码保护" : "已显示完整 IP 地址")
    }

    func runLeakAudit() async {
        guard !isRunningLeakAudit else { return }
        isRunningLeakAudit = true
        defer { isRunningLeakAudit = false }

        await checkExitPurity(includeMatrix: true, includeClaudeTrace: true)

        let session = ExitProbeService.makeProbeSession(proxyPort: activeProbeProxyPort)
        defer { session.finishTasksAndInvalidate() }

        var ipv6Address: String?
        if let url = URL(string: "https://api6.ipify.org?format=text") {
            var req = URLRequest(url: url, timeoutInterval: 4)
            req.httpMethod = "GET"
            if let (data, resp) = try? await session.data(for: req),
               let code = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(code),
               let ipText = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               CIDRMatcher.isValidIPv6(ipText) {
                ipv6Address = ipText
            }
        }

        let insecureCount: Int
        if rulePolicy.enforceTLSValidation {
            insecureCount = 0
        } else if let src = locateSourceSubscriptionPath() {
            insecureCount = await DualChannelConfigGenerator.countInsecureTLSNodes(at: src)
        } else {
            insecureCount = 0
        }

        let dualIsolated: Bool?
        if let report = purityReport, let dailyIP = report.dailyIP, !dailyIP.isEmpty, dailyChannelGroupNode != nil {
            dualIsolated = (dailyIP != (report.claudeIP ?? report.ip))
        } else {
            dualIsolated = nil
        }

        let summary = LeakAuditSummary(
            checkedAt: Date(),
            ipv6Leaked: ipv6Address != nil,
            ipv6Address: ipv6Address,
            ipConsistent: purityReport?.isIPConsistent ?? true,
            fraudScore: purityReport?.fraudScore,
            tunActive: isTunEnabled,
            strictRoute: isStrictRoute,
            snifferActive: isSnifferEnabled,
            dualChannelIsolated: dualIsolated,
            insecureTLSNodeCount: insecureCount
        )
        self.leakAudit = summary
        if summary.ipv6Leaked {
            showToast("检测到 IPv6 连通，建议确认「禁止 IPv6」已开启", isError: true)
        } else if !summary.ipConsistent {
            showToast("体检警告：AI 出口存在 IP 不一致", isError: true)
        } else if insecureCount > 0 {
            showToast("体检通过，但订阅中有 \(insecureCount) 个节点关闭了 TLS 证书校验")
        } else {
            showToast("防泄露体检通过：IPv6 已阻断且出口一致")
        }
    }

    func clearExitHistory() {
        exitHistory.removeAll()
        UserDefaults.standard.removeObject(forKey: exitHistoryKey)
    }

    private func recordExitHistory(report: ExitPurityReport) {
        guard proxyMode != .direct else { return }
        let leaf = aiChannelLeafName
        if let first = exitHistory.first,
           first.ip == report.ip,
           first.nodeName == leaf,
           first.claudeConsistent == report.isIPConsistent,
           Date().timeIntervalSince(first.timestamp) < 600 {
            return
        }
        let rec = ExitHistoryRecord(
            ip: report.ip,
            countryCode: report.countryCode,
            city: report.city,
            organization: report.organization,
            fraudScore: report.fraudScore,
            claudeConsistent: report.isIPConsistent,
            nodeName: leaf
        )
        exitHistory.insert(rec, at: 0)
        if exitHistory.count > maxExitHistoryRecords {
            exitHistory.removeLast(exitHistory.count - maxExitHistoryRecords)
        }
        saveExitHistory()
    }

    private func evaluateIPDrift(report: ExitPurityReport) {
        // Never treat Direct mode local ISP IP as an AI exit drift or overwrite the baseline
        guard proxyMode != .direct else { return }

        recordExitHistory(report: report)

        let currentIP = report.claudeIP ?? report.ip
        defer {
            lastVerifiedAIExitIP = currentIP
            UserDefaults.standard.set(currentIP, forKey: lastAIExitIPKey)
        }

        guard ipDriftGuardEnabled else { return }

        if !report.isIPConsistent {
            let msg = "AI 出口 IP 不一致：IPPure(\(formattedIP(report.ip))) ≠ Claude(\(formattedIP(report.claudeIP ?? "?")))"
            showToast(msg, isError: true)
            postLocalNotification(title: "Aether 出口一致性告警", body: msg)
        } else if let prev = lastVerifiedAIExitIP, !prev.isEmpty, prev != currentIP {
            let msg = "AI 出口 IP 已变化：\(formattedIP(prev)) → \(formattedIP(currentIP))"
            showToast(msg, isError: true)
            postLocalNotification(title: "Aether AI 出口飘移提醒", body: msg)
        }
    }

    private func postLocalNotification(title: String, body: String) {
        // Guard against running via `swift run` without an .app bundle identifier
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            try? await center.add(req)
        }
    }
}
