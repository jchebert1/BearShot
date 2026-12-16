import AppKit
import Combine
import UniformTypeIdentifiers

@MainActor
final class EditorModel: ObservableObject {
    let itemID: UUID
    let base: CGImage
    let scale: CGFloat
    let fullRect: CGRect

    @Published var doc: EditDocument
    @Published var tool: Tool = .arrow {
        didSet {
            if tool != .select && tool != .crop { lastDrawingTool = tool }
            if tool == .crop { selectedID = nil }
        }
    }
    @Published var color: RGBA { didSet { colorChanged(from: oldValue) } }
    /// Mark size in points (see StrokeSize).
    @Published var size: CGFloat { didSet { sizeChanged(from: oldValue) } }
    @Published var selectedID: UUID? { didSet { selectionChanged(from: oldValue) } }
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var flash: String?
    /// Zoom shown in the toolbar; the canvas owns the actual zoom level.
    @Published var zoomLabel = "Fit"
    /// Pixel loupe beside the pointer (always shown for the crop tool).
    @Published var showLoupe = UserDefaults.standard.bool(forKey: "editor.loupe") {
        didSet { UserDefaults.standard.set(showLoupe, forKey: "editor.loupe") }
    }

    private(set) var lastDrawingTool: Tool = .arrow
    private var undoStack: [EditDocument] = []
    private var redoStack: [EditDocument] = []
    private var syncing = false
    private var commitWork: DispatchWorkItem?
    private var flashWork: DispatchWorkItem?

    init(item: CaptureItem, base: CGImage) {
        itemID = item.id
        self.base = base
        scale = item.scale
        fullRect = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        doc = item.doc
        let d = UserDefaults.standard
        if let data = d.data(forKey: "editor.color"), let c = try? JSONDecoder().decode(RGBA.self, from: data) {
            color = c
        } else {
            color = .red
        }
        if let s = d.object(forKey: "editor.strokeSize") as? Double {
            size = StrokeSize.clamp(CGFloat(s))
        } else if let level = d.object(forKey: "editor.size") as? Int {
            size = StrokeSize.legacy(level: level)   // carried over from the old S/M/L picker
        } else {
            size = StrokeSize.defaultValue
        }
    }

    var selected: Annotation? { doc.annotations.first { $0.id == selectedID } }
    var visibleRect: CGRect { doc.crop ?? fullRect }

    func newAnnotation(kind: AnnotationKind, at p: CGPoint) -> Annotation {
        Annotation(kind: kind, start: p, end: p, color: color, size: size, scale: scale)
    }

    // MARK: Mutations (each one is undoable and triggers save + clipboard)

    func perform(_ change: (inout EditDocument) -> Void) {
        var d = doc
        change(&d)
        guard d != doc else { return }
        undoStack.append(doc)
        redoStack.removeAll()
        doc = d
        refreshUndo()
        scheduleCommit()
    }

    /// Drag-style edits: one undo step for the whole gesture.
    func beginInteractive() {
        undoStack.append(doc)
        redoStack.removeAll()
        refreshUndo()
    }

    func interactive(_ change: (inout EditDocument) -> Void) { change(&doc) }

    func endInteractive() {
        if let last = undoStack.last, last == doc {
            undoStack.removeLast()   // nothing actually moved
            refreshUndo()
        } else {
            scheduleCommit()
        }
    }

    func add(_ a: Annotation) {
        perform { $0.annotations.append(a) }
        selectedID = a.id
    }

    func update(_ id: UUID, _ change: (inout Annotation) -> Void) {
        perform { d in
            if let i = d.annotations.firstIndex(where: { $0.id == id }) { change(&d.annotations[i]) }
        }
    }

    func remove(_ id: UUID) {
        perform { $0.annotations.removeAll { $0.id == id } }
        if selectedID == id { selectedID = nil }
    }

    func deleteSelected() {
        if let id = selectedID { remove(id) }
    }

    func setCrop(_ rect: CGRect?) { perform { $0.crop = rect } }

    func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(doc)
        doc = prev
        afterHistoryChange()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(doc)
        doc = next
        afterHistoryChange()
    }

    private func afterHistoryChange() {
        if let id = selectedID, !doc.annotations.contains(where: { $0.id == id }) { selectedID = nil }
        // Keep the color and size controls showing the selected mark as it is now.
        if let a = selected {
            syncing = true
            color = a.color
            size = a.pointSize
            syncing = false
        }
        refreshUndo()
        scheduleCommit()
    }

    private func refreshUndo() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    private func colorChanged(from old: RGBA) {
        guard !syncing, old != color else { return }
        if let data = try? JSONEncoder().encode(color) { UserDefaults.standard.set(data, forKey: "editor.color") }
        let c = color
        if let id = selectedID { update(id) { $0.color = c } }
    }

    private var draggingSize = false

    /// Dragging the slider resizes the selected mark live as one undo step.
    func sizeSliderEditing(_ editing: Bool) {
        if editing {
            guard selectedID != nil, !draggingSize else { return }
            draggingSize = true
            beginInteractive()
        } else if draggingSize {
            draggingSize = false
            endInteractive()
        }
    }

    private func sizeChanged(from old: CGFloat) {
        guard !syncing, old != size else { return }
        UserDefaults.standard.set(Double(size), forKey: "editor.strokeSize")
        let s = size, sc = scale
        guard let id = selectedID else { return }
        if draggingSize {
            interactive { d in
                if let i = d.annotations.firstIndex(where: { $0.id == id }) { d.annotations[i].apply(size: s, scale: sc) }
            }
        } else {
            update(id) { $0.apply(size: s, scale: sc) }
        }
    }

    /// Selecting a mark makes the color/size controls show (and edit) that mark.
    private func selectionChanged(from old: UUID?) {
        guard selectedID != old, let a = selected else { return }
        syncing = true
        color = a.color
        size = a.pointSize
        syncing = false
    }

    // MARK: Output

    func renderedPNG() -> Data? {
        if doc.isEmpty { return try? Data(contentsOf: LibraryStore.shared.originalURL(forID: itemID)) }
        guard let img = Renderer.flatten(base: base, doc: doc) else { return nil }
        return Renderer.pngData(img, scale: scale)
    }

    /// Edits are saved and copied to the clipboard shortly after they happen.
    private func scheduleCommit() {
        commitWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.commit() }
        }
        commitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// Saves any edit still waiting on the short delay. `copy: false` saves without touching the
    /// clipboard, used when the editor switches to a new capture that is already on the clipboard.
    func flushPendingCommit(copy: Bool = true) {
        guard let work = commitWork else { return }
        work.cancel()
        commit(copy: copy)
    }

    private func commit(copy: Bool = true) {
        commitWork = nil
        guard let png = renderedPNG() else { return }
        LibraryStore.shared.saveEdit(id: itemID, doc: doc, png: png)
        guard copy else { return }
        Clipboard.copyImage(png: png)
        showFlash("Copied to clipboard")
    }

    func copyNow() {
        if commitWork != nil { flushPendingCommit(); return }
        guard let png = renderedPNG() else { return }
        Clipboard.copyImage(png: png)
        showFlash("Copied to clipboard")
    }

    func showFlash(_ message: String) {
        flash = message
        flashWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.flash = nil }
        }
        flashWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    func exportAs(from window: NSWindow?) {
        flushPendingCommit()
        guard let png = renderedPNG() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = LibraryStore.shared.item(itemID)?.fileName ?? "Screenshot.png"
        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do { try png.write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() }
        }
        if let window {
            panel.beginSheetModal(for: window, completionHandler: handler)
        } else {
            handler(panel.runModal())
        }
    }
}
