import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainMenu.install(delegate: self)
        RenameMigration.run()
        setupStatusItem()

        HotKeyManager.shared.handlers = [
            .capture: { CaptureService.shared.capture(.area) },
            .history: { Windows.showHistory() },
        ]
        AppSettings.shared.applyShortcuts()

        observers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { Windows.windowClosed() }
            })

        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "didFirstLaunch") {
            defaults.set(true, forKey: "didFirstLaunch")
            try? LoginItem.setEnabled(true)
            Windows.showHistory()
        }

        // `--open <image>` opens a file straight into the editor.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--open"), i + 1 < args.count {
            importImage(URL(fileURLWithPath: args[i + 1]))
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { Windows.showHistory() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        EditorWindowController.flushAll()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach(importImage)
    }

    // MARK: Status bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Bear Shot")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Bear Shot"
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let shortcut = AppSettings.shared.shortcut

        let area = addItem(menu, "Capture Area", #selector(captureArea), symbol: "viewfinder")
        if let key = shortcut.menuKeyEquivalent {
            area.keyEquivalent = key
            area.keyEquivalentModifierMask = shortcut.cocoaModifiers
        }
        addItem(menu, "Capture Window", #selector(captureWindow), symbol: "macwindow")
        addItem(menu, "Capture Full Screen", #selector(captureScreen), symbol: "display")
        menu.addItem(.separator())
        let last = addItem(menu, "Edit Last Screenshot", #selector(editLast), symbol: "pencil.tip")
        last.isEnabled = !LibraryStore.shared.items.isEmpty
        let history = addItem(menu, "Screenshot History…", #selector(showHistory), symbol: "photo.on.rectangle")
        let historyShortcut = AppSettings.shared.historyShortcut
        if let key = historyShortcut.menuKeyEquivalent {
            history.keyEquivalent = key
            history.keyEquivalentModifierMask = historyShortcut.cocoaModifiers
        }
        addItem(menu, "Open Image in Editor…", #selector(openImage), symbol: "photo.badge.plus")
        addItem(menu, "Open Screenshots Folder", #selector(openFolder), symbol: "folder")
        menu.addItem(.separator())
        addItem(menu, "Settings…", #selector(openSettings(_:)), key: ",", symbol: "gearshape")
        let quit = NSMenuItem(title: "Quit Bear Shot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    @discardableResult
    private func addItem(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "", symbol: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        menu.addItem(item)
        return item
    }

    // MARK: Actions

    @objc func captureArea() { CaptureService.shared.capture(.area) }
    @objc func captureWindow() { CaptureService.shared.capture(.window) }
    @objc func captureScreen() { CaptureService.shared.capture(.screen) }
    @objc func showHistory() { Windows.showHistory() }
    @objc func openSettings(_ sender: Any?) { Windows.showSettings() }
    @objc func openFolder() { NSWorkspace.shared.open(LibraryStore.shared.picturesDir) }

    @objc func editLast() {
        if let item = LibraryStore.shared.items.first { EditorWindowController.show(item) }
    }

    @objc func openImage() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { panel.urls.forEach(importImage) }
    }

    func importImage(_ url: URL) {
        guard let item = LibraryStore.shared.addCapture(from: url, moveSource: false) else {
            let alert = NSAlert()
            alert.messageText = "Bear Shot couldn't open “\(url.lastPathComponent)”."
            alert.runModal()
            return
        }
        EditorWindowController.show(item)
    }
}

// MARK: - Windows

@MainActor
enum Windows {
    private static var history: NSWindow?
    private static var settings: NSWindow?

    /// Brings a window forward even when another app is active, showing a Dock icon while open.
    static func bringToFront(_ window: NSWindow) {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    static func showHistory() {
        if history == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = "Bear Shot"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: HistoryView())
            w.minSize = NSSize(width: 640, height: 420)
            w.center()
            w.setFrameAutosaveName("SnapMarkHistory")
            history = w
        }
        bringToFront(history!)
    }

    static func showSettings() {
        if settings == nil {
            let host = NSHostingController(rootView: SettingsView())
            let w = NSWindow(contentViewController: host)
            w.title = "Bear Shot Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            settings = w
        }
        bringToFront(settings!)
    }

    /// Hide the Dock icon again once no windows are open.
    static func windowClosed() {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let anyOpen = NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel) }
                if !anyOpen { NSApp.setActivationPolicy(.accessory) }
            }
        }
    }
}

// MARK: - Main menu (shown while a Bear Shot window is open)

@MainActor
enum MainMenu {
    static func install(delegate: AppDelegate) {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            item.submenu = menu
            main.addItem(item)
            return menu
        }
        func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ key: String = "",
                 _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = mods
            item.target = target
            menu.addItem(item)
        }

        let app = submenu("Bear Shot")
        add(app, "About Bear Shot", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        app.addItem(.separator())
        add(app, "Settings…", #selector(AppDelegate.openSettings(_:)), ",", target: delegate)
        app.addItem(.separator())
        add(app, "Hide Bear Shot", #selector(NSApplication.hide(_:)), "h")
        add(app, "Quit Bear Shot", #selector(NSApplication.terminate(_:)), "q")

        let file = submenu("File")
        add(file, "New Screenshot", #selector(AppDelegate.captureArea), target: delegate)
        add(file, "Open Image…", #selector(AppDelegate.openImage), "o", target: delegate)
        add(file, "Screenshot History", #selector(AppDelegate.showHistory), "y", target: delegate)
        file.addItem(.separator())
        add(file, "Save As…", #selector(EditorWindowController.saveDocumentAs(_:)), "s", [.command, .shift])
        add(file, "Close Window", #selector(NSWindow.performClose(_:)), "w")

        let edit = submenu("Edit")
        add(edit, "Undo", Selector(("undo:")), "z")
        add(edit, "Redo", Selector(("redo:")), "z", [.command, .shift])
        edit.addItem(.separator())
        add(edit, "Cut", #selector(NSText.cut(_:)), "x")
        add(edit, "Copy", #selector(NSText.copy(_:)), "c")
        add(edit, "Paste", #selector(NSText.paste(_:)), "v")
        add(edit, "Delete", #selector(NSText.delete(_:)))
        add(edit, "Select All", #selector(NSText.selectAll(_:)), "a")

        let view = submenu("View")
        add(view, "Zoom In", #selector(CanvasView.zoomIn(_:)), "=")
        let zoomInPlus = NSMenuItem(title: "Zoom In", action: #selector(CanvasView.zoomIn(_:)), keyEquivalent: "+")
        zoomInPlus.keyEquivalentModifierMask = .command
        zoomInPlus.isHidden = true
        zoomInPlus.allowsKeyEquivalentWhenHidden = true
        view.addItem(zoomInPlus)
        add(view, "Zoom Out", #selector(CanvasView.zoomOut(_:)), "-")
        add(view, "Actual Size", #selector(CanvasView.zoomToActualSize(_:)), "0")
        add(view, "Zoom to Fit", #selector(CanvasView.zoomToFit(_:)), "9")
        view.addItem(.separator())
        add(view, "Pixel Loupe (L)", #selector(CanvasView.toggleLoupe(_:)))

        let window = submenu("Window")
        add(window, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(window, "Zoom", #selector(NSWindow.performZoom(_:)))
        NSApp.windowsMenu = window

        NSApp.mainMenu = main
    }
}
