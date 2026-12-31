import Foundation
import Security
import Darwin

/// Manages Aether's own standalone Mihomo engine when running independently of Clash Verge.
final class StandaloneEngineManager: @unchecked Sendable {
    static var socketPath: String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Aether/run/mihomo.sock").path
    }
    static let defaultMixedPort = 7890
    static let maxSubscriptionBytes = 10 * 1024 * 1024 // 10 MB safety cap

    let appSupportDir: URL
    let profilesDir: URL
    let runtimeDir: URL
    let runDir: URL

    private var process: Process?
    private var activeCoreKind: CoreKind = .mihomo
    private var activeControllerEndpoint: ControllerEndpoint?
    private var activeMixedPort: Int = defaultMixedPort
    private var activeNetworkService: String?
    private let lock = NSLock()

    static func generateControllerSecret() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func pickAvailableLoopbackPort(preferred: Int = 19097) -> Int {
        func isFree(_ port: Int) -> Bool {
            let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { return false }
            defer { Darwin.close(fd) }
            var reuse: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = UInt16(port).bigEndian
            addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
            return withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                }
            }
        }
        if isFree(preferred) { return preferred }
        for candidate in 19098...19140 where isFree(candidate) {
            return candidate
        }
        return preferred
    }

    private static let appliedProxyPortKey = "aether.standaloneProxyAppliedPort"
    private static let appliedProxyServiceKey = "aether.standaloneProxyAppliedService"

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.appSupportDir = base.appendingPathComponent("Aether", isDirectory: true)
        self.profilesDir = appSupportDir.appendingPathComponent("profiles", isDirectory: true)
        self.runtimeDir = appSupportDir.appendingPathComponent("runtime", isDirectory: true)
        self.runDir = appSupportDir.appendingPathComponent("run", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: profilesDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: profilesDir.path)
        try? FileManager.default.createDirectory(
            at: runtimeDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: runtimeDir.path)
        try? FileManager.default.createDirectory(
            at: runDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: runDir.path)
    }

    /// Detects and clears orphaned macOS system proxy left behind if a previous Standalone session crashed (`kill -9`).
    @discardableResult
    func healOrphanSystemProxyIfNeeded() -> Bool {
        let ud = UserDefaults.standard
        let stalePort = ud.integer(forKey: Self.appliedProxyPortKey)
        guard stalePort > 0, !isRunning else { return false }
        let staleService = ud.string(forKey: Self.appliedProxyServiceKey)
        SystemMetrics.setSystemProxy(enabled: false, port: stalePort, service: staleService)
        ud.removeObject(forKey: Self.appliedProxyPortKey)
        ud.removeObject(forKey: Self.appliedProxyServiceKey)
        return true
    }

    /// Finds an available binary for the specified core kind (updated managed core > bundled > system).
    func findCoreBinary(for kind: CoreKind = .mihomo) -> String? {
        CoreBinaryManager.resolveBinaryPath(for: kind)
    }

    var currentCoreKind: CoreKind {
        lock.withLock { activeCoreKind }
    }

    var currentControllerEndpoint: ControllerEndpoint? {
        lock.withLock { activeControllerEndpoint }
    }

    /// Imports a local YAML/YML profile file safely into Aether's profiles directory after safe YAML validation.
    func importLocalYAMLFile(from sourceURL: URL, customName: String? = nil) async throws -> SubscriptionProfile {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        let data = try Data(contentsOf: sourceURL)
        guard !data.isEmpty else {
            throw NSError(domain: "Aether", code: 2, userInfo: [NSLocalizedDescriptionKey: "所选 YAML 文件为空"])
        }
        guard data.count <= Self.maxSubscriptionBytes else {
            throw NSError(domain: "Aether", code: 413, userInfo: [NSLocalizedDescriptionKey: "配置文件超过 10 MB 安全上限"])
        }

        let id = UUID()
        let dest = profilesDir.appendingPathComponent("\(id.uuidString).yaml")
        try data.write(to: dest, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dest.path)

        // Validate YAML structure & reject arbitrary Ruby object gadgets / non-Clash files before accepting
        do {
            try await DualChannelConfigGenerator.validateSubscriptionYAML(at: dest.path)
        } catch {
            try? FileManager.default.removeItem(at: dest)
            throw error
        }

        let baseName = customName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = (baseName?.isEmpty == false)
            ? baseName!
            : sourceURL.deletingPathExtension().lastPathComponent
        return SubscriptionProfile(
            id: id,
            name: finalName.isEmpty ? "本地配置" : finalName,
            url: "",
            localPath: dest.path,
            updatedAt: Date()
        )
    }

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return process?.isRunning == true
    }

    private final class HTTPSOnlyRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            if let url = request.url, StandaloneEngineManager.isHTTPSURL(url) {
                completionHandler(request)
            } else {
                completionHandler(nil)
                task.cancel()
            }
        }
    }

    static func isHTTPSURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && !(url.host?.isEmpty ?? true)
    }

    private static func makeEphemeralSubscriptionSession(proxyPort: Int?, delegate: URLSessionTaskDelegate) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 35
        if let port = proxyPort {
            cfg.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: true,
                kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPPort as String: port,
                kCFNetworkProxiesHTTPSEnable as String: true,
                kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPSPort as String: port
            ]
        }
        return URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
    }

    func downloadSubscription(
        name: String,
        urlString: String,
        existingID: UUID? = nil,
        proxyPortFallback: Int? = nil
    ) async throws -> SubscriptionProfile {
        let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmedURL),
              Self.isHTTPSURL(url) else {
            throw NSError(domain: "Aether", code: 1, userInfo: [NSLocalizedDescriptionKey: "为防止订阅被中间人劫持，仅支持 https:// 加密订阅链接"])
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("clash.meta/v1.19", forHTTPHeaderField: "User-Agent")

        let redirectDelegate = HTTPSOnlyRedirectDelegate()
        let data: Data
        let resp: URLResponse
        do {
            let directSession = Self.makeEphemeralSubscriptionSession(proxyPort: nil, delegate: redirectDelegate)
            defer { directSession.finishTasksAndInvalidate() }
            (data, resp) = try await directSession.data(for: req)
        } catch {
            if let port = proxyPortFallback {
                let proxySession = Self.makeEphemeralSubscriptionSession(proxyPort: port, delegate: redirectDelegate)
                defer { proxySession.finishTasksAndInvalidate() }
                (data, resp) = try await proxySession.data(for: req)
            } else {
                throw error
            }
        }
        var upload: Int64 = 0
        var download: Int64 = 0
        var total: Int64 = 0
        var expire: Int64 = 0

        if let http = resp as? HTTPURLResponse {
            if let finalURL = http.url, !Self.isHTTPSURL(finalURL) {
                throw NSError(domain: "Aether", code: 403, userInfo: [NSLocalizedDescriptionKey: "订阅重定向到非 HTTPS 地址，已拒绝下载"])
            }
            guard (200..<300).contains(http.statusCode) else {
                throw NSError(domain: "Aether", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "下载订阅失败 (HTTP \(http.statusCode))"])
            }
            if let userinfo = http.value(forHTTPHeaderField: "Subscription-Userinfo")
                ?? http.value(forHTTPHeaderField: "subscription-userinfo") {
                let parsed = Self.parseUserinfo(userinfo)
                upload = parsed.upload
                download = parsed.download
                total = parsed.total
                expire = parsed.expire
            }
        }
        guard !data.isEmpty else {
            throw NSError(domain: "Aether", code: 2, userInfo: [NSLocalizedDescriptionKey: "订阅返回内容为空"])
        }
        guard data.count <= Self.maxSubscriptionBytes else {
            throw NSError(domain: "Aether", code: 413, userInfo: [NSLocalizedDescriptionKey: "订阅文件超过 10 MB 安全上限，已拒绝写入"])
        }
        let id = existingID ?? UUID()
        let fileURL = profilesDir.appendingPathComponent("\(id.uuidString).yaml")
        let tmpURL = profilesDir.appendingPathComponent(".\(id.uuidString).\(UUID().uuidString).tmp.yaml")
        try data.write(to: tmpURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmpURL.path)

        // Validate YAML structure BEFORE replacing any existing working subscription profile
        do {
            try await DualChannelConfigGenerator.validateSubscriptionYAML(at: tmpURL.path)
        } catch {
            try? FileManager.default.removeItem(at: tmpURL)
            throw NSError(domain: "Aether", code: 422, userInfo: [
                NSLocalizedDescriptionKey: "订阅返回内容校验失败，已保留原有本地配置（\(error.localizedDescription)）"
            ])
        }

        if FileManager.default.fileExists(atPath: fileURL.path) {
            _ = try FileManager.default.replaceItemAt(fileURL, withItemAt: tmpURL)
        } else {
            try FileManager.default.moveItem(at: tmpURL, to: fileURL)
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return SubscriptionProfile(
            id: id,
            name: trimmedName.isEmpty ? (url.host ?? "订阅") : trimmedName,
            url: trimmedURL,
            localPath: fileURL.path,
            updatedAt: Date(),
            uploadBytes: upload,
            downloadBytes: download,
            totalBytes: total,
            expireTimestamp: expire
        )
    }

    static func parseUserinfo(_ header: String) -> (upload: Int64, download: Int64, total: Int64, expire: Int64) {
        var up: Int64 = 0, down: Int64 = 0, total: Int64 = 0, exp: Int64 = 0
        for part in header.split(separator: ";") {
            let kv = part.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1)
            guard kv.count == 2, let val = Int64(kv[1].trimmingCharacters(in: .whitespaces)) else { continue }
            switch kv[0].lowercased() {
            case "upload": up = val
            case "download": down = val
            case "total": total = val
            case "expire": exp = val
            default: break
            }
        }
        return (up, down, total, exp)
    }

    /// Auto-imports the active remote subscription (URL + traffic usage) from existing Clash Verge profiles.yaml if present.
    func importActiveRemoteSubscriptionIfAvailable() async -> SubscriptionProfile? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let vergeDir = home.appendingPathComponent("Library/Application Support/io.github.clash-verge-rev.clash-verge-rev")
        let profilesYAML = vergeDir.appendingPathComponent("profiles.yaml")
        guard FileManager.default.fileExists(atPath: profilesYAML.path) else { return nil }

        let ruby = #"""
