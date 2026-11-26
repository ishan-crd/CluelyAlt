import Carbon.HIToolbox
import AppKit

/// System-wide shortcuts via Carbon's RegisterEventHotKey — no Accessibility permission needed.
final class HotKeys {
    static let shared = HotKeys()
    private var handlers: [UInt32: () -> Void] = [:]
    private var entries: [(id: UInt32, binding: Binding, alwaysOn: Bool, ref: EventHotKeyRef?)] = []
    private var nextID: UInt32 = 1
    private var installed = false

    struct Binding {
        let key: Int          // kVK_* virtual key code
        let modifiers: Int    // cmdKey | shiftKey | optionKey | controlKey
        let display: String
        let title: String
    }

    /// `alwaysOn` shortcuts stay registered while Veil is hidden; the rest are released so apps get
    /// their keys back (e.g. ⌘↵ to send in Slack) whenever the overlay is hidden.
    func register(_ b: Binding, alwaysOn: Bool = false, action: @escaping () -> Void) {
        installIfNeeded()
        let id = nextID; nextID += 1
        handlers[id] = action
        entries.append((id, b, alwaysOn, attach(b, id: id)))
    }

    func setActive(_ active: Bool) {
        for i in entries.indices where !entries[i].alwaysOn {
            if active, entries[i].ref == nil {
                entries[i].ref = attach(entries[i].binding, id: entries[i].id)
            } else if !active, let ref = entries[i].ref {
                UnregisterEventHotKey(ref)
                entries[i].ref = nil
            }
        }
    }

    private func attach(_ b: Binding, id: UInt32) -> EventHotKeyRef? {
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x5645494C), id: id) // 'VEIL'
        let status = RegisterEventHotKey(UInt32(b.key), UInt32(b.modifiers), hkID, GetApplicationEventTarget(), 0, &ref)
        if status != noErr { Log.info("could not register hotkey \(b.display) (\(status))") }
        return ref
    }

    private func installIfNeeded() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { HotKeys.shared.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

enum Shortcuts {
    static let assist = HotKeys.Binding(key: kVK_Return, modifiers: cmdKey, display: "⌘ ↵", title: "Ask AI (what should I say?)")
    static let toggle = HotKeys.Binding(key: kVK_ANSI_Backslash, modifiers: cmdKey, display: "⌘ \\", title: "Show / hide")
    static let type = HotKeys.Binding(key: kVK_Return, modifiers: cmdKey | shiftKey, display: "⌘ ⇧ ↵", title: "Type a question")
    static let listen = HotKeys.Binding(key: kVK_ANSI_L, modifiers: cmdKey | shiftKey, display: "⌘ ⇧ L", title: "Start / stop listening")
    static let code = HotKeys.Binding(key: kVK_ANSI_E, modifiers: cmdKey | shiftKey | optionKey, display: "⌘ ⌥ ⇧ E", title: "Where is this in the code?")
    static let clear = HotKeys.Binding(key: kVK_ANSI_K, modifiers: cmdKey | shiftKey, display: "⌘ ⇧ K", title: "Clear session")
    static let clickThrough = HotKeys.Binding(key: kVK_ANSI_T, modifiers: cmdKey | shiftKey | optionKey, display: "⌘ ⌥ ⇧ T", title: "Toggle click-through")
    static let up = HotKeys.Binding(key: kVK_UpArrow, modifiers: cmdKey | controlKey, display: "⌃ ⌘ ↑", title: "Move up")
    static let down = HotKeys.Binding(key: kVK_DownArrow, modifiers: cmdKey | controlKey, display: "⌃ ⌘ ↓", title: "Move down")
    static let left = HotKeys.Binding(key: kVK_LeftArrow, modifiers: cmdKey | controlKey, display: "⌃ ⌘ ←", title: "Move left")
    static let right = HotKeys.Binding(key: kVK_RightArrow, modifiers: cmdKey | controlKey, display: "⌃ ⌘ →", title: "Move right")
    static let prev = HotKeys.Binding(key: kVK_ANSI_LeftBracket, modifiers: cmdKey | shiftKey | optionKey, display: "⌘ ⌥ ⇧ [", title: "Previous answer")
    static let next = HotKeys.Binding(key: kVK_ANSI_RightBracket, modifiers: cmdKey | shiftKey | optionKey, display: "⌘ ⌥ ⇧ ]", title: "Next answer")

    static let all = [assist, toggle, type, listen, code, clear, clickThrough, up, down, left, right, prev, next]
}
