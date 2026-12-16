import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ViewState private var launchAtLogin = LoginItem.isEnabled
    @ViewState private var loginMessage: String? =
        LoginItem.oldEntryMayBlock && !LoginItem.isEnabled ? LoginItem.oldEntryHint : nil
    @ViewState private var permissionGranted = Permissions.screenRecordingGranted

    var body: some View {
        Form {
            Section {
                LabeledContent("Capture area") { ShortcutRecorder(action: .capture) }
                LabeledContent("Open Screenshot History") { ShortcutRecorder(action: .history) }
                Text("Click the shortcut, then press 2–3 keys: one or two modifiers (⌘ ⌥ ⌃ ⇧) plus a key. Esc cancels.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Keyboard")
            }

            Section {
                Toggle("Launch Bear Shot at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in setLaunchAtLogin(on) }
                if let loginMessage {
                    Text(loginMessage).font(.caption).foregroundStyle(.orange)
                }
                Toggle("Open the editor after each capture", isOn: $settings.openEditorAfterCapture)
                Toggle("Play capture sound", isOn: $settings.playSound)
            } header: {
                Text("General")
            }

            Section {
                LabeledContent("Saved to") {
                    HStack {
                        Text((LibraryStore.shared.picturesDir.path as NSString).abbreviatingWithTildeInPath)
                            .truncationMode(.middle)
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                        Button("Show") { NSWorkspace.shared.open(LibraryStore.shared.picturesDir) }
                    }
                }
                Text("Every capture is copied to the clipboard. Editing a capture replaces the clipboard with the marked-up version. Images are saved as lossless PNG at each display's full native resolution and color space (Display P3 where supported), never compressed or scaled down.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Screenshots")
            }

            Section {
                LabeledContent("Screen Recording") {
                    if permissionGranted {
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        HStack {
                            Label("Not allowed", systemImage: "xmark.circle.fill").foregroundStyle(.orange)
                            Button("Open Settings") { Permissions.requestAndOpenSettings() }
                            Button("Reopen") { Permissions.relaunch() }
                        }
                    }
                }
            } header: {
                Text("Permissions")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissionGranted = Permissions.screenRecordingGranted
            launchAtLogin = LoginItem.isEnabled
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            try LoginItem.setEnabled(on)
            loginMessage = LoginItem.status == .requiresApproval
                ? "Approve Bear Shot in System Settings › General › Login Items."
                : nil
        } catch {
            loginMessage = on && LoginItem.oldEntryMayBlock ? LoginItem.oldEntryHint : error.localizedDescription
        }
    }
}

/// Click, then press the new shortcut.
struct ShortcutRecorder: View {
    let action: HotKeyAction
    @ObservedObject private var settings = AppSettings.shared
    @ViewState private var recording = false
    @ViewState private var liveModifiers = ""
    @ViewState private var error: String?
    @ViewState private var monitor: Any?

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 6) {
                Button(action: toggle) {
                    Text(recording ? (liveModifiers.isEmpty ? "Press keys…" : liveModifiers + "…") : settings.shortcut(for: action).display)
                        .font(.system(.body, design: .rounded).weight(.semibold))
                        .frame(minWidth: 110)
                }
                .buttonStyle(.bordered)
                .tint(recording ? .accentColor : nil)
                if settings.shortcut(for: action) != action.defaultShortcut && !recording {
                    Button("Reset") { settings.setShortcut(action.defaultShortcut, for: action) }
                        .help("Back to \(action.defaultShortcut.display)")
                }
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.red).multilineTextAlignment(.trailing)
            } else if let taken = settings.hotKeyErrors[action] {
                Text(taken).font(.caption).foregroundStyle(.red).multilineTextAlignment(.trailing)
            }
        }
        .onDisappear(perform: stop)
    }

    private func toggle() { recording ? stop() : start() }

    private func start() {
        error = nil
        recording = true
        liveModifiers = ""
        HotKeyManager.shared.unregisterAll()   // so the current shortcuts can be pressed again
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            handle(event)
            return nil
        }
    }

    private func handle(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(Shortcut.relevantFlags)
        if event.type == .flagsChanged {
            liveModifiers = Shortcut.symbols(for: flags)
            return
        }
        if event.keyCode == 53 && flags.isEmpty {   // Esc
            stop()
            return
        }
        if let problem = Shortcut.validationError(keyCode: event.keyCode, flags: flags) {
            error = problem
            NSSound.beep()
            return
        }
        let new = Shortcut(keyCode: event.keyCode, flags: flags)
        for other in HotKeyAction.allCases where other != action {
            let existing = settings.shortcut(for: other)
            if existing.keyCode == new.keyCode && existing.carbonModifiers == new.carbonModifiers {
                error = "\(new.display) is already used for \(other.purpose). Pick another."
                NSSound.beep()
                return
            }
        }
        error = nil
        settings.setShortcut(new, for: action)
        stop()
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording {
            recording = false
            liveModifiers = ""
            settings.applyShortcuts()
        }
    }
}