# encoding: utf-8
require 'yaml'
require 'json'
require 'date'
require 'time'
raw = File.read(ARGV[0], encoding: 'UTF-8')
p = YAML.safe_load(raw, permitted_classes: [Symbol, Date, Time], aliases: true)
exit 1 unless p.is_a?(Hash)
cur = p["current"]
item = (p["items"] || []).find { |x| x["uid"] == cur && x["type"] == "remote" }
item ||= (p["items"] || []).find { |x| x["type"] == "remote" && x["url"] }
exit 1 unless item
extra = item["extra"] || {}
puts JSON.generate({
  "name" => item["name"] || "默认订阅",
  "url" => item["url"] || "",
  "file" => item["file"] || "",
  "updated" => item["updated"] || 0,
  "upload" => extra["upload"] || 0,
  "download" => extra["download"] || 0,
  "total" => extra["total"] || 0,
  "expire" => extra["expire"] || 0
})
"""#
        guard let result = try? await ProcessRunner.run(executable: "/usr/bin/ruby", arguments: ["-EUTF-8:UTF-8", "-e", ruby, profilesYAML.path]),
              result.status == 0,
              let data = result.stdout.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fileName = obj["file"] as? String, !fileName.isEmpty else {
            return nil
        }

        let srcFile = vergeDir.appendingPathComponent("profiles").appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: srcFile.path) else { return nil }

        let id = UUID()
        let dest = profilesDir.appendingPathComponent("\(id.uuidString).yaml")
        try? FileManager.default.removeItem(at: dest)
        try? FileManager.default.copyItem(at: srcFile, to: dest)

        let updatedTs = (obj["updated"] as? NSNumber)?.doubleValue ?? 0
        return SubscriptionProfile(
            id: id,
            name: (obj["name"] as? String) ?? "默认订阅",
            url: (obj["url"] as? String) ?? "",
            localPath: dest.path,
            updatedAt: updatedTs > 0 ? Date(timeIntervalSince1970: updatedTs) : Date(),
            uploadBytes: (obj["upload"] as? NSNumber)?.int64Value ?? 0,
            downloadBytes: (obj["download"] as? NSNumber)?.int64Value ?? 0,
            totalBytes: (obj["total"] as? NSNumber)?.int64Value ?? 0,
            expireTimestamp: (obj["expire"] as? NSNumber)?.int64Value ?? 0
        )
    }

    /// Finds any remote YAML profile inside Clash Verge profiles directory as a fallback source.
    func discoverFallbackClashVergeProfilePath() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let profilesDir = home.appendingPathComponent("Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/profiles")
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: profilesDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        let yamls = items.filter { $0.pathExtension.lowercased() == "yaml" || $0.pathExtension.lowercased() == "yml" }
        let sorted = yamls.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da > db
        }
        return sorted.first?.path
    }

    /// Imports an existing Clash Verge merged config if present.
    func importClashVergeRuntimeIfAvailable() -> SubscriptionProfile? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let vergeMerged = home
            .appendingPathComponent("Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/clash-verge.yaml")
        guard FileManager.default.fileExists(atPath: vergeMerged.path) else { return nil }
        let dest = profilesDir.appendingPathComponent("imported-clash-verge.yaml")
        try? FileManager.default.removeItem(at: dest)
        try? FileManager.default.copyItem(at: vergeMerged, to: dest)
        return SubscriptionProfile(
            name: "已导入 · 本机配置",
            url: "",
            localPath: dest.path,
            updatedAt: Date()
        )
    }

    @discardableResult
    func start(
        profilePath: String,
        enableSystemProxy: Bool = true,
        customRules: [CustomRuleItem] = [],
        policy: RulePolicySettings = RulePolicySettings(),
        coreKind: CoreKind = .mihomo
    ) async throws -> ControllerEndpoint {
        guard let binary = findCoreBinary(for: coreKind) else {
            let hint = (coreKind == .concord)
                ? "未安装 Concord 内核（请在「内核与订阅」页点击下载 Concord）"
                : "未找到 mihomo 内核（请安装或在线更新 Mihomo 内核）"
            throw NSError(domain: "Aether", code: 404, userInfo: [NSLocalizedDescriptionKey: hint])
        }

        stop(restoreSystemProxy: false)

        let port = (1024...65535).contains(policy.mixedPort) ? policy.mixedPort : Self.defaultMixedPort
        let ctlPort = Self.pickAvailableLoopbackPort()
        let ctlSecret = Self.generateControllerSecret()
        let endpoint: ControllerEndpoint = (coreKind == .concord)
            ? .http(host: "127.0.0.1", port: ctlPort, secret: ctlSecret)
            : .unixSocket(Self.socketPath)

        // Fail-closed: always generate hardened config matching the selected core engine
        let dual = try await DualChannelConfigGenerator.generateConfigYAML(
            fromSourceProfilePath: profilePath,
            socketPath: Self.socketPath,
            customRules: customRules,
            policy: policy,
            enableTun: false,
            coreKind: coreKind,
            httpControllerAddress: (coreKind == .concord) ? "127.0.0.1:\(ctlPort)" : nil,
            controllerSecret: (coreKind == .concord) ? ctlSecret : nil
        )
        let generatedYAML = (coreKind == .concord) ? dual : prepareStandaloneYAML(dual, mixedPort: port)

        let runtimeConfigURL = runtimeDir.appendingPathComponent("config.yaml")
        try generatedYAML.write(to: runtimeConfigURL, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: runtimeConfigURL.path)

        syncAssetsIfNeeded()
        try? FileManager.default.createDirectory(
            at: runDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: runDir.path)
        try? FileManager.default.removeItem(atPath: Self.socketPath)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binary)
        if coreKind == .concord {
            // Concord `run -d <dir>` reads `<dir>/config.yaml` directly without copying over itself
            proc.arguments = [
                "run",
                "-d", runtimeDir.path
            ]
        } else {
            proc.arguments = [
                "-d", runtimeDir.path,
                "-f", runtimeConfigURL.path,
                "-ext-ctl-unix", Self.socketPath
            ]
        }
        var env = ProcessInfo.processInfo.environment
        env["SAFE_PATHS"] = runtimeDir.path
        proc.environment = env
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()

        let svc = SystemMetrics.primaryNetworkService()
        lock.withLock {
            process = proc
            activeCoreKind = coreKind
            activeControllerEndpoint = endpoint
            activeMixedPort = port
            activeNetworkService = svc
        }

        if enableSystemProxy {
            UserDefaults.standard.set(port, forKey: Self.appliedProxyPortKey)
            UserDefaults.standard.set(svc, forKey: Self.appliedProxyServiceKey)
            await SystemMetrics.setSystemProxyAsync(enabled: true, port: port, service: svc)
        }
        return endpoint
    }

    func stop(restoreSystemProxy: Bool = true) {
        let (p, port, svc): (Process?, Int, String?) = lock.withLock {
            let cur = process
            process = nil
            activeControllerEndpoint = nil
            return (cur, activeMixedPort, activeNetworkService)
        }

        if let p, p.isRunning {
            p.terminate()
            p.waitUntilExit()
        }
        try? FileManager.default.removeItem(atPath: Self.socketPath)
        if restoreSystemProxy {
            SystemMetrics.setSystemProxy(enabled: false, port: port, service: svc)
            UserDefaults.standard.removeObject(forKey: Self.appliedProxyPortKey)
            UserDefaults.standard.removeObject(forKey: Self.appliedProxyServiceKey)
        }
    }

    /// Toggles macOS system proxy cleanly on the exact tracked network service (avoiding stale proxies on old interfaces).
    func setSystemProxyEnabled(_ enabled: Bool, port overridePort: Int? = nil) async {
        let (currentPort, oldService): (Int, String?) = lock.withLock {
            let p = overridePort ?? activeMixedPort
            activeMixedPort = p
            return (p, activeNetworkService)
        }

        if !enabled {
            if let oldService {
                await SystemMetrics.setSystemProxyAsync(enabled: false, port: currentPort, service: oldService)
            }
            let currentPrimary = SystemMetrics.primaryNetworkService()
            if currentPrimary != oldService {
                await SystemMetrics.setSystemProxyAsync(enabled: false, port: currentPort, service: currentPrimary)
            }
            UserDefaults.standard.removeObject(forKey: Self.appliedProxyPortKey)
            UserDefaults.standard.removeObject(forKey: Self.appliedProxyServiceKey)
        } else {
            let newService = SystemMetrics.primaryNetworkService()
            if let oldService, oldService != newService {
                await SystemMetrics.setSystemProxyAsync(enabled: false, port: currentPort, service: oldService)
            }
            lock.withLock { activeNetworkService = newService }
            UserDefaults.standard.set(currentPort, forKey: Self.appliedProxyPortKey)
            UserDefaults.standard.set(newService, forKey: Self.appliedProxyServiceKey)
            await SystemMetrics.setSystemProxyAsync(enabled: true, port: currentPort, service: newService)
        }
    }

    /// Called on macOS network interface transitions (e.g., Ethernet ↔ Wi-Fi): cleanly migrates system proxy.
    func migrateSystemProxyIfNetworkChanged(proxyEnabled: Bool) async {
        guard isRunning, proxyEnabled else { return }
        let (port, oldService): (Int, String?) = lock.withLock { (activeMixedPort, activeNetworkService) }
        let newService = SystemMetrics.primaryNetworkService()
        guard let oldService, oldService != newService else { return }
        await SystemMetrics.setSystemProxyAsync(enabled: false, port: port, service: oldService)
        lock.withLock { activeNetworkService = newService }
        UserDefaults.standard.set(port, forKey: Self.appliedProxyPortKey)
        UserDefaults.standard.set(newService, forKey: Self.appliedProxyServiceKey)
        await SystemMetrics.setSystemProxyAsync(enabled: true, port: port, service: newService)
    }

    private func prepareStandaloneYAML(_ yaml: String, mixedPort: Int) -> String {
        var lines = yaml.components(separatedBy: .newlines)
        var hasMixedPort = false
        var hasExtUnix = false
        var inTun = false

        for i in lines.indices {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("mixed-port:") {
                lines[i] = "mixed-port: \(mixedPort)"
                hasMixedPort = true
            } else if trimmed.hasPrefix("external-controller-unix:") {
                lines[i] = "external-controller-unix: \(Self.socketPath)"
                hasExtUnix = true
            } else if trimmed == "tun:" {
                inTun = true
            } else if inTun {
                if !lines[i].hasPrefix(" ") && !lines[i].hasPrefix("\t") && !trimmed.isEmpty {
                    inTun = false
                } else if trimmed.hasPrefix("enable:") {
                    lines[i] = "  enable: false"
                }
            }
        }

        if !hasMixedPort {
            lines.insert("mixed-port: \(mixedPort)", at: 0)
        }
        if !hasExtUnix {
            lines.insert("external-controller-unix: \(Self.socketPath)", at: 0)
        }
        return lines.joined(separator: "\n")
    }

    private func syncAssetsIfNeeded() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let sources = [
            URL(fileURLWithPath: "/Library/Application Support/Aether/runtime"),
            home.appendingPathComponent("Library/Application Support/io.github.clash-verge-rev.clash-verge-rev")
        ]
        for dir in sources {
            for sub in ["ruleset", "proxy_providers", "Country.mmdb", "geoip.dat", "geosite.dat"] {
                let src = dir.appendingPathComponent(sub)
                let dst = runtimeDir.appendingPathComponent(sub)
                if FileManager.default.fileExists(atPath: src.path),
                   !FileManager.default.fileExists(atPath: dst.path) {
                    try? FileManager.default.createSymbolicLink(at: dst, withDestinationURL: src)
                }
            }
        }
    }
}
