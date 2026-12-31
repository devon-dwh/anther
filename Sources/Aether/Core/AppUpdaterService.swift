import AppKit
import CryptoKit
import Foundation
import Observation

struct AppReleaseInfo: Equatable, Identifiable, Sendable {
    var id: String { tagName }
    let tagName: String
    let version: String
    let htmlURL: URL
    let zipDownloadURL: URL
    let sha256DownloadURL: URL?
    let releaseNotes: String
}

enum AppUpdateStatus: Equatable {
    case idle
    case checking
    case upToDate
    case available(AppReleaseInfo)
    case downloading(version: String, progress: Double)
    case verifying(version: String)
    case readyToRestart(AppReleaseInfo)
    case installing(version: String)
    case failed(String)
}

private struct StagedUpdateInfo: Sendable {
    let release: AppReleaseInfo
    let newAppURL: URL
    let stageBase: URL
}

/// 零依赖原生自动更新服务（参考 Vein 升级架构）：
/// GitHub Releases API + CryptoKit SHA-256 强制校验 + 代码签名/Team ID 校验 + 原子替换重启脚本（失败自动回滚）。
@MainActor
@Observable
final class AppUpdaterService {
    nonisolated static let repoOwner = "devon-dwh"
    nonisolated static let repoName = "anther"
    nonisolated static let trustedRepoPrefixes: [String] = [
        "/devon-dwh/anther/releases",
        "/devon-dwh/aether/releases"
    ]
    nonisolated static let latestReleaseAPI = URL(string: "https://api.github.com/repos/\(repoOwner)/\(repoName)/releases/latest")!
    nonisolated static let releasesPageURL = URL(string: "https://github.com/\(repoOwner)/\(repoName)/releases")!

    private(set) var status: AppUpdateStatus = .idle
    var autoCheckEnabled: Bool {
        didSet {
            UserDefaults.standard.set(autoCheckEnabled, forKey: autoCheckKey)
            if autoCheckEnabled {
                if scheduledCheckTimer == nil {
                    start()
                }
                if case .available(let release) = status, canSelfReplaceCurrentBundle {
                    downloadAndStage(release, silent: true)
                }
            } else {
                initialCheckWorkItem?.cancel()
                initialCheckWorkItem = nil
                scheduledCheckTimer?.invalidate()
                scheduledCheckTimer = nil
            }
        }
    }

    @ObservationIgnored var onStatusToast: ((String, Bool) -> Void)?
    @ObservationIgnored var onBeforeRelaunchTerminate: (() -> Void)?
    @ObservationIgnored var proxyPortProvider: (@MainActor () -> Int?)?

    @ObservationIgnored private let autoCheckKey = "com.jisoo.aether.autoCheckUpdates"
    @ObservationIgnored private let lastCheckKey = "com.jisoo.aether.lastUpdateCheckTimestamp"
    @ObservationIgnored private let skippedVersionKey = "com.jisoo.aether.skippedUpdateVersion"
    @ObservationIgnored private let checkInterval: TimeInterval = 2 * 3600

