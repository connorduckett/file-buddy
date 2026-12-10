import AppKit
import Carbon.HIToolbox

/// Shortcuts offered in the right-click menu. All reachable with the left hand.
enum HotKeyChoice: String, CaseIterable {
    case controlOptionF, controlOptionSpace, controlOptionD, off

    static let defaultChoice: HotKeyChoice = .controlOptionF
    private static let key = "summonHotKey"

    static var saved: HotKeyChoice {
        get { HotKeyChoice(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? defaultChoice }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    var title: String {
        switch self {
        case .controlOptionF: return "⌃⌥F"
        case .controlOptionSpace: return "⌃⌥Space"
        case .controlOptionD: return "⌃⌥D"
        case .off: return "Off"
        }
    }

    fileprivate var keyCode: UInt32? {
        switch self {
        case .controlOptionF: return UInt32(kVK_ANSI_F)
        case .controlOptionSpace: return UInt32(kVK_Space)
        case .controlOptionD: return UInt32(kVK_ANSI_D)
        case .off: return nil
        }
    }

    fileprivate var modifiers: UInt32 { UInt32(controlKey | optionKey) }
}

/// A system-wide shortcut via Carbon's RegisterEventHotKey. Unlike key monitors it needs
/// no Accessibility permission, and it still fires while you're dragging a file.
enum HotKey {
    static var onPress: (() -> Void)?
    private static var hotKeyRef: EventHotKeyRef?
    private static var handlerInstalled = false

    @discardableResult
    static func register(_ choice: HotKeyChoice) -> Bool {
        unregister()
        guard let code = choice.keyCode else { return true }
        if !handlerInstalled {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { HotKey.onPress?() }
                return noErr
            }, 1, &spec, nil, nil)
            handlerInstalled = true
        }
        let id = EventHotKeyID(signature: OSType(0x4642_4459), id: 1)  // "FBDY"
        let status = RegisterEventHotKey(code, choice.modifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        if status != noErr { NSLog("File Buddy: couldn't register \(choice.title) (\(status)); another app may use it.") }
        return status == noErr
    }

    static func unregister() {
        if let ref = hotKeyRef { UnregisterEventHotKey(ref) }
        hotKeyRef = nil
    }
}
