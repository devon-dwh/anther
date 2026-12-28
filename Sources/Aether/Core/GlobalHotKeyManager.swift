import Foundation
import Carbon.HIToolbox

/// System-wide macOS global hotkeys using native Carbon EventHotKey (zero Accessibility permission required).
/// - ⌃⌥⌘ M : Cycle proxy mode (Rule → Global → Direct)
/// - ⌃⌥⌘ H : Toggle IP address masking
/// - ⌃⌥⌘ A : Show / focus Aether main window
@MainActor
final class GlobalHotKeyManager {
    enum Action: UInt32 {
        case cycleProxyMode = 1
        case toggleIPMask = 2
        case showMainWindow = 3
    }

    var onAction: ((Action) -> Void)?

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private(set) var isEnabled: Bool = false

    private static weak var sharedInstance: GlobalHotKeyManager?

    func setEnabled(_ enabled: Bool) {
        if enabled == isEnabled { return }
        if enabled {
            registerAll()
        } else {
            unregisterAll()
        }
    }

    func registerAll() {
        unregisterAll()
        Self.sharedInstance = self

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, eventRef, _ in
            guard let eventRef else { return noErr }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, let action = Action(rawValue: hotKeyID.id) else {
                return noErr
            }
            Task { @MainActor in
                GlobalHotKeyManager.sharedInstance?.onAction?(action)
            }
            return noErr
        }

        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            nil,
            &eventHandlerRef
        )
        guard installStatus == noErr else { return }

        let signature: OSType = 0x41455448 // 'AETH'
        let modifiers = UInt32(controlKey | optionKey | cmdKey)

        let bindings: [(Action, UInt32)] = [
            (.cycleProxyMode, UInt32(kVK_ANSI_M)),
            (.toggleIPMask, UInt32(kVK_ANSI_H)),
            (.showMainWindow, UInt32(kVK_ANSI_A))
        ]

        for (action, keyCode) in bindings {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: signature, id: action.rawValue)
            if RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref {
                hotKeyRefs.append(ref)
            }
        }
        isEnabled = !hotKeyRefs.isEmpty
    }

    func unregisterAll() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
        isEnabled = false
    }
}
