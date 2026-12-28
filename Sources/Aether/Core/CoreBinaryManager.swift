import Foundation
import CryptoKit
import Observation

struct CoreReleaseInfo: Equatable, Sendable {
    let kind: CoreKind
    let version: String
    let assetName: String
    let downloadURL: URL
    let expectedSHA256: String?
    let checksumsURL: URL?
    let releaseURL: URL
    let publishedAt: String?
}

enum CoreUpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(String)
    case available(CoreReleaseInfo)
    case downloading(String, Double)
    case verifying(String)
    case installed(String)
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .verifying:
            return true
        default:
            return false
        }
    }
}

/// Manages installed Mihomo & Concord core binaries and handles verified in-app core downloads & updates.
@MainActor
@Observable
final class CoreBinaryManager {
    var installedVersions: [CoreKind: String] = [:]
    var installedPaths: [CoreKind: String] = [:]
    var updateStates: [CoreKind: CoreUpdateState] = [
        .mihomo: .idle,
        .concord: .idle
    ]

    var proxyPortProvider: (() -> Int?)?
    var onCoreInstalled: ((CoreKind, String) -> Void)?

    nonisolated static var coresRootURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Aether/cores", isDirectory: true)
    }

    nonisolated static func managedBinaryURL(for kind: CoreKind) -> URL {
        coresRootURL
            .appendingPathComponent(kind.rawValue, isDirectory: true)
            .appendingPathComponent(kind.binaryName)
    }

    nonisolated static var currentArchToken: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "amd64"
        #endif
    }

    nonisolated static var currentRustTarget: String {
        #if arch(arm64)
        return "aarch64-apple-darwin"
        #else
        return "x86_64-apple-darwin"
        #endif
    }

    nonisolated private static let allowedDownloadHosts: Set<String> = [
        "github.com",
        "api.github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
        "github-releases.githubusercontent.com"
    ]

    init() {
        ensureDirectories()
    }

    private func ensureDirectories() {
        let fm = FileManager.default
        for kind in CoreKind.allCases {
            let dir = Self.coresRootURL.appendingPathComponent(kind.rawValue, isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }
    }

    /// Resolves the best available binary path for the requested core kind.
    /// Prefers user-updated verified binary in `cores/<kind>/` first, then bundled helper, then system install.
    nonisolated static func resolveBinaryPath(for kind: CoreKind) -> String? {
        let fm = FileManager.default
        var candidates: [String] = []

        // 1. In-app updated binary (highest priority so core updates take effect immediately)
        candidates.append(managedBinaryURL(for: kind).path)

        // 2. Bundled inside Aether.app/Contents/Helpers/
        candidates.append(Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(kind.binaryName)").path)
        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            candidates.append(execDir.appendingPathComponent(kind.binaryName).path)
        }
        if let resPath = Bundle.main.resourcePath {
            candidates.append((resPath as NSString).appendingPathComponent(kind.binaryName))
        }

        // 3. Installed system daemon binary
        candidates.append("/Library/Application Support/Aether/bin/\(kind.binaryName)")

        // 4. System / Homebrew fallbacks
        switch kind {
        case .mihomo:
            candidates.append(contentsOf: [
                "/opt/homebrew/bin/mihomo",
                "/usr/local/bin/mihomo",
                "/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo"
            ])
        case .concord:
            candidates.append(contentsOf: [
                "/opt/homebrew/bin/concord",
                "/usr/local/bin/concord"
            ])
        }

        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    /// Computes SHA-256 of a file using constant 256 KB streaming chunks (zero multi-MB heap spike).
    nonisolated static func sha256Hex(ofFileAt path: String) throws -> String {
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = try? handle.read(upToCount: 256 * 1024)
            guard let chunk, !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func isAllowedDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
            return false
        }
        return allowedDownloadHosts.contains(host)
    }

    /// Refreshes local availability and exact installed versions for both Mihomo and Concord.
    func refreshLocalInventory() async {
        for kind in CoreKind.allCases {
            if let path = Self.resolveBinaryPath(for: kind) {
                installedPaths[kind] = path
                let ver = await Self.probeBinaryVersion(kind: kind, path: path)
                installedVersions[kind] = ver ?? "已安装"
            } else {
                installedPaths.removeValue(forKey: kind)
                installedVersions.removeValue(forKey: kind)
            }
        }
    }

    func isInstalled(_ kind: CoreKind) -> Bool {
        installedPaths[kind] != nil || Self.resolveBinaryPath(for: kind) != nil
    }

    nonisolated static func probeBinaryVersion(kind: CoreKind, path: String) async -> String? {
        let arg = (kind == .mihomo) ? "-v" : "--version"
        guard let out = try? await ProcessRunner.run(executable: path, arguments: [arg]),
              out.status == 0 else {
            return nil
        }
        let text = (out.stdout.isEmpty ? out.stderr : out.stdout)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return parseVersionLine(text, kind: kind)
    }

    nonisolated static func parseVersionLine(_ raw: String, kind: CoreKind) -> String? {
        let firstLine = raw.components(separatedBy: .newlines).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !firstLine.isEmpty else { return nil }
        // Match v1.19.36 or 0.1.1+3 or 0.1.1
        if let regex = try? NSRegularExpression(pattern: #"v?\d+\.\d+\.\d+(?:[+-][0-9A-Za-z._-]+)?"#),
           let match = regex.firstMatch(in: firstLine, range: NSRange(firstLine.startIndex..., in: firstLine)),
           let range = Range(match.range, in: firstLine) {
            let token = String(firstLine[range])
            return token.hasPrefix("v") ? token : "v\(token)"
        }
        return firstLine
    }

    /// Checks latest official GitHub Release for a core without downloading it.
    func checkForCoreUpdate(_ kind: CoreKind) async -> CoreReleaseInfo? {
        guard !(updateStates[kind]?.isBusy ?? false) else { return nil }
        updateStates[kind] = .checking

        do {
            let release = try await fetchLatestRelease(for: kind)
            let local = installedVersions[kind]
            if let local, Self.isSameOrNewer(local: local, remote: release.version) {
                updateStates[kind] = .upToDate(release.version)
            } else {
                updateStates[kind] = .available(release)
            }
            return release
        } catch {
            updateStates[kind] = .failed(error.localizedDescription)
            return nil
        }
    }

    /// Downloads (streaming to disk), verifies (HTTPS whitelist + fail-closed SHA-256 + Zip-Slip + smoke test),
    /// and atomically installs a core without spiking app heap memory.
    @discardableResult
    func downloadAndInstallCore(_ kind: CoreKind, release preloaded: CoreReleaseInfo? = nil) async -> Bool {
        guard !(updateStates[kind]?.isBusy ?? false) else { return false }
        ensureDirectories()
        defer { SystemMetrics.reclaimIdleHeapMemory() }

        do {
            let release: CoreReleaseInfo
            if let preloaded {
                release = preloaded
            } else {
                updateStates[kind] = .checking
                release = try await fetchLatestRelease(for: kind)
            }

            guard Self.isAllowedDownloadURL(release.downloadURL) else {
                throw NSError(domain: "AetherCoreUpdater", code: 403, userInfo: [
                    NSLocalizedDescriptionKey: "下载地址不在官方白名单内，已拒绝下载"
                ])
            }

            updateStates[kind] = .downloading(release.version, 0.1)

            // 1. Resolve expected SHA-256 (either from GitHub asset digest or release SHA256SUMS)
            var expectedHash = release.expectedSHA256
            if expectedHash == nil, let checksumsURL = release.checksumsURL, Self.isAllowedDownloadURL(checksumsURL) {
                let sumData = try await fetchData(from: checksumsURL)
                if let sumText = String(data: sumData, encoding: .utf8) {
                    expectedHash = Self.extractSHA256(fromSumsFile: sumText, assetName: release.assetName)
                }
            }

            // Fail-closed BEFORE downloading large binary if upstream SHA-256 digest is missing
            guard let expected = expectedHash?.lowercased(), expected.count == 64 else {
                throw NSError(domain: "AetherCoreUpdater", code: 422, userInfo: [
                    NSLocalizedDescriptionKey: "未获取到官方 SHA-256 校验摘要，出于安全原因已拒绝安装"
                ])
            }

            // 2. Prepare isolated temporary staging directory & stream archive directly to disk (zero RAM spike)
            let stagingDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("aether-core-stage-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: stagingDir) }

            updateStates[kind] = .downloading(release.version, 0.35)
            let archiveURL = stagingDir.appendingPathComponent(release.assetName)
            try await downloadToFile(from: release.downloadURL, destination: archiveURL, timeout: 90)

            let fileSize = (try? FileManager.default.attributesOfItem(atPath: archiveURL.path)[.size] as? Int) ?? 0
            guard fileSize > 100_000, fileSize < 120 * 1024 * 1024 else {
                throw NSError(domain: "AetherCoreUpdater", code: 413, userInfo: [
                    NSLocalizedDescriptionKey: "下载的内核文件大小异常（\(fileSize) 字节）"
                ])
            }

            // 3. Streamed SHA-256 verification (256 KB constant buffer)
            updateStates[kind] = .verifying(release.version)
            let actual = try Self.sha256Hex(ofFileAt: archiveURL.path)
            guard actual == expected else {
                throw NSError(domain: "AetherCoreUpdater", code: 422, userInfo: [
                    NSLocalizedDescriptionKey: "SHA-256 校验失败，已丢弃下载包"
                ])
            }

            let extractedBinaryURL = try await Self.extractBinary(
                kind: kind,
                archiveURL: archiveURL,
                stagingDir: stagingDir
            )
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: extractedBinaryURL.path)

            // 4. Remove quarantine xattr if present & verify executable runs cleanly on this Mac architecture
            _ = try? await ProcessRunner.run(executable: "/usr/bin/xattr", arguments: ["-d", "com.apple.quarantine", extractedBinaryURL.path])
            guard let probedVersion = await Self.probeBinaryVersion(kind: kind, path: extractedBinaryURL.path) else {
                throw NSError(domain: "AetherCoreUpdater", code: 500, userInfo: [
                    NSLocalizedDescriptionKey: "内核自检失败（架构不匹配或文件损坏）"
                ])
            }

            // 5. Atomic install via fresh inode (handles both first-time install AND in-place replacement safely)
            let targetURL = Self.managedBinaryURL(for: kind)
            let targetDir = targetURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let freshTmp = targetDir.appendingPathComponent("\(kind.binaryName).new.\(ProcessInfo.processInfo.processIdentifier)")
            try? FileManager.default.removeItem(at: freshTmp)
            try FileManager.default.copyItem(at: extractedBinaryURL, to: freshTmp)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: freshTmp.path)
            if FileManager.default.fileExists(atPath: targetURL.path) {
                _ = try FileManager.default.replaceItemAt(targetURL, withItemAt: freshTmp)
            } else {
                try FileManager.default.moveItem(at: freshTmp, to: targetURL)
            }

            installedPaths[kind] = targetURL.path
            installedVersions[kind] = probedVersion
            updateStates[kind] = .installed(probedVersion)
            onCoreInstalled?(kind, probedVersion)
            return true
        } catch {
            updateStates[kind] = .failed(error.localizedDescription)
            return false
        }
    }

    // MARK: - GitHub Release Parsing & Extraction Helpers

    private struct GHRelease: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
            let digest: String?
        }
        let tag_name: String
        let html_url: String
        let published_at: String?
        let assets: [Asset]
    }

    private func fetchLatestRelease(for kind: CoreKind) async throws -> CoreReleaseInfo {
        guard let apiURL = URL(string: "https://api.github.com/repos/\(kind.githubRepo)/releases/latest") else {
            throw NSError(domain: "AetherCoreUpdater", code: 400, userInfo: [NSLocalizedDescriptionKey: "无效仓库地址"])
        }
        let data = try await fetchData(from: apiURL, acceptJSON: true)
        let release = try JSONDecoder().decode(GHRelease.self, from: data)

        guard let selected = Self.selectAsset(for: kind, assets: release.assets, tag: release.tag_name),
              let dlURL = URL(string: selected.browser_download_url),
              let htmlURL = URL(string: release.html_url) else {
            throw NSError(domain: "AetherCoreUpdater", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "未在 \(kind.displayName) \(release.tag_name) 中找到适用于当前 Mac 架构的安装包"
            ])
        }

        let checksumsURL = release.assets
            .first(where: { $0.name.uppercased().contains("SHA256") })
            .flatMap { URL(string: $0.browser_download_url) }

        var digestHex: String?
        if let rawDigest = selected.digest, rawDigest.lowercased().hasPrefix("sha256:") {
            digestHex = String(rawDigest.dropFirst("sha256:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return CoreReleaseInfo(
            kind: kind,
            version: release.tag_name,
            assetName: selected.name,
            downloadURL: dlURL,
            expectedSHA256: digestHex,
            checksumsURL: checksumsURL,
            releaseURL: htmlURL,
            publishedAt: release.published_at
        )
    }

    private static func selectAsset(for kind: CoreKind, assets: [GHRelease.Asset], tag: String) -> GHRelease.Asset? {
        switch kind {
        case .mihomo:
            let arch = currentArchToken // "arm64" or "amd64"
            // Prefer exact `mihomo-darwin-arm64-v1.19.x.gz` (standard build) over go120/go122 variants
            let exactName = "mihomo-darwin-\(arch)-\(tag).gz"
            if let exact = assets.first(where: { $0.name == exactName }) {
                return exact
            }
            return assets.first(where: {
                $0.name.hasPrefix("mihomo-darwin-\(arch)-") && $0.name.hasSuffix(".gz") && !$0.name.contains("compatible")
            }) ?? assets.first(where: {
                $0.name.hasPrefix("mihomo-darwin-\(arch)") && $0.name.hasSuffix(".gz")
            })

        case .concord:
            let target = currentRustTarget // "aarch64-apple-darwin" or "x86_64-apple-darwin"
            return assets.first(where: { $0.name.contains(target) && $0.name.hasSuffix(".tar.gz") })
                ?? assets.first(where: { $0.name.contains(target) && !$0.name.hasSuffix(".zip") })
        }
    }

    nonisolated static func extractSHA256(fromSumsFile text: String, assetName: String) -> String? {
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(whereSeparator: { $0.isWhitespace })
            guard parts.count >= 2 else { continue }
            let hash = String(parts[0])
            let file = String(parts[1]).trimmingCharacters(in: CharacterSet(charactersIn: "*./"))
            if (file == assetName || file.hasSuffix("/\(assetName)")), hash.count == 64 {
                return hash.lowercased()
            }
        }
        return nil
    }

    nonisolated static func isSameOrNewer(local: String, remote: String) -> Bool {
        func normalize(_ s: String) -> [Int] {
            let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "^v", with: "", options: .regularExpression)
            let base = cleaned.split(whereSeparator: { $0 == "+" || $0 == "-" || $0 == " " }).first.map(String.init) ?? cleaned
            return base.split(separator: ".").compactMap { Int($0) }
        }
        let l = normalize(local)
        let r = normalize(remote)
        guard !l.isEmpty, !r.isEmpty else {
            return local.caseInsensitiveCompare(remote) == .orderedSame
        }
        let count = max(l.count, r.count)
        for i in 0..<count {
            let lv = i < l.count ? l[i] : 0
            let rv = i < r.count ? r[i] : 0
            if lv != rv { return lv > rv }
        }
        // Same base version: also compare +build suffix if present (e.g. v0.1.1+3)
        return local.replacingOccurrences(of: "^v", with: "", options: .regularExpression)
            == remote.replacingOccurrences(of: "^v", with: "", options: .regularExpression)
    }

    nonisolated static func validateTarEntriesSafe(_ listing: String) -> Bool {
        for rawLine in listing.components(separatedBy: .newlines) {
            let entry = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !entry.isEmpty else { continue }
            if entry.hasPrefix("/") { return false }
            let components = entry.split(separator: "/")
            if components.contains("..") { return false }
        }
        return true
    }

    private nonisolated static func extractBinary(kind: CoreKind, archiveURL: URL, stagingDir: URL) async throws -> URL {
        let name = archiveURL.lastPathComponent.lowercased()
        let outURL = stagingDir.appendingPathComponent(kind.binaryName)

        if name.hasSuffix(".tar.gz") || name.hasSuffix(".tgz") {
            // Pre-flight tar listing check to block Zip-Slip (`..` / absolute paths) before extraction
            let listRes = try await ProcessRunner.run(
                executable: "/usr/bin/tar",
                arguments: ["-tzf", archiveURL.path]
            )
            guard listRes.status == 0, validateTarEntriesSafe(listRes.stdout) else {
                throw NSError(domain: "AetherCoreUpdater", code: 403, userInfo: [
                    NSLocalizedDescriptionKey: "压缩包包含非法路径（已拦截路径穿越）"
                ])
            }

            let unpackDir = stagingDir.appendingPathComponent("unpacked", isDirectory: true)
            try FileManager.default.createDirectory(at: unpackDir, withIntermediateDirectories: true)
            let res = try await ProcessRunner.run(
                executable: "/usr/bin/tar",
                arguments: ["-xzf", archiveURL.path, "-C", unpackDir.path]
            )
            guard res.status == 0 else {
                throw NSError(domain: "AetherCoreUpdater", code: 500, userInfo: [
                    NSLocalizedDescriptionKey: "解压 tar.gz 失败：\(res.stderr)"
                ])
            }
            // Locate the extracted regular executable file (strictly rejecting symlinks)
            let enumerator = FileManager.default.enumerator(
                at: unpackDir,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            )
            var bestCandidate: URL?
            var bestSize: Int = 0
            while let item = enumerator?.nextObject() as? URL {
                let vals = try? item.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard vals?.isRegularFile == true, vals?.isSymbolicLink != true else { continue }
                let sz = vals?.fileSize ?? 0
                if item.lastPathComponent == kind.binaryName || item.lastPathComponent.hasPrefix("\(kind.binaryName)-") {
                    bestCandidate = item
                    break
                }
                if sz > bestSize {
                    bestSize = sz
                    bestCandidate = item
                }
            }
            guard let found = bestCandidate else {
                throw NSError(domain: "AetherCoreUpdater", code: 404, userInfo: [NSLocalizedDescriptionKey: "压缩包内未找到可执行内核"])
            }
            try FileManager.default.copyItem(at: found, to: outURL)
            return outURL
        } else if name.hasSuffix(".gz") {
            // Decompress single-file .gz (Mihomo release format) using /usr/bin/gzip -dc
            let res = try await ProcessRunner.run(
                executable: "/bin/sh",
                arguments: ["-c", "/usr/bin/gzip -dc \"$1\" > \"$2\"", "--", archiveURL.path, outURL.path]
            )
            guard res.status == 0, FileManager.default.fileExists(atPath: outURL.path) else {
                throw NSError(domain: "AetherCoreUpdater", code: 500, userInfo: [
                    NSLocalizedDescriptionKey: "解压 .gz 失败：\(res.stderr)"
                ])
            }
            return outURL
        } else {
            // Raw binary asset
            try FileManager.default.copyItem(at: archiveURL, to: outURL)
            return outURL
        }
    }

    private final class WhitelistedRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            guard let url = request.url, CoreBinaryManager.isAllowedDownloadURL(url) else {
                completionHandler(nil) // Block non-whitelisted redirects BEFORE sending any request
                return
            }
            completionHandler(request)
        }
    }

    private func downloadToFile(from url: URL, destination: URL, timeout: TimeInterval = 90) async throws {
        guard Self.isAllowedDownloadURL(url) else {
            throw NSError(domain: "AetherCoreUpdater", code: 403, userInfo: [
                NSLocalizedDescriptionKey: "下载地址不在 GitHub 官方白名单内"
            ])
        }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue("Aether-CoreUpdater/1.0", forHTTPHeaderField: "User-Agent")

        let delegate = WhitelistedRedirectDelegate()

        func perform(proxyPort: Int?) async throws {
            let session = makeSession(proxyPort: proxyPort, timeout: timeout, delegate: delegate)
            defer { session.finishTasksAndInvalidate() }
            let (tempURL, resp) = try await session.download(for: req)
            defer { try? FileManager.default.removeItem(at: tempURL) }
            try validateHTTP(resp)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: tempURL, to: destination)
        }

        do {
            try await perform(proxyPort: nil)
        } catch {
            if let port = proxyPortProvider?() {
                try await perform(proxyPort: port)
            } else {
                throw error
            }
        }
    }

    private func fetchData(from url: URL, acceptJSON: Bool = false, timeout: TimeInterval = 25) async throws -> Data {
        guard Self.isAllowedDownloadURL(url) else {
            throw NSError(domain: "AetherCoreUpdater", code: 403, userInfo: [
                NSLocalizedDescriptionKey: "请求地址不在 GitHub 官方白名单内"
            ])
        }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue("Aether-CoreUpdater/1.0", forHTTPHeaderField: "User-Agent")
        if acceptJSON {
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        }

        let delegate = WhitelistedRedirectDelegate()
        let directSession = makeSession(proxyPort: nil, timeout: timeout, delegate: delegate)
        defer { directSession.finishTasksAndInvalidate() }

        do {
            let (data, resp) = try await directSession.data(for: req)
            try validateHTTP(resp)
            return data
        } catch {
            if let port = proxyPortProvider?() {
                let proxySession = makeSession(proxyPort: port, timeout: timeout, delegate: delegate)
                defer { proxySession.finishTasksAndInvalidate() }
                let (data, resp) = try await proxySession.data(for: req)
                try validateHTTP(resp)
                return data
            }
            throw error
        }
    }

    private func validateHTTP(_ resp: URLResponse) throws {
        if let http = resp as? HTTPURLResponse {
            if let finalURL = http.url, !Self.isAllowedDownloadURL(finalURL) {
                throw NSError(domain: "AetherCoreUpdater", code: 403, userInfo: [
                    NSLocalizedDescriptionKey: "重定向目标不在 GitHub 官方白名单内"
                ])
            }
            guard (200..<300).contains(http.statusCode) else {
                throw NSError(domain: "AetherCoreUpdater", code: http.statusCode, userInfo: [
                    NSLocalizedDescriptionKey: "GitHub 请求失败 (HTTP \(http.statusCode))"
                ])
            }
        }
    }

    private func makeSession(proxyPort: Int?, timeout: TimeInterval, delegate: URLSessionTaskDelegate) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout * 2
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
}
