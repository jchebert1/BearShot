import AppKit
import Carbon.HIToolbox

/// A global shortcut: 1–2 modifiers plus one key (2–3 keys total).
struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var keyName: String

    static let defaultShortcut = Shortcut(keyCode: UInt32(kVK_ANSI_A),
                                          carbonModifiers: UInt32(cmdKey | shiftKey),
                                          keyName: "A")

    init(keyCode: UInt32, carbonModifiers: UInt32, keyName: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.keyName = keyName
    }

    init(keyCode: UInt16, flags: NSEvent.ModifierFlags) {
        self.keyCode = UInt32(keyCode)
        carbonModifiers = Shortcut.carbon(from: flags)
        keyName = Shortcut.keyName(for: keyCode)
    }

    static let relevantFlags: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    static func carbon(from f: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        return m
    }

    var cocoaModifiers: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if carbonModifiers & UInt32(cmdKey) != 0 { f.insert(.command) }
        if carbonModifiers & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if carbonModifiers & UInt32(optionKey) != 0 { f.insert(.option) }
        if carbonModifiers & UInt32(controlKey) != 0 { f.insert(.control) }
        return f
    }

    static func symbols(for f: NSEvent.ModifierFlags) -> String {
        var s = ""
        if f.contains(.control) { s += "⌃" }
        if f.contains(.option) { s += "⌥" }
        if f.contains(.shift) { s += "⇧" }
        if f.contains(.command) { s += "⌘" }
        return s
    }

    var display: String { Shortcut.symbols(for: cocoaModifiers) + keyName }

    /// Returns a reason the combination can't be used, or nil if it's fine.
    static func validationError(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> String? {
        let mods = flags.intersection(relevantFlags)
        let count = [NSEvent.ModifierFlags.command, .shift, .option, .control].filter { mods.contains($0) }.count
        if count == 0 { return "Hold at least one modifier (⌘ ⌥ ⌃ ⇧). Shortcuts need 2–3 keys." }
        if count > 2 { return "Too many keys. Use at most 3 keys: up to 2 modifiers plus 1 key." }
        if mods == .shift { return "⇧ alone would block normal typing. Add ⌘, ⌥ or ⌃." }
        let reservedWithCommand: Set<Int> = [kVK_ANSI_Q, kVK_ANSI_W, kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_X,
                                             kVK_ANSI_Z, kVK_ANSI_A, kVK_ANSI_S, kVK_ANSI_H, kVK_ANSI_M,
                                             kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_T, kVK_ANSI_F,
                                             kVK_Tab, kVK_Space]
        if mods == .command && reservedWithCommand.contains(Int(keyCode)) {
            return "⌘\(keyName(for: keyCode)) is a standard shortcut every app uses. Pick another."
        }
        if mods == [.command, .shift] && Int(keyCode) == kVK_ANSI_Z {
            return "⇧⌘Z is Redo in almost every app. Pick another."
        }
        return nil
    }

    // MARK: Key names

    private static let functionKeys: [UInt16: Int] = [
        122: 1, 120: 2, 99: 3, 118: 4, 96: 5, 97: 6, 98: 7, 100: 8, 101: 9, 109: 10,
        103: 11, 111: 12, 105: 13, 107: 14, 113: 15, 106: 16, 64: 17, 79: 18, 80: 19, 90: 20,
    ]

    private static let specialNames: [UInt16: String] = [
        36: "↩", 76: "⌤", 48: "⇥", 49: "Space", 51: "⌫", 117: "⌦", 53: "⎋",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
    ]

    static func keyName(for keyCode: UInt16) -> String {
        if let n = functionKeys[keyCode] { return "F\(n)" }
        if let s = specialNames[keyCode] { return s }
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return "Key \(keyCode)"
        }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return "Key \(keyCode)" }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeyState,
                                    chars.count, &length, &chars)
        guard status == noErr, length > 0 else { return "Key \(keyCode)" }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }

    /// Key equivalent string for showing the shortcut in an NSMenu.
    var menuKeyEquivalent: String? {
        let code = UInt16(keyCode)
        if let n = Shortcut.functionKeys[code], let scalar = UnicodeScalar(NSF1FunctionKey + n - 1) {
            return String(Character(scalar))
        }
        switch code {
        case 49: return " "
        case 36: return "\r"
        case 123: return String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!))
        case 124: return String(Character(UnicodeScalar(NSRightArrowFunctionKey)!))
        case 125: return String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))
        case 126: return String(Character(UnicodeScalar(NSUpArrowFunctionKey)!))
        default: break
        }
        return keyName.count == 1 ? keyName.lowercased() : nil
    }
}

/// What a global shortcut does.
enum HotKeyAction: UInt32, CaseIterable {
    case capture = 1
    case history = 2

    var title: String {
        switch self {
        case .capture: return "Capture shortcut"
        case .history: return "History shortcut"
        }
    }

    var purpose: String {
        switch self {
        case .capture: return "capturing an area"
        case .history: return "opening Screenshot History"
        }
    }

    var defaultShortcut: Shortcut {
        switch self {
        case .capture: return .defaultShortcut
        case .history: return Shortcut(keyCode: UInt32(kVK_ANSI_H), carbonModifiers: UInt32(cmdKey | shiftKey), keyName: "H")
        }
    }

    var defaultsKey: String {
        switch self {
        case .capture: return "shortcut"
        case .history: return "historyShortcut"
        }
    }
}

/// Registers system-wide hotkeys through Carbon (needs no extra permissions).
@MainActor
final class HotKeyManager {
    static let shared = HotKeyManager()
    var handlers: [HotKeyAction: () -> Void] = [:]
    private var refs: [HotKeyAction: EventHotKeyRef] = [:]
    private var handlerRef: EventHandlerRef?

    @discardableResult
    func register(_ s: Shortcut, for action: HotKeyAction) -> Bool {
        unregister(action)
        installHandlerIfNeeded()
        let hotKeyID = EventHotKeyID(signature: OSType(0x534E_4D4B), id: action.rawValue) // 'SNMK'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(s.keyCode, s.carbonModifiers, hotKeyID,
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs[action] = ref
        return true
    }

    func unregister(_ action: HotKeyAction) {
        if let r = refs.removeValue(forKey: action) { UnregisterEventHotKey(r) }
    }

    func unregisterAll() {
        for action in HotKeyAction.allCases { unregister(action) }
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, let action = HotKeyAction(rawValue: id.id) else { return noErr }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { HotKeyManager.shared.handlers[action]?() }
            }
            return noErr
        }, 1, &spec, nil, &handlerRef)
    }
}
