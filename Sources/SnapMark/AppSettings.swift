import AppKit
import ServiceManagement

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let defaults = UserDefaults.standard

    /// Capture-area shortcut.
    @Published var shortcut: Shortcut {
        didSet { save(shortcut, for: .capture) }
    }
    /// Open-Screenshot-History shortcut.
    @Published var historyShortcut: Shortcut {
        didSet { save(historyShortcut, for: .history) }
    }
    @Published var openEditorAfterCapture: Bool {
        didSet { defaults.set(openEditorAfterCapture, forKey: "openEditorAfterCapture") }
    }
    @Published var playSound: Bool {
        didSet { defaults.set(playSound, forKey: "playSound") }
    }
    /// Shortcuts that macOS refused because another app already registered them.
    @Published private(set) var hotKeyErrors: [HotKeyAction: String] = [:]

    private init() {
        shortcut = Self.load(.capture, from: defaults)
        historyShortcut = Self.load(.history, from: defaults)
        openEditorAfterCapture = defaults.object(forKey: "openEditorAfterCapture") as? Bool ?? true
        playSound = defaults.object(forKey: "playSound") as? Bool ?? true
    }

    private static func load(_ action: HotKeyAction, from defaults: UserDefaults) -> Shortcut {
        if let data = defaults.data(forKey: action.defaultsKey),
           let s = try? JSONDecoder().decode(Shortcut.self, from: data) {
            return s
        }
        return action.defaultShortcut
    }

    private func save(_ s: Shortcut, for action: HotKeyAction) {
        if let data = try? JSONEncoder().encode(s) { defaults.set(data, forKey: action.defaultsKey) }
        apply(action)
    }

    func shortcut(for action: HotKeyAction) -> Shortcut {
        action == .capture ? shortcut : historyShortcut
    }

    func setShortcut(_ s: Shortcut, for action: HotKeyAction) {
        if action == .capture { shortcut = s } else { historyShortcut = s }
    }

    func applyShortcuts() {
        for action in HotKeyAction.allCases { apply(action) }
    }

    private func apply(_ action: HotKeyAction) {
        let s = shortcut(for: action)
        if HotKeyManager.shared.register(s, for: action) {
            hotKeyErrors[action] = nil
        } else {
            hotKeyErrors[action] = "\(s.display) is already taken by another app. Choose a different shortcut."
        }
    }
}

@MainActor
enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var isEnabled: Bool { status == .enabled }

    static func setEnabled(_ on: Bool) throws {
        if on {
            if status != .enabled { try SMAppService.mainApp.register() }
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

@MainActor
enum Permissions {
    static var screenRecordingGranted: Bool { CGPreflightScreenCaptureAccess() }

    static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Returns true when capture can proceed; otherwise walks the user through granting access.
    static func ensureScreenRecording() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "askedScreenRecording") {
            defaults.set(true, forKey: "askedScreenRecording")
            // First time: macOS shows its own prompt and adds SnapMark to the list.
            CGRequestScreenCaptureAccess()
            return false
        }
        // Later attempts: show our alert first. macOS's own request runs only after the user
        // picks a button, so the two prompts never stack.
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "SnapMark needs Screen Recording permission"
        alert.informativeText = """
            In System Settings › Privacy & Security › Screen & System Audio Recording, turn on SnapMark, \
            then click Reopen SnapMark here.

            If SnapMark is already switched on but this keeps appearing, select it and remove it with \
            the − button, then press your capture shortcut and click Open System Settings again. \
            (After a rebuild, macOS treats SnapMark as a new app.)
            """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Reopen SnapMark")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            requestAndOpenSettings()
        case .alertSecondButtonReturn:
            relaunch()
        default:
            break
        }
        return false
    }

    /// Re-adds SnapMark to the Screen Recording list (if it was removed) and opens that page.
    static func requestAndOpenSettings() {
        CGRequestScreenCaptureAccess()
        openScreenRecordingSettings()
    }

    /// Quits and starts SnapMark again; macOS only applies a new Screen Recording grant to a fresh launch.
    static func relaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.7; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }
}
