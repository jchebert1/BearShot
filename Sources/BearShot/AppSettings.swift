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

/// One-time cleanup after the app was renamed from SnapMark to Bear Shot.
@MainActor
enum RenameMigration {
    static func run() {
        // Load the library now: this also moves the old SnapMark folders to their new names.
        _ = LibraryStore.shared
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "migratedToBearShot") else { return }
        defaults.set(true, forKey: "migratedToBearShot")

        // Launch at login was registered for SnapMark.app, and macOS won't let Bear Shot take that
        // entry over. Register Bear Shot itself; if the old entry blocks it, Settings explains the fix.
        if defaults.bool(forKey: "didFirstLaunch"), LoginItem.status != .enabled {
            do {
                try SMAppService.mainApp.register()
            } catch {
                NSLog("Bear Shot: couldn't turn on launch at login: \(error)")
                LoginItem.oldEntryMayBlock = true
            }
        }

        // Move the old app to the Trash so there aren't two copies fighting over the shortcuts.
        let olds = oldApps()
        guard !olds.isEmpty else { return }
        NSWorkspace.shared.recycle(olds) { _, error in
            if let error { NSLog("Bear Shot: couldn't move the old SnapMark.app to the Trash: \(error)") }
        }
    }

    private static func oldApps() -> [URL] {
        let me = Bundle.main.bundleURL.standardizedFileURL
        return [URL(fileURLWithPath: "/Applications"),
                FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
            .map { $0.appendingPathComponent("SnapMark.app").standardizedFileURL }
            .filter { $0 != me && Bundle(url: $0)?.bundleIdentifier == Bundle.main.bundleIdentifier }
    }
}

@MainActor
enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var isEnabled: Bool { status == .enabled }

    static func setEnabled(_ on: Bool) throws {
        if on {
            if status != .enabled { try SMAppService.mainApp.register() }
            oldEntryMayBlock = false
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    /// Set when turning launch at login on failed after the rename from SnapMark: the old
    /// "SnapMark" login item has to be removed in System Settings first.
    static var oldEntryMayBlock: Bool {
        get { UserDefaults.standard.bool(forKey: "loginItemBlockedBySnapMark") }
        set { UserDefaults.standard.set(newValue, forKey: "loginItemBlockedBySnapMark") }
    }

    static let oldEntryHint = """
        macOS still has the old “SnapMark” login item. In System Settings › General › Login Items, \
        select SnapMark and click −, then turn this on again.
        """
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
            // First time: macOS shows its own prompt and adds Bear Shot to the list.
            CGRequestScreenCaptureAccess()
            return false
        }
        // Later attempts: show our alert first. macOS's own request runs only after the user
        // picks a button, so the two prompts never stack.
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Bear Shot needs Screen Recording permission"
        alert.informativeText = """
            In System Settings › Privacy & Security › Screen & System Audio Recording, turn on Bear Shot, \
            then click Reopen Bear Shot here.

            If Bear Shot is already switched on but this keeps appearing, select it and remove it with \
            the − button, then press your capture shortcut and click Open System Settings again. \
            (After a rebuild, macOS treats Bear Shot as a new app.)
            """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Reopen Bear Shot")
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

    /// Re-adds Bear Shot to the Screen Recording list (if it was removed) and opens that page.
    static func requestAndOpenSettings() {
        CGRequestScreenCaptureAccess()
        openScreenRecordingSettings()
    }

    /// Quits and starts Bear Shot again; macOS only applies a new Screen Recording grant to a fresh launch.
    static func relaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.7; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }
}
