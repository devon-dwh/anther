import Foundation
import AppKit
import Darwin
import ServiceManagement

enum SystemMetrics {
    /// Returns Aether's own physical memory footprint (MB) via Mach `task_vm_info`.
    static func appMemoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / (1024.0 * 1024.0)
    }

    /// Prompts macOS `libmalloc` to return freed empty heap pages back to the OS promptly
    /// after tab switches or window hide instead of retaining fragmented slabs in `phys_footprint`.
    static func reclaimIdleHeapMemory() {
        _ = Darwin.malloc_zone_pressure_relief(nil, 0)
    }

    /// Reads the active proxy core process RSS memory (MB) off the main thread.
    /// Works seamlessly for both root LaunchDaemon cores (`/Library/Application Support/Aether/bin/...`)
    /// and user-owned standalone/external cores.
    static func coreMemoryMB(for coreKind: CoreKind) async -> Double? {
        guard let res = try? await ProcessRunner.run(
            executable: "/bin/ps",
            arguments: ["-ax", "-o", "rss=,comm="]
        ), res.status == 0 else {
            return nil
        }

        let targetNames: [String] = (coreKind == .concord)
            ? ["concord"]
            : ["mihomo", "verge-mihomo"]

        var bestKB: Double = 0
        for line in res.stdout.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard parts.count == 2, let kb = Double(parts[0]) else { continue }
            let comm = String(parts[1]).trimmingCharacters(in: .whitespaces)
            let base = (comm as NSString).lastPathComponent.lowercased()
            if targetNames.contains(base) {
                bestKB = max(bestKB, kb)
            }
        }
        guard bestKB > 0 else { return nil }
        return bestKB / 1024.0
    }

    /// Detects the active default-route physical network service (Ethernet, USB-C LAN, Wi-Fi, etc.)
    /// via `/sbin/route -n get default` + `networksetup -listnetworkserviceorder`, falling back to Wi-Fi.
    static func primaryNetworkService() -> String {
        if let activeIface = defaultRouteInterface(),
           let matched = networkServiceName(forDevice: activeIface) {
            return matched
        }
        guard let output = try? ProcessRunner.runSync(
            executable: "/usr/sbin/networksetup",
            arguments: ["-listallnetworkservices"]
        ), output.status == 0 else {
            return "Wi-Fi"
        }
        let lines = output.stdout
            .components(separatedBy: .newlines)
            .filter { !$0.isEmpty && !$0.hasPrefix("An asterisk") && !$0.hasPrefix("*") }
        if lines.contains("Wi-Fi") { return "Wi-Fi" }
        return lines.first ?? "Wi-Fi"
    }

    private static func defaultRouteInterface() -> String? {
        guard let out = try? ProcessRunner.runSync(
            executable: "/sbin/route",
            arguments: ["-n", "get", "default"]
        ), out.status == 0 else {
            return nil
        }
        for line in out.stdout.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("interface:") {
                let iface = trimmed.dropFirst("interface:".count).trimmingCharacters(in: .whitespaces)
                if !iface.isEmpty && !iface.hasPrefix("utun") {
                    return iface
                }
            }
        }
        return nil
    }

    private static func networkServiceName(forDevice device: String) -> String? {
        guard let out = try? ProcessRunner.runSync(
            executable: "/usr/sbin/networksetup",
            arguments: ["-listnetworkserviceorder"]
        ), out.status == 0 else {
            return nil
        }
        var currentService: String?
        let needle = "Device: \(device))"
        for rawLine in out.stdout.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("("), let closeIdx = line.firstIndex(of: ")") {
                let prefix = line[line.index(after: line.startIndex)..<closeIdx]
                if Int(prefix) != nil {
                    let name = line[line.index(after: closeIdx)...].trimmingCharacters(in: .whitespaces)
                    currentService = name.isEmpty ? nil : name
                } else if line.contains(needle), let svc = currentService {
                    return svc
                }
            }
        }
        return nil
    }

    static let proxyBypassDomains: [String] = [
        "127.0.0.1", "localhost", "::1", "*.local",
        "169.254.0.0/16", "192.168.0.0/16", "10.0.0.0/8", "172.16.0.0/12", "100.64.0.0/10"
    ]

    /// Enables or disables macOS HTTP/HTTPS/SOCKS system proxy synchronously (safe for applicationWillTerminate).
    static func setSystemProxy(enabled: Bool, port: Int, service: String? = nil) {
        let svc = service ?? primaryNetworkService()
        let cmds: [[String]] = enabled ? [
            ["-setproxybypassdomains", svc] + proxyBypassDomains,
            ["-setwebproxy", svc, "127.0.0.1", "\(port)"],
            ["-setsecurewebproxy", svc, "127.0.0.1", "\(port)"],
            ["-setsocksfirewallproxy", svc, "127.0.0.1", "\(port)"],
            ["-setwebproxystate", svc, "on"],
            ["-setsecurewebproxystate", svc, "on"],
            ["-setsocksfirewallproxystate", svc, "on"]
        ] : [
            ["-setwebproxystate", svc, "off"],
            ["-setsecurewebproxystate", svc, "off"],
            ["-setsocksfirewallproxystate", svc, "off"]
        ]
        for args in cmds {
            _ = try? ProcessRunner.runSync(executable: "/usr/sbin/networksetup", arguments: args)
        }
    }

    /// Enables or disables macOS HTTP/HTTPS/SOCKS system proxy off the main thread.
    static func setSystemProxyAsync(enabled: Bool, port: Int, service: String? = nil) async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                setSystemProxy(enabled: enabled, port: port, service: service)
                continuation.resume()
            }
        }
    }

    /// Copies shell export command for terminal proxy usage to the macOS clipboard.
    @MainActor
    static func copyShellProxyCommand(port: Int) -> String {
        let cmd = "export https_proxy=http://127.0.0.1:\(port) http_proxy=http://127.0.0.1:\(port) all_proxy=socks5://127.0.0.1:\(port)"
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(cmd, forType: .string)
        return cmd
    }

    /// Native macOS Launch at Login via `SMAppService.mainApp`.
    static var isLaunchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setLaunchAtLogin(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

/// Real IPv4 / IPv6 CIDR parser & bitmask matcher backed by Darwin `inet_pton`.
enum CIDRMatcher {
    static func isValidIPv4(_ ip: String) -> Bool {
        var addr = in_addr()
        return ip.withCString { inet_pton(AF_INET, $0, &addr) == 1 }
    }

    static func isValidIPv6(_ ip: String) -> Bool {
        var addr = in6_addr()
        return ip.withCString { inet_pton(AF_INET6, $0, &addr) == 1 }
    }

    static func isValidCIDR(_ cidr: String) -> Bool {
        let parts = cidr.split(separator: "/", maxSplits: 1)
        guard parts.count == 2, let prefix = Int(parts[1]) else { return false }
        let ip = String(parts[0])
        if isValidIPv4(ip) { return (0...32).contains(prefix) }
        if isValidIPv6(ip) { return (0...128).contains(prefix) }
        return false
    }

    static func matches(ip: String, cidr: String) -> Bool {
        let parts = cidr.split(separator: "/", maxSplits: 1)
        guard parts.count == 2, let prefix = Int(parts[1]) else { return false }
        let netIP = String(parts[0])

        var ip4 = in_addr()
        var net4 = in_addr()
        if ip.withCString({ inet_pton(AF_INET, $0, &ip4) == 1 }),
           netIP.withCString({ inet_pton(AF_INET, $0, &net4) == 1 }),
           (0...32).contains(prefix)
        {
            if prefix == 0 { return true }
            let mask: UInt32 = (prefix == 32) ? ~UInt32(0) : (~UInt32(0) << UInt32(32 - prefix))
            return (UInt32(bigEndian: ip4.s_addr) & mask) == (UInt32(bigEndian: net4.s_addr) & mask)
        }

        var ip6 = in6_addr()
        var net6 = in6_addr()
        if ip.withCString({ inet_pton(AF_INET6, $0, &ip6) == 1 }),
           netIP.withCString({ inet_pton(AF_INET6, $0, &net6) == 1 }),
           (0...128).contains(prefix)
        {
            let ipBytes = withUnsafeBytes(of: ip6) { Array($0) }
            let netBytes = withUnsafeBytes(of: net6) { Array($0) }
            let fullBytes = prefix / 8
            let remBits = prefix % 8
            for i in 0..<fullBytes where ipBytes[i] != netBytes[i] {
                return false
            }
            if remBits > 0 {
                let mask: UInt8 = 0xFF << UInt8(8 - remBits)
                if (ipBytes[fullBytes] & mask) != (netBytes[fullBytes] & mask) {
                    return false
                }
            }
            return true
        }

        return false
    }
}