    @ObservationIgnored private var scheduledCheckTimer: Timer?
    @ObservationIgnored private var initialCheckWorkItem: DispatchWorkItem?
    @ObservationIgnored private var activeDownloadSession: URLSession?
    @ObservationIgnored private var activeDownloadTask: URLSessionDownloadTask?
    @ObservationIgnored private var downloadDelegate: AetherDownloadDelegate?
    @ObservationIgnored private var stagedUpdate: StagedUpdateInfo?

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "2.3.5"
    }

    var expectedBundleID: String {
        Bundle.main.bundleIdentifier ?? "com.jisoo.aether"
    }

    var availableRelease: AppReleaseInfo? {
        if case .available(let info) = status { return info }
        return nil
    }

    var readyRelease: AppReleaseInfo? {
        if case .readyToRestart(let info) = status { return info }
        return nil
    }

    /// 判断当前运行的 `.app` 包是否支持原地原子替换（排除 DMG 只读卷、调试二进制与无证书 Ad-hoc 签名）。
    var canSelfReplaceCurrentBundle: Bool {
        let bundlePath = Bundle.main.bundlePath
        guard bundlePath.hasSuffix(".app") else { return false }
        if bundlePath.hasPrefix("/Volumes/") { return false }
        let parentDir = URL(fileURLWithPath: bundlePath).deletingLastPathComponent().path
        guard FileManager.default.isWritableFile(atPath: parentDir) else { return false }
        return Self.readSigningTeamID(forAppAt: bundlePath) != nil
    }

    init() {
        if UserDefaults.standard.object(forKey: autoCheckKey) == nil {
            self.autoCheckEnabled = true
        } else {
            self.autoCheckEnabled = UserDefaults.standard.bool(forKey: autoCheckKey)
        }
        Self.cleanupStaleUpdateDirectories()
    }

    func start() {
        guard autoCheckEnabled else { return }

        initialCheckWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.checkForUpdatesIfDue()
            }
        }
        initialCheckWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0, execute: work)

        scheduledCheckTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: checkInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.checkForUpdatesIfDue()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        scheduledCheckTimer = timer
    }

    func stop() {
        initialCheckWorkItem?.cancel()
        initialCheckWorkItem = nil
        scheduledCheckTimer?.invalidate()
        scheduledCheckTimer = nil
        activeDownloadTask?.cancel()
        activeDownloadTask = nil
        activeDownloadSession?.invalidateAndCancel()
        activeDownloadSession = nil
        downloadDelegate = nil
    }

    func checkForUpdatesIfDue() {
        guard autoCheckEnabled else { return }
        let last = UserDefaults.standard.double(forKey: lastCheckKey)
        let now = Date().timeIntervalSince1970
        guard now - last >= checkInterval else { return }
        checkForUpdates(userInitiated: false)
    }

    func skipVersion(_ version: String) {
        UserDefaults.standard.set(version, forKey: skippedVersionKey)
        status = .idle
    }

    func checkForUpdates(userInitiated: Bool) {
        switch status {
        case .checking, .downloading, .verifying, .installing:
            return
        case .readyToRestart:
            if !userInitiated { return }
        default:
            break
        }

        if userInitiated {
            status = .checking
        }

        let currentVer = currentVersion
        let skippedVer = UserDefaults.standard.string(forKey: skippedVersionKey)
        let fallbackProxyPort = proxyPortProvider?()

        Task.detached(priority: .utility) {
            let result = await Self.fetchLatestRelease(proxyPortFallback: fallbackProxyPort)
            await MainActor.run { [weak self] in
                guard let self else { return }
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: self.lastCheckKey)

                switch result {
                case .success(let release):
                    if Self.isVersion(release.version, newerThan: currentVer) {
                        if let staged = self.stagedUpdate,
                           staged.release.version == release.version,
                           FileManager.default.fileExists(atPath: staged.newAppURL.path) {
                            self.status = .readyToRestart(staged.release)
                            return
                        }

                        if !userInitiated && skippedVer == release.version {
                            self.status = .idle
                        } else if self.autoCheckEnabled && self.canSelfReplaceCurrentBundle {
                            self.downloadAndStage(release, silent: !userInitiated)
                        } else {
                            self.status = .available(release)
                            if userInitiated {
                                self.onStatusToast?("发现新版本 v\(release.version)", false)
                            }
                        }
                    } else {
                        self.clearStagedUpdate()
                        self.status = userInitiated ? .upToDate : .idle
                        if userInitiated {
                            self.onStatusToast?("已是最新版本 v\(currentVer)", false)
                            Task { [weak self] in
                                try? await Task.sleep(for: .seconds(3.0))
                                if case .upToDate = self?.status {
                                    self?.status = .idle
                                }
                            }
                        }
                    }

                case .failure(let message):
                    if let staged = self.stagedUpdate, FileManager.default.fileExists(atPath: staged.newAppURL.path) {
                        self.status = .readyToRestart(staged.release)
                    } else if userInitiated {
                        self.status = .failed(message)
                        self.onStatusToast?(message, true)
                    } else if case .checking = self.status {
                        self.status = .idle
                    }
                }
            }
        }
    }

    /// 后台下载、SHA-256 校验、代码签名校验并暂存新版本，就绪后等待用户点击「重启更新」。
    func downloadAndStage(_ release: AppReleaseInfo, silent: Bool = false, usingProxyPort: Int? = nil) {
        if let staged = stagedUpdate,
           staged.release.version == release.version,
           FileManager.default.fileExists(atPath: staged.newAppURL.path) {
            status = .readyToRestart(staged.release)
            return
        }

        guard canSelfReplaceCurrentBundle else {
            if !silent {
                NSWorkspace.shared.open(release.htmlURL)
                let msg = "当前运行位置不支持原地替换，已打开发布页"
                status = .failed(msg)
                onStatusToast?(msg, true)
            } else {
                status = .available(release)
            }
            return
        }

        guard Self.isTrustedGitHubReleaseURL(release.zipDownloadURL),
              let shaURL = release.sha256DownloadURL,
              Self.isTrustedGitHubReleaseURL(shaURL) else {
            let msg = "更新来源或校验文件不安全，已中止下载"
            status = silent ? .available(release) : .failed(msg)
            if !silent { onStatusToast?(msg, true) }
            return
        }

        clearStagedUpdate()
        status = .downloading(version: release.version, progress: 0.02)

        let stageBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("AetherUpdate-\(UUID().uuidString)", isDirectory: true)
        let localZipURL = stageBase.appendingPathComponent("Aether-\(release.version).zip")

        let delegate = AetherDownloadDelegate(
            destinationStageDir: stageBase,
            destinationZipURL: localZipURL,
            onProgress: { [weak self] fraction in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if case .downloading(let ver, _) = self.status {
                        self.status = .downloading(version: ver, progress: min(max(fraction, 0.02), 0.99))
                    }
                }
            },
            onFinish: { [weak self] savedZipURL, error in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.activeDownloadTask = nil
                    self.activeDownloadSession?.finishTasksAndInvalidate()
                    self.activeDownloadSession = nil
                    self.downloadDelegate = nil

                    if let error {
                        try? FileManager.default.removeItem(at: stageBase)
                        // In non-TUN standalone mode, retry once via local proxy port if direct GitHub download failed
                        if usingProxyPort == nil, let fallbackPort = self.proxyPortProvider?() {
                            self.downloadAndStage(release, silent: silent, usingProxyPort: fallbackPort)
                            return
                        }
                        let msg = "下载更新失败：\(error.localizedDescription)"
                        self.status = silent ? .available(release) : .failed(msg)
                        if !silent { self.onStatusToast?(msg, true) }
                        return
                    }
                    guard let savedZipURL else {
                        try? FileManager.default.removeItem(at: stageBase)
                        let msg = "下载文件为空"
                        self.status = silent ? .available(release) : .failed(msg)
                        if !silent { self.onStatusToast?(msg, true) }
                        return
                    }

                    self.verifyAndStageUpdate(release: release, localZipURL: savedZipURL, stageBase: stageBase, silent: silent)
                }
            }
        )

        self.downloadDelegate = delegate
        let cfg = Self.makeEphemeralConfiguration(timeout: 30, proxyPort: usingProxyPort)
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        self.activeDownloadSession = session
        var req = URLRequest(url: release.zipDownloadURL)
        req.setValue("Aether/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: req)
        self.activeDownloadTask = task
        task.resume()
    }

    private func verifyAndStageUpdate(release: AppReleaseInfo, localZipURL: URL, stageBase: URL, silent: Bool) {
        status = .verifying(version: release.version)

        let targetAppPath = Bundle.main.bundlePath
        let expectedBID = expectedBundleID
        let fallbackProxyPort = proxyPortProvider?()

        Task.detached(priority: .utility) {
            do {
                guard let shaURL = release.sha256DownloadURL,
                      Self.isTrustedGitHubReleaseURL(shaURL) else {
                    throw UpdaterError.missingChecksum
                }
                let expectedHash = try await Self.fetchExpectedSHA256(from: shaURL, proxyPortFallback: fallbackProxyPort)
                let actualHash = try Self.computeFileSHA256(at: localZipURL)
                guard expectedHash.lowercased() == actualHash.lowercased() else {
                    throw UpdaterError.checksumMismatch
                }

                let extractDir = stageBase.appendingPathComponent("extracted", isDirectory: true)
                try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

                let unzip = try ProcessRunner.runSync(
                    executable: "/usr/bin/ditto",
                    arguments: ["-x", "-k", localZipURL.path, extractDir.path]
                )
                guard unzip.status == 0 else {
                    throw UpdaterError.extractFailed
                }

                guard let newAppURL = Self.findAppBundle(in: extractDir) else {
                    throw UpdaterError.appNotFoundInArchive
                }

                let plistURL = newAppURL.appendingPathComponent("Contents/Info.plist")
                guard let plistData = try? Data(contentsOf: plistURL),
                      let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
                      let bundleID = plist["CFBundleIdentifier"] as? String,
                      bundleID == expectedBID else {
                    throw UpdaterError.invalidBundleMetadata
                }

                try Self.verifyCodeSignature(newAppURL: newAppURL, currentAppPath: targetAppPath)

                try? FileManager.default.removeItem(at: localZipURL)

                let staged = StagedUpdateInfo(release: release, newAppURL: newAppURL, stageBase: stageBase)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.stagedUpdate = staged
                    self.status = .readyToRestart(release)
                    self.onStatusToast?("v\(release.version) 已就绪，点击「重启更新」即可升级", false)
                }
            } catch {
                try? FileManager.default.removeItem(at: stageBase)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    let msg = "更新校验失败：\(error.localizedDescription)"
                    self.status = silent ? .available(release) : .failed(msg)
                    if !silent { self.onStatusToast?(msg, true) }
                }
            }
        }
    }

    /// 用户点击「重启更新」后再次校验签名，启动独立原子替换脚本并退出当前进程，完成平滑升级。
    func applyStagedUpdateAndRestart() {
        guard let staged = stagedUpdate else {
            if let release = availableRelease {
                downloadAndStage(release, silent: false)
            }
            return
        }

        guard FileManager.default.fileExists(atPath: staged.newAppURL.path) else {
            let release = staged.release
            clearStagedUpdate()
            downloadAndStage(release, silent: false)
            return
        }

        status = .installing(version: staged.release.version)

        let targetAppPath = Bundle.main.bundlePath
        let currentPID = ProcessInfo.processInfo.processIdentifier

        Task.detached(priority: .userInitiated) {
            do {
                try Self.verifyCodeSignature(newAppURL: staged.newAppURL, currentAppPath: targetAppPath)

                let scriptURL = staged.stageBase.appendingPathComponent("apply_update.sh")
                let backupPath = staged.stageBase.appendingPathComponent("Aether-backup.app").path
                let scriptContent = """
                #!/bin/sh
                set -e
                OLD_PID="$1"
                TARGET_APP="$2"
                NEW_APP="$3"
                BACKUP_APP="$4"
                STAGE_DIR="$5"

                i=0
                while kill -0 "$OLD_PID" 2>/dev/null && [ $i -lt 75 ]; do
                    sleep 0.2
                    i=$((i + 1))
                done

                # 若旧进程在 15 秒后仍未退出，坚决中止覆盖避免损坏正在运行的应用包
                if kill -0 "$OLD_PID" 2>/dev/null; then
                    exit 1
                fi

                if [ -d "$TARGET_APP" ]; then
                    mv "$TARGET_APP" "$BACKUP_APP"
                fi

                if mv "$NEW_APP" "$TARGET_APP"; then
                    /usr/bin/xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true
                    /usr/bin/open -a "$TARGET_APP"
                    rm -rf "$STAGE_DIR" 2>/dev/null || true
                else
                    if [ -d "$BACKUP_APP" ]; then
                        mv "$BACKUP_APP" "$TARGET_APP" 2>/dev/null || true
                    fi
                    exit 1
                fi
                """
                guard let scriptData = scriptContent.data(using: .utf8) else {
                    throw UpdaterError.extractFailed
                }
                try Self.writeFileAtomically(scriptData, to: scriptURL, permissions: 0o700)

                let launcher = Process()
                launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
                launcher.arguments = [
                    scriptURL.path,
                    "\(currentPID)",
                    targetAppPath,
                    staged.newAppURL.path,
                    backupPath,
                    staged.stageBase.path
                ]
                launcher.standardInput = FileHandle.nullDevice
                launcher.standardOutput = FileHandle.nullDevice
                launcher.standardError = FileHandle.nullDevice
                try launcher.run()

                await MainActor.run { [weak self] in
                    self?.onBeforeRelaunchTerminate?()
                    NSApp.terminate(nil)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.clearStagedUpdate()
                    let msg = "重启替换失败：\(error.localizedDescription)"
                    self?.status = .failed(msg)
                    self?.onStatusToast?(msg, true)
                }
            }
        }
    }

    private func clearStagedUpdate() {
        if let staged = stagedUpdate {
            try? FileManager.default.removeItem(at: staged.stageBase)
            stagedUpdate = nil
        }
    }

    nonisolated private static func cleanupStaleUpdateDirectories() {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        guard let entries = try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) else { return }
        for url in entries where url.lastPathComponent.hasPrefix("AetherUpdate-") {
            try? fm.removeItem(at: url)
        }
    }

    // MARK: - 安全校验与网络解析

    enum UpdaterError: LocalizedError {
        case missingChecksum
        case checksumMismatch
        case extractFailed
        case appNotFoundInArchive
        case invalidBundleMetadata
        case invalidCodeSignature

        var errorDescription: String? {
            switch self {
            case .missingChecksum: return "更新缺少 SHA-256 校验文件，已中止安装"
            case .checksumMismatch: return "SHA-256 校验未通过，已中止安装"
            case .extractFailed: return "解压更新包失败"
            case .appNotFoundInArchive: return "更新包中未找到 Aether.app"
            case .invalidBundleMetadata: return "新版本应用 Bundle ID 不匹配"
            case .invalidCodeSignature: return "新版本代码签名或证书身份校验失败，已中止安装"
            }
        }
    }

    nonisolated static func isTrustedGitHubReleaseURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
            return false
        }
        let path = url.path
        guard !path.contains("..") else { return false }

        if host == "github.com" {
            let lowerPath = path.lowercased()
            return trustedRepoPrefixes.contains { prefix in
                lowerPath == prefix || lowerPath.hasPrefix(prefix + "/")
            }
        }

        let trustedAssetHosts: Set<String> = [
            "objects.githubusercontent.com",
            "release-assets.githubusercontent.com"
        ]
        return trustedAssetHosts.contains(host)
    }

    nonisolated private static func writeFileAtomically(_ data: Data, to destinationURL: URL, permissions: Int) throws {
        let fm = FileManager.default
        let dir = destinationURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let tmpURL = dir.appendingPathComponent(".\(destinationURL.lastPathComponent).\(UUID().uuidString).tmp")
        let created = fm.createFile(
            atPath: tmpURL.path,
            contents: data,
            attributes: [.posixPermissions: permissions]
        )
        guard created else {
            throw UpdaterError.extractFailed
        }
        do {
            _ = try fm.replaceItemAt(destinationURL, withItemAt: tmpURL)
            try? fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: destinationURL.path)
        } catch {
            try? fm.removeItem(at: tmpURL)
            throw error
        }
    }

    private enum LatestFetchResult: Sendable {
        case success(AppReleaseInfo)
        case failure(String)
    }

    nonisolated private static func fetchLatestRelease(proxyPortFallback: Int? = nil) async -> LatestFetchResult {
        var req = URLRequest(url: latestReleaseAPI)
        req.timeoutInterval = 12
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Aether-Updater", forHTTPHeaderField: "User-Agent")

        do {
            let apiRedirectGuard = GitHubAPIRedirectDelegate()
            let data: Data
            let response: URLResponse
            do {
                let directSession = URLSession(configuration: makeEphemeralConfiguration(timeout: 12, proxyPort: nil), delegate: apiRedirectGuard, delegateQueue: nil)
                defer { directSession.finishTasksAndInvalidate() }
                (data, response) = try await directSession.data(for: req)
            } catch {
                if let port = proxyPortFallback {
                    let proxySession = URLSession(configuration: makeEphemeralConfiguration(timeout: 12, proxyPort: port), delegate: apiRedirectGuard, delegateQueue: nil)
                    defer { proxySession.finishTasksAndInvalidate() }
                    (data, response) = try await proxySession.data(for: req)
                } else {
                    throw error
                }
            }
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                return .failure("检查更新失败 (HTTP \(http.statusCode))")
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tagName = json["tag_name"] as? String,
                  let htmlStr = json["html_url"] as? String,
                  let htmlURL = URL(string: htmlStr),
                  let assets = json["assets"] as? [[String: Any]] else {
                return .failure("无法解析发布信息")
            }

            let version = normalizeVersion(tagName)
            let notes = (json["body"] as? String) ?? ""

            var zipURL: URL?
            var shaURL: URL?
            for asset in assets {
                guard let name = asset["name"] as? String,
                      let urlStr = asset["browser_download_url"] as? String,
                      let url = URL(string: urlStr),
                      isTrustedGitHubReleaseURL(url) else { continue }
                if name.hasSuffix(".zip") && name.localizedCaseInsensitiveContains("Aether") {
                    zipURL = url
                } else if name.hasSuffix(".zip.sha256") && name.localizedCaseInsensitiveContains("Aether") {
                    shaURL = url
                }
            }

            guard let finalZipURL = zipURL,
                  let finalShaURL = shaURL,
                  isTrustedGitHubReleaseURL(htmlURL) else {
                return .failure("最新版本缺少受信任的 ZIP 更新包或 SHA-256 校验文件")
            }

            return .success(AppReleaseInfo(
                tagName: tagName,
                version: version,
                htmlURL: htmlURL,
                zipDownloadURL: finalZipURL,
                sha256DownloadURL: finalShaURL,
                releaseNotes: notes
            ))
        } catch {
            return .failure("网络异常：\(error.localizedDescription)")
        }
    }

    nonisolated private static func makeEphemeralConfiguration(timeout: TimeInterval, proxyPort: Int?) -> URLSessionConfiguration {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = timeout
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
        return cfg
    }

    nonisolated private static func fetchExpectedSHA256(from url: URL, proxyPortFallback: Int? = nil) async throws -> String {
        let redirectGuard = TrustedRedirectDelegate()
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("Aether-Updater", forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            let directSession = URLSession(configuration: makeEphemeralConfiguration(timeout: 10, proxyPort: nil), delegate: redirectGuard, delegateQueue: nil)
            defer { directSession.finishTasksAndInvalidate() }
            (data, response) = try await directSession.data(for: req)
        } catch {
            guard let port = proxyPortFallback else { throw error }
            let proxySession = URLSession(configuration: makeEphemeralConfiguration(timeout: 12, proxyPort: port), delegate: redirectGuard, delegateQueue: nil)
            defer { proxySession.finishTasksAndInvalidate() }
            (data, response) = try await proxySession.data(for: req)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw UpdaterError.checksumMismatch
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        let token = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
            .first
            .map(String.init) ?? ""
        let hexChars = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
        guard token.count == 64,
              token.unicodeScalars.allSatisfy({ hexChars.contains($0) }) else {
            throw UpdaterError.checksumMismatch
        }
        return token
    }

    nonisolated static func verifyCodeSignature(newAppURL: URL, currentAppPath: String) throws {
        let verify = try ProcessRunner.runSync(
            executable: "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", newAppURL.path]
        )
        guard verify.status == 0 else {
            throw UpdaterError.invalidCodeSignature
        }

        // Strict identity binding: refuse Ad-hoc builds (nil TeamIdentifier) from auto-replacing or stripping Quarantine.
        guard let currentTeamID = readSigningTeamID(forAppAt: currentAppPath), !currentTeamID.isEmpty,
              let newTeamID = readSigningTeamID(forAppAt: newAppURL.path), !newTeamID.isEmpty,
              newTeamID == currentTeamID else {
            throw UpdaterError.invalidCodeSignature
        }
    }

    nonisolated private static func readSigningTeamID(forAppAt path: String) -> String? {
        guard let res = try? ProcessRunner.runSync(
            executable: "/usr/bin/codesign",
            arguments: ["-dv", "--verbose=2", path]
        ) else {
            return nil
        }
        for line in res.stderr.split(separator: "\n") {
            if line.hasPrefix("TeamIdentifier=") {
                let value = String(line.dropFirst("TeamIdentifier=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if value != "not set" && !value.isEmpty {
                    return value
                }
            }
        }
        return nil
    }

    nonisolated static func computeFileSHA256(at url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = handle.readData(ofLength: 256 * 1024)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func findAppBundle(in root: URL) -> URL? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        for case let url as URL in enumerator {
            if url.lastPathComponent == "Aether.app" {
                return url
            }
            if url.pathExtension == "app" {
                enumerator.skipDescendants()
            }
        }
        return nil
    }

    nonisolated static func normalizeVersion(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        if let dash = s.firstIndex(of: "-") {
            s = String(s[..<dash])
        }
        return s
    }

    nonisolated static func isVersion(_ remote: String, newerThan current: String) -> Bool {
        let rParts = normalizeVersion(remote).split(separator: ".").map { Int($0) ?? 0 }
        let cParts = normalizeVersion(current).split(separator: ".").map { Int($0) ?? 0 }
        let count = max(rParts.count, cParts.count)
        for i in 0..<count {
            let r = i < rParts.count ? rParts[i] : 0
            let c = i < cParts.count ? cParts[i] : 0
            if r != c {
                return r > c
            }
        }
        return false
    }
}

