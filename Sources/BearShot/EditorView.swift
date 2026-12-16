import AppKit
import SwiftUI

struct EditorView: View {
    @ObservedObject var model: EditorModel
    let canvas: CanvasView
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            toolbar
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            Divider()
            CanvasHost(canvas: canvas)
                .overlay(alignment: .bottom) {
                    if let flash = model.flash {
                        Label(flash, systemImage: "checkmark.circle.fill")
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.bottom, 14)
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: model.flash)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            // Everything but Copy and Done scrolls when the window is too narrow.
            OverflowScroller {
                HStack(spacing: 10) {
                    HStack(spacing: 2) {
                        ForEach(Tool.allCases) { toolButton($0) }
                    }
                    .padding(3)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))

                    Divider().frame(height: 22)

                    HStack(spacing: 5) {
                        ForEach(RGBA.presets, id: \.self) { swatch($0) }
                        ColorPicker("Custom color", selection: colorBinding, supportsOpacity: false)
                            .labelsHidden()
                            .help("Custom color")
                    }

                    Divider().frame(height: 22)

                    sizeControl

                    Spacer(minLength: 8)

                    zoomControls

                    Divider().frame(height: 22)

                    HStack(spacing: 2) {
                        iconButton("arrow.uturn.backward", "Undo (⌘Z)", enabled: model.canUndo) { model.undo() }
                        iconButton("arrow.uturn.forward", "Redo (⇧⌘Z)", enabled: model.canRedo) { model.redo() }
                        if model.doc.crop != nil {
                            iconButton("arrow.up.left.and.arrow.down.right", "Undo crop (show the full image)") { model.setCrop(nil) }
                        }
                        iconButton("trash", "Delete selected mark (⌫)", enabled: model.selectedID != nil) { model.deleteSelected() }
                        iconButton("square.and.arrow.down", "Save a copy as… (⇧⌘S)") {
                            canvas.commitTextEditing()
                            model.exportAs(from: canvas.window)
                        }
                    }
                }
                .padding(.vertical, 1)
            }

            Button {
                canvas.commitTextEditing()
                model.copyNow()
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .fixedSize()
            .help("Copy to clipboard (⌘C). Edits are copied automatically.")

            Button("Done") {
                canvas.commitTextEditing()
                onDone()
            }
            .buttonStyle(.borderedProminent)
            .fixedSize()
            .keyboardShortcut(.return, modifiers: .command)
            .help("Close the editor (⌘↩)")
        }
        .controlSize(.regular)
    }

    private var sizeControl: some View {
        HStack(spacing: 6) {
            // Preview of the current line thickness.
            Capsule()
                .fill(Color(nsColor: model.color.nsColor))
                .overlay(Capsule().stroke(Color.primary.opacity(0.25), lineWidth: 0.5))
                .frame(width: 18, height: max(1.5, min(model.size, 16)))
                .frame(width: 18, height: 18)
            Slider(value: sizeBinding, in: StrokeSize.range, onEditingChanged: { model.sizeSliderEditing($0) })
                .frame(width: 110)
            Text("\(Int(model.size)) pt")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .leading)
        }
        .help("Line, text and pixelate size (selected mark, or the next one you draw)")
    }

    private var sizeBinding: Binding<CGFloat> {
        Binding(get: { model.size }, set: { model.size = StrokeSize.clamp($0) })
    }

    private var zoomControls: some View {
        HStack(spacing: 0) {
            iconButton("minus.magnifyingglass", "Zoom out (⌘−)") { canvas.zoomOut(nil) }
            Menu {
                Button("Zoom to Fit (⌘9)") { canvas.zoomToFit(nil) }
                Button("Actual Size (⌘0)") { canvas.zoomToActualSize(nil) }
                Divider()
                ForEach([50, 100, 200, 400, 800, 1600, 3200], id: \.self) { p in
                    Button("\(p)%") { canvas.setZoomPercent(p) }
                }
            } label: {
                Text(model.zoomLabel).monospacedDigit()
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Zoom: pinch, ⌘-scroll, or ⌘+ / ⌘−. Hold Space and drag to move around.")
            iconButton("plus.magnifyingglass", "Zoom in (⌘+)") { canvas.zoomIn(nil) }
            Button { model.showLoupe.toggle() } label: {
                Image(systemName: "scope")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 26, height: 24)
                    .foregroundStyle(model.showLoupe ? Color.accentColor : Color.primary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Pixel loupe beside the pointer (L). Always on for Crop.")
        }
    }

    private func toolButton(_ tool: Tool) -> some View {
        Button { model.tool = tool } label: {
            Image(systemName: tool.symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 26)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(model.tool == tool ? Color.accentColor.opacity(0.22) : Color.clear))
                .foregroundStyle(model.tool == tool ? Color.accentColor : Color.primary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(tool.title) (\(tool.key.uppercased()))")
    }

    private func swatch(_ c: RGBA) -> some View {
        let selected = model.color == c
        return Button { model.color = c } label: {
            Circle()
                .fill(Color(nsColor: c.nsColor))
                .frame(width: 18, height: 18)
                .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1))
                .padding(2)
                .overlay(Circle().stroke(selected ? Color.accentColor : Color.clear, lineWidth: 2))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private func iconButton(_ symbol: String, _ help: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .help(help)
    }

    private var colorBinding: Binding<Color> {
        Binding(get: { Color(nsColor: model.color.nsColor) },
                set: { model.color = RGBA(NSColor($0)) })
    }
}

/// Lays its content out in one row. When the row is wider than the space available, it scrolls
/// sideways and shows arrow buttons at the edges that slide the hidden part into view.
struct OverflowScroller<Content: View>: View {
    @ViewBuilder var content: Content
    @ViewState private var viewport: CGFloat = 0
    @ViewState private var contentFrame: CGRect = .zero

    private var hiddenBefore: Bool { contentFrame.minX < -1 }
    private var hiddenAfter: Bool { contentFrame.maxX > viewport + 1 }

    var body: some View {
        // Fits: a plain row, so spacers inside still push things apart.
        // Doesn't fit: the same row at its natural width inside a sideways scroller.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) { content }
            scroller
        }
    }

    private var scroller: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    Color.clear.frame(width: 1, height: 1).id(Edge.leading)
                    content.fixedSize(horizontal: true, vertical: false)
                    Color.clear.frame(width: 1, height: 1).id(Edge.trailing)
                }
                .background(GeometryReader { g in
                    let frame = g.frame(in: .named("overflow"))
                    Color.clear
                        .onAppear { contentFrame = frame }
                        .onChange(of: frame) { _, f in contentFrame = f }
                })
            }
            .coordinateSpace(name: "overflow")
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { viewport = g.size.width }
                    .onChange(of: g.size.width) { _, w in viewport = w }
            })
            .overlay(alignment: .leading) {
                if hiddenBefore { edgeButton("chevron.left", to: .leading, proxy) }
            }
            .overlay(alignment: .trailing) {
                if hiddenAfter { edgeButton("chevron.right", to: .trailing, proxy) }
            }
        }
    }

    private func edgeButton(_ symbol: String, to edge: Edge, _ proxy: ScrollViewProxy) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.25)) {
                proxy.scrollTo(edge, anchor: edge == .leading ? .leading : .trailing)
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 22, height: 30)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(edge == .leading ? "Show the tools hidden on the left" : "Show the tools hidden on the right")
    }
}

