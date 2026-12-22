import SwiftUI
import AppKit

final class AetherAppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (@MainActor () -> Void)?

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            onTerminate?()
        }
    }
}

@main
struct AetherApp: App {
    @NSApplicationDelegateAdaptor(AetherAppDelegate.self) private var delegate
    @State private var store: ProxyStore

    init() {
        let s = ProxyStore()
        _store = State(initialValue: s)
    }

    var body: some Scene {
        // Primary lightweight window (can be closed; MenuBarExtra stays alive at ~0% CPU)
        Window("Aether", id: "main") {
            MainWindowView()
                .environment(store)
                .onAppear {
                    bindTerminationIfNeeded()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 640)
        .commands {
            CommandMenu("Aether") {
                Button("刷新内核状态") {
                    Task { await store.refreshCoreSnapshot() }
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("检测出口与 AI 矩阵") {
                    Task { await store.checkExitPurity(includeMatrix: true) }
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])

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
            MenuBarPopoverView()
                .environment(store)
                .onAppear {
                    bindTerminationIfNeeded()
                }
        } label: {
            Image(systemName: menuBarSymbolName)
                .symbolRenderingMode(.hierarchical)
        }
        .menuBarExtraStyle(.window)
    }

    private var menuBarSymbolName: String {
        if !store.isConnected { return "wind.circle" }
        if store.hasPurityAlert { return "exclamationmark.triangle" }
        return "wind"
    }

    private func bindTerminationIfNeeded() {
        if delegate.onTerminate == nil {
            delegate.onTerminate = { [store] in
                store.shutdown()
            }
        }
    }
}