private final class GitHubAPIRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if let url = request.url,
           url.scheme?.lowercased() == "https",
           url.host?.lowercased() == "api.github.com" {
            completionHandler(request)
        } else {
            completionHandler(nil)
            task.cancel()
        }
    }
}

private final class TrustedRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if let targetURL = request.url, AppUpdaterService.isTrustedGitHubReleaseURL(targetURL) {
            completionHandler(request)
        } else {
            completionHandler(nil)
            task.cancel()
        }
    }
}

private final class AetherDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destinationStageDir: URL
    private let destinationZipURL: URL
    private let onProgress: @Sendable (Double) -> Void
    private let onFinish: @Sendable (URL?, Error?) -> Void
    private let lock = NSLock()
    private var didFinish = false

    init(
        destinationStageDir: URL,
        destinationZipURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void,
        onFinish: @escaping @Sendable (URL?, Error?) -> Void
    ) {
        self.destinationStageDir = destinationStageDir
        self.destinationZipURL = destinationZipURL
        self.onProgress = onProgress
        self.onFinish = onFinish
    }

    // 校验每一次 HTTP 302 重定向目标域名，阻断非 GitHub 白名单域名
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if let targetURL = request.url, AppUpdaterService.isTrustedGitHubReleaseURL(targetURL) {
            completionHandler(request)
        } else {
            completionHandler(nil)
            task.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        lock.lock()
        guard !didFinish else {
            lock.unlock()
            return
        }
        didFinish = true
        lock.unlock()

        do {
            try FileManager.default.createDirectory(at: destinationStageDir, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destinationZipURL.path) {
                try FileManager.default.removeItem(at: destinationZipURL)
            }
            try FileManager.default.copyItem(at: location, to: destinationZipURL)
            onFinish(destinationZipURL, nil)
        } catch {
            onFinish(nil, error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        lock.lock()
        guard !didFinish else {
            lock.unlock()
            return
        }
        didFinish = true
        lock.unlock()
        onFinish(nil, error)
    }
}
