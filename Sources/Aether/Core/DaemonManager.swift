import Foundation

struct DaemonControllerMeta: Codable, Equatable, Sendable {
    let core: String
    let transport: String
    let socket: String?
    let host: String?
    let port: Int?
    let secret: String?

    var coreKind: CoreKind {
        CoreKind(rawValue: core) ?? .mihomo
    }

    var endpoint: ControllerEndpoint? {
        if transport == "http", let host, let port {
            return .http(host: host, port: port, secret: secret)
        }
        if let socket, !socket.isEmpty {
            return .unixSocket(socket)
        }
        return nil
    }
}

/// Manages Aether's legitimate, transparent macOS LaunchDaemon (`com.jisoo.aether.daemon`)
/// for root-level TUN networking with dual-core support (Mihomo & Concord).
final class DaemonManager: Sendable {
    static let daemonLabel = "com.jisoo.aether.daemon"
    static let plistPath = "/Library/LaunchDaemons/com.jisoo.aether.daemon.plist"
    static let systemDir = "/Library/Application Support/Aether"
    static let runtimeConfigPath = "/Library/Application Support/Aether/runtime/config.yaml"
    static let daemonSocketPath = "/var/run/aether/mihomo.sock"
    static let daemonMetaPath = "/var/run/aether/controller.json"

    var isInstalled: Bool {
        FileManager.default.fileExists(atPath: Self.plistPath)
    }

    var isSocketAvailable: Bool {
        FileManager.default.fileExists(atPath: Self.daemonSocketPath)
            && UnixSocketHTTPClient(socketPath: Self.daemonSocketPath).isReachable(timeoutSec: 1)
    }

    static func readControllerMeta() -> DaemonControllerMeta? {
        guard let data = FileManager.default.contents(atPath: daemonMetaPath) else { return nil }
        return try? JSONDecoder().decode(DaemonControllerMeta.self, from: data)
    }

    /// Persists hot-reloaded YAML directly to the daemon runtime config if owned by current user.
    @discardableResult
    func persistRuntimeConfigIfWritable(_ yaml: String) -> Bool {
        guard FileManager.default.isWritableFile(atPath: Self.runtimeConfigPath) else {
            return false
        }
        do {
            try yaml.write(toFile: Self.runtimeConfigPath, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    /// Locates the bundled install/uninstall script inside Aether.app/Contents/Resources/scripts (or dev build root).
    func scriptPath(named name: String) -> String? {
        var candidates: [String] = []
        if let res = Bundle.main.resourcePath {
            candidates.append((res as NSString).appendingPathComponent("scripts/\(name)"))
        }
        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent(),
           !Bundle.main.bundlePath.hasSuffix(".app") {
            // Supports running via `swift run` from project root during local development
            let parent = execDir.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            candidates.append(parent.appendingPathComponent("scripts/\(name)").path)
        }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Runs the transparent install script via macOS native admin authorization dialog.
    /// Computes SHA-256 of any custom/updated core binary beforehand so the root installer verifies it post-copy (zero TOCTOU).
    /// Controller secrets are read directly from the 0600 staged config file — never exposed in process arguments (`ps aux`).
    func installAndStartDaemon(
        stagedConfigPath: String,
        coreKind: CoreKind = .mihomo,
        binaryOverridePath: String? = nil
    ) async throws -> String {
        guard let installer = scriptPath(named: "install-daemon.sh") else {
            throw NSError(domain: "Aether", code: 404, userInfo: [NSLocalizedDescriptionKey: "未找到安装脚本 install-daemon.sh"])
        }
        let uid = getuid()
        var args = [
            Self.shellQuote(installer),
            Self.shellQuote(stagedConfigPath),
            Self.shellQuote(String(uid)),
            Self.shellQuote(coreKind.rawValue)
        ]

        if let binPath = binaryOverridePath, !binPath.isEmpty {
            let digest = try CoreBinaryManager.sha256Hex(ofFileAt: binPath)
            args.append(Self.shellQuote(binPath))
            args.append(Self.shellQuote(digest))
        }

        return try await runWithAdminPrivileges(shellCommand: args.joined(separator: " "))
    }

    /// Cleanly unloads and removes the LaunchDaemon via macOS native admin authorization dialog.
    func uninstallDaemon() async throws -> String {
        guard let uninstaller = scriptPath(named: "uninstall-daemon.sh") else {
            throw NSError(domain: "Aether", code: 404, userInfo: [NSLocalizedDescriptionKey: "未找到卸载脚本 uninstall-daemon.sh"])
        }
        let cmd = Self.shellQuote(uninstaller)
        return try await runWithAdminPrivileges(shellCommand: cmd)
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func runWithAdminPrivileges(shellCommand: String) async throws -> String {
        let escaped = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = "do shell script \"\(escaped)\" with administrator privileges"

        let result = try await ProcessRunner.run(
            executable: "/usr/bin/osascript",
            arguments: ["-e", appleScript]
        )
        guard result.status == 0 else {
            let err = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw NSError(domain: "Aether", code: Int(result.status), userInfo: [
                NSLocalizedDescriptionKey: err.isEmpty ? "授权已取消或执行失败" : err
            ])
        }
        return result.stdout
    }
}

/// Safe, deadlock-free Process runner that drains stdout & stderr concurrently BEFORE waitUntilExit().
enum ProcessRunner {
    struct Output: Sendable {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    static func runSync(executable: String, arguments: [String], environment: [String: String]? = nil) throws -> Output {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments

        // macOS Finder/Dock/LaunchServices launches apps without LANG/LC_ALL (defaulting to C / US-ASCII),
        // which causes /usr/bin/ruby (2.6) to reject UTF-8 literals. Always guarantee a UTF-8 locale.
        var env = environment ?? ProcessInfo.processInfo.environment
        let currentLang = env["LANG"] ?? ""
        if currentLang.isEmpty || currentLang == "C" || currentLang == "POSIX" {
            env["LANG"] = "en_US.UTF-8"
        }
        let currentLCAll = env["LC_ALL"] ?? ""
        if currentLCAll.isEmpty || currentLCAll == "C" || currentLCAll == "POSIX" {
            env["LC_ALL"] = "en_US.UTF-8"
        }
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        try proc.run()

        // Drain stdout & stderr concurrently to prevent 64KB pipe buffer deadlock
        final class DataBox: @unchecked Sendable { var data = Data() }
        let outBox = DataBox()
        let errBox = DataBox()
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        group.wait()
        proc.waitUntilExit()

        return Output(
            status: proc.terminationStatus,
            stdout: String(data: outBox.data, encoding: .utf8) ?? "",
            stderr: String(data: errBox.data, encoding: .utf8) ?? ""
        )
    }

    private static let ioQueue = DispatchQueue(label: "com.jisoo.aether.process-runner", qos: .userInitiated, attributes: .concurrent)

    static func run(executable: String, arguments: [String]) async throws -> Output {
        try await withCheckedThrowingContinuation { continuation in
            ioQueue.async {
                do {
                    continuation.resume(returning: try runSync(executable: executable, arguments: arguments))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