struct CanvasHost: NSViewRepresentable {
    let canvas: CanvasView
    func makeNSView(context: Context) -> CanvasView { canvas }
    func updateNSView(_ nsView: CanvasView, context: Context) { nsView.needsDisplay = true }
}

@MainActor
final class EditorWindowController: NSWindowController, NSWindowDelegate {
    /// Bear Shot keeps a single editor window: new captures and screenshots opened from
    /// History load into it instead of opening another window.
    private static var shared: EditorWindowController?

    private(set) var model: EditorModel
    private(set) var canvas: CanvasView

    static func show(_ item: CaptureItem) {
        if let editor = shared, editor.model.itemID == item.id {
            editor.present()
            return
        }
        guard let base = Renderer.loadImage(LibraryStore.shared.originalURL(for: item)) else {
            NSSound.beep()
            return
        }
        if let editor = shared {
            editor.load(item: item, base: base)
            editor.present()
            return
        }
        let editor = EditorWindowController(item: item, base: base)
        shared = editor
        editor.present()
    }

    /// Closes the editor if it is showing this screenshot (for example, when it is deleted).
    static func closeEditor(for id: UUID) {
        if shared?.model.itemID == id { shared?.close() }
    }

    static func flushAll() { shared?.model.flushPendingCommit() }

    init(item: CaptureItem, base: CGImage) {
        model = EditorModel(item: item, base: base)
        canvas = CanvasView(model: model)

        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let imagePoints = CGSize(width: model.visibleRect.width / model.scale,
                                 height: model.visibleRect.height / model.scale)
        let width = min(max(imagePoints.width + 64, 1240), visible.width * 0.95)
        let height = min(max(imagePoints.height + 64 + 50, 540), visible.height * 0.92)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.minSize = NSSize(width: 720, height: 420)
        window.isReleasedWhenClosed = false
        super.init(window: window)

        window.delegate = self
        installContent(for: item)
        window.center()
    }

    /// Replaces what the editor shows with another screenshot, keeping the window where it is.
    private func load(item: CaptureItem, base: CGImage) {
        // Save the current screenshot's edits first. The new image is already on the clipboard,
        // so don't copy the old one over it.
        canvas.commitTextEditing()
        model.flushPendingCommit(copy: false)
        model = EditorModel(item: item, base: base)
        canvas = CanvasView(model: model)
        installContent(for: item)
    }

    private func installContent(for item: CaptureItem) {
        guard let window else { return }
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        window.title = "Bear Shot Editor — \(f.string(from: item.date))"
        window.contentView = NSHostingView(rootView: EditorView(model: model, canvas: canvas,
                                                                onDone: { [weak self] in self?.close() }))
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    func present() {
        guard let window else { return }
        Windows.bringToFront(window)
        window.makeFirstResponder(canvas)
    }

    func windowWillClose(_ notification: Notification) {
        canvas.commitTextEditing()
        model.flushPendingCommit()
        if EditorWindowController.shared === self { EditorWindowController.shared = nil }
    }

    // Responder-chain fallbacks when the canvas isn't first responder.
    @objc func copy(_ sender: Any?) { canvas.commitTextEditing(); model.copyNow() }
    @objc func undo(_ sender: Any?) { model.undo() }
    @objc func redo(_ sender: Any?) { model.redo() }
    @objc func saveDocumentAs(_ sender: Any?) { canvas.commitTextEditing(); model.exportAs(from: window) }
}
