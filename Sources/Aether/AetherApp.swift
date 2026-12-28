import SwiftUI
import AppKit

/// Coordinates reliable hide-on-close & instant reopen for Aether's main window across Dock clicks,
/// MenuBarExtra popover button, Spotlight relaunch, and menu shortcuts (zero SwiftUI Window-reopen bugs).
@MainActor
final class MainWindowCoordinator: NSObject, NSWindowDelegate {
    weak var window: NSWindow?
    var onVisibilityChange: ((Bool) -> Void)?
    var fallbackOpenWindow: (() -> Void)?
    private var lastReportedVisible: Bool?

    private func reportVisibility(_ visible: Bool) {
        guard lastReportedVisible != visible else { return }
        lastReportedVisible = visible
        onVisibilityChange?(visible)
    }

    private func computeIsVisible(_ win: NSWindow) -> Bool {
        win.isVisible && !win.isMiniaturized && win.occlusionState.contains(.visible)
    }

    func attach(to win: NSWindow) {
        if window !== win {
            window = win
            win.delegate = self
            win.isReleasedWhenClosed = false
        }
        reportVisibility(computeIsVisible(win))
    }

    func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        if let win = window ?? NSApp.windows.first(where: { $0.identifier?.rawValue == "main" || $0.title == "Aether" }) {
            window = win
            if win.delegate !== self {
                win.delegate = self
                win.isReleasedWhenClosed = false
            }
            if win.isMiniaturized {
                win.deminiaturize(nil)
            }
            win.makeKeyAndOrderFront(nil)
            win.orderFrontRegardless()
            reportVisibility(true)
        } else {
            fallbackOpenWindow?()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self else { return }
                NSApp.activate(ignoringOtherApps: true)
                if let win = self.window ?? NSApp.windows.first(where: { $0.identifier?.rawValue == "main" || $0.title == "Aether" }) {
                    win.makeKeyAndOrderFront(nil)
                    win.orderFrontRegardless()
                    self.reportVisibility(true)
                }
            }
        }
    }

    // Intercept red close button: hide window instead of destroying SwiftUI scene,
    // immediately stopping live streams (0% idle CPU) while guaranteeing 100% instant reopen!
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        reportVisibility(false)
        return false
    }

    func windowDidMiniaturize(_ notification: Notification) {
        reportVisibility(false)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        if let win = notification.object as? NSWindow {
            reportVisibility(computeIsVisible(win))
        } else {
            reportVisibility(true)
        }
    }

    /// Stops live streams & animations immediately when covered by a fullscreen app or switched to another Space.
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let win = notification.object as? NSWindow else { return }
        reportVisibility(computeIsVisible(win))
    }
}

/// Zero-overhead invisible bridge to attach `MainWindowCoordinator` to the hosting `NSWindow`.
struct MainWindowAccessor: NSViewRepresentable {
    let coordinator: MainWindowCoordinator

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            if let win = view?.window {
                coordinator.attach(to: win)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let win = nsView.window {
            DispatchQueue.main.async {
                coordinator.attach(to: win)
            }
        }
    }
}

final class AetherAppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (@MainActor () -> Void)?
    var onReopenMainWindow: (@MainActor () -> Void)?
    var onOpenURLs: (@MainActor ([URL]) -> Void)?

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            onTerminate?()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            onReopenMainWindow?()
        }
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            onOpenURLs?(urls)
        }
    }
}

@main
struct AetherApp: App {
    @NSApplicationDelegateAdaptor(AetherAppDelegate.self) private var delegate
    @State private var store: ProxyStore
    @State private var windowCoordinator = MainWindowCoordinator()

    init() {
        let s = ProxyStore()
        _store = State(initialValue: s)
    }

    var body: some Scene {
        // Primary lightweight window (hides cleanly on close -> 0% CPU; instant reopen from Dock / MenuBar / ⌘0)
        Window("Aether", id: "main") {
            MainWindowView(windowCoordinator: windowCoordinator)
                .environment(store)
                .onAppear {
                    bindAppDelegates()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 640)
        .commands {
            CommandMenu("Aether") {
                Button("显示主窗口") {
                    windowCoordinator.showMainWindow()
                }
                .keyboardShortcut("0", modifiers: .command)

                Divider()

                Button("刷新内核状态") {
                    Task { await store.refreshCoreSnapshot() }
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("检测出口与 AI 矩阵") {
                    Task { await store.checkExitPurity(includeMatrix: true) }
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])

                Button(store.maskIPAddresses ? "显示完整 IP 地址" : "开启 IP 打码保护") {
                    store.toggleMaskIPAddresses()
                }
                .keyboardShortcut("h", modifiers: [.command, .shift])

                Divider()

                Button("复制终端代理命令") {
                    store.copyShellProxyCommand()
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])

                Button("清空 Fake-IP / DNS 缓存") {
                    Task { await store.flushFakeIPCache() }
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])

                Divider()

                Button("检查更新…") {
                    store.updater.checkForUpdates(userInitiated: true)
                }
                .keyboardShortcut("u", modifiers: .command)

                Toggle("自动检查并下载更新", isOn: Binding(
                    get: { store.updater.autoCheckEnabled },
                    set: { store.updater.autoCheckEnabled = $0 }
                ))

                Text("当前版本 v\(store.updater.currentVersion)")
                    .disabled(true)
            }
        }

        // Always-ready ultra-light Menu Bar popover
        MenuBarExtra {
            MenuBarPopoverView(onOpenMainWindow: {
                windowCoordinator.showMainWindow()
            })
            .environment(store)
            .onAppear {
                bindAppDelegates()
            }
        } label: {
            if store.showMenuBarSpeed && store.isConnected && store.proxyMode != .direct {
                HStack(spacing: 4) {
                    Image(systemName: menuBarSymbolName)
                        .symbolRenderingMode(.hierarchical)
                    Text(compactMenuBarSpeed)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                }
            } else {
                Image(systemName: menuBarSymbolName)
                    .symbolRenderingMode(.hierarchical)
            }
        }
        .menuBarExtraStyle(.window)
    }

    private var compactMenuBarSpeed: String {
        let down = store.currentDown
        let up = store.currentUp
        if down >= up {
            return "↓\(ByteFormatter.speed(down))"
        }
        return "↑\(ByteFormatter.speed(up))"
    }

    private var menuBarSymbolName: String {
        if !store.isConnected || store.proxyMode == .direct { return "wind.circle" }
        if store.hasPurityAlert { return "exclamationmark.triangle" }
        return "wind"
    }

    private func bindAppDelegates() {
        windowCoordinator.onVisibilityChange = { [store] visible in
            store.setMainWindowVisible(visible)
        }
        store.onShowMainWindowRequested = { [windowCoordinator] in
            windowCoordinator.showMainWindow()
        }
        if delegate.onTerminate == nil {
            delegate.onTerminate = { [store] in
                store.shutdown()
            }
        }
        if delegate.onReopenMainWindow == nil {
            delegate.onReopenMainWindow = { [windowCoordinator] in
                windowCoordinator.showMainWindow()
            }
        }
        if delegate.onOpenURLs == nil {
            delegate.onOpenURLs = { [store, windowCoordinator] urls in
                windowCoordinator.showMainWindow()
                for url in urls {
                    Task { await store.handleIncomingURL(url) }
                }
            }
        }
    }
}
