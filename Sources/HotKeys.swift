import AppKit
import Carbon.HIToolbox

/// The global shortcut. Change the values here to use a different key.
///
/// - Control + Shift + R: show or hide the Roll Call widget.
struct Shortcut {
    let id: UInt32
    let keyCode: UInt32
    let modifiers: UInt32
    let label: String

    static let widget = Shortcut(id: 2, keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(controlKey | shiftKey), label: "⌃⇧R")
}

/// System-wide keyboard shortcuts. They work while any app is in front and need no permission.
///
/// 1. `register` asks macOS to send us the key combination.
/// 2. When it is pressed, macOS calls the handler with the shortcut's id.
/// 3. The handler runs the action stored for that id.
enum HotKeys {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var refs: [EventHotKeyRef] = []
    private static var installed = false

    /// Returns false when macOS refuses the shortcut, for example because it is already taken.
    @discardableResult
    static func register(_ s: Shortcut, action: @escaping () -> Void) -> Bool {
        if !installed {
            installed = true
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hk = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
                let id = hk.id
                DispatchQueue.main.async { HotKeys.actions[id]?() }
                return noErr
            }, 1, &spec, nil, nil)
        }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x524C_434C), id: s.id)   // "RLCL"
        guard RegisterEventHotKey(s.keyCode, s.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr,
              let r = ref else {
            NSLog("RollCall: could not register the %@ shortcut", s.label)
            return false
        }
        refs.append(r)
        actions[s.id] = action
        return true
    }
}
