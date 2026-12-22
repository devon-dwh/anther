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

    /// Detects active primary network service name (usually "Wi-Fi").
    static func primaryNetworkService() -> String {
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

    /// Enables or disables macOS HTTP/HTTPS/SOCKS system proxy synchronously (safe for applicationWillTerminate).
    static func setSystemProxy(enabled: Bool, port: Int, service: String? = nil) {
        let svc = service ?? primaryNetworkService()
        let cmds: [[String]] = enabled ? [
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
    static func setSystemProxyAsync(enabled: Bool, port: Int) async {
        await Task.detached(priority: .userInitiated) {
            setSystemProxy(enabled: enabled, port: port)
        }.value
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
