import AppKit
import Combine

/// The drawing surface of the editor.
@MainActor
final class CanvasView: NSView, NSTextFieldDelegate, NSMenuItemValidation {
    let model: EditorModel
    private var cancellable: AnyCancellable?

    private enum Drag {
        case none
        case drawing
        case cropping(CGPoint)
        case moving(UUID, CGPoint)
        case handle(UUID, movesStart: Bool)
        case panning(CGPoint)
    }

    private struct Handle {
        var viewPoint: CGPoint
        var point: CGPoint      // image coords
        var opposite: CGPoint?  // fixed corner for box-like shapes
        var movesStart: Bool
    }

    private var drag: Drag = .none
    private var draft: Annotation?
    private var cropDraft: CGRect?
    private var textField: NSTextField?
    private var editingTextID: UUID?
    private var textAnchor: CGPoint = .zero
    private var lastTool: Tool

    init(model: EditorModel) {
        self.model = model
        lastTool = model.tool
        super.init(frame: .zero)
        clipsToBounds = true
        cancellable = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.modelDidChange() }
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Geometry

    private let pad: CGFloat = 24

    /// View points per image pixel. `zoom == nil` means "fit to window".
    private var zoom: CGFloat?
    /// Offset of the image from its centered position, in view points (only used when it overflows).
    private var pan: CGPoint = .zero

    private var fitScale: CGFloat {
        let r = model.visibleRect
        let fit = min((bounds.width - pad * 2) / r.width, (bounds.height - pad * 2) / r.height)
        // Fit never enlarges past the screenshot's real on-screen size.
        return max(0.01, min(1 / model.scale, fit))
    }

    private var displayScale: CGFloat { zoom ?? fitScale }

    /// Zoom limits as a fraction of actual size (1 = 100%).
    private let zoomSteps: [CGFloat] = [0.1, 0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 6, 8, 12, 16, 24, 32]

    private func origin(for s: CGFloat, pan p: CGPoint) -> CGPoint {
        let r = model.visibleRect
        func axis(_ size: CGFloat, _ view: CGFloat, _ offset: CGFloat) -> CGFloat {
            let centered = (view - size) / 2
            if size + pad * 2 <= view { return centered.rounded() }
            return min(pad, max(view - size - pad, centered + offset)).rounded()
        }
        return CGPoint(x: axis(r.width * s, bounds.width, p.x), y: axis(r.height * s, bounds.height, p.y))
    }

    private var imageFrame: CGRect {
        let s = displayScale, r = model.visibleRect
        return CGRect(origin: origin(for: s, pan: pan), size: CGSize(width: r.width * s, height: r.height * s))
    }

    /// Keeps `pan` inside the range where the image still covers the view.
    private func normalizePan() {
        let s = displayScale, r = model.visibleRect
        let o = origin(for: s, pan: pan)
        pan = CGPoint(x: o.x - (bounds.width - r.width * s) / 2, y: o.y - (bounds.height - r.height * s) / 2)
    }

    /// Changes zoom while keeping the image point under `anchor` (view coords) fixed.
    private func setZoom(_ newScale: CGFloat?, anchor: CGPoint? = nil) {
        let a = anchor ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let imagePoint = toImage(a)
        if let newScale {
            let minS = min(fitScale, zoomSteps.first! / model.scale)
            let maxS = zoomSteps.last! / model.scale
            zoom = min(max(newScale, minS), maxS)
            let s = displayScale, r = model.visibleRect
            let desired = CGPoint(x: a.x - (imagePoint.x - r.minX) * s, y: a.y - (imagePoint.y - r.minY) * s)
            pan = CGPoint(x: desired.x - (bounds.width - r.width * s) / 2, y: desired.y - (bounds.height - r.height * s) / 2)
            normalizePan()
        } else {
            zoom = nil
            pan = .zero
        }
        zoomDidChange()
    }

    private func zoomDidChange() {
        let percent = Int((displayScale * model.scale * 100).rounded())
        model.zoomLabel = zoom == nil ? "Fit (\(percent)%)" : "\(percent)%"
        if textField != nil { styleTextField() }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    /// Current zoom as a fraction of actual size.
    private var zoomFraction: CGFloat { displayScale * model.scale }

    @objc func zoomIn(_ sender: Any?) {
        let next = zoomSteps.first { $0 > zoomFraction * 1.01 } ?? zoomSteps.last!
        setZoom(next / model.scale)
    }

    @objc func zoomOut(_ sender: Any?) {
        let prev = zoomSteps.last { $0 < zoomFraction * 0.99 } ?? zoomSteps.first!
        setZoom(prev / model.scale)
    }

    @objc func zoomToActualSize(_ sender: Any?) { setZoom(1 / model.scale) }
    @objc func zoomToFit(_ sender: Any?) { setZoom(nil) }
    func setZoomPercent(_ percent: Int) { setZoom(CGFloat(percent) / 100 / model.scale) }

    @objc func toggleLoupe(_ sender: Any?) { model.showLoupe.toggle() }

    private func toImage(_ v: CGPoint) -> CGPoint {
        let s = displayScale, f = imageFrame, r = model.visibleRect
        return CGPoint(x: (v.x - f.minX) / s + r.minX, y: (v.y - f.minY) / s + r.minY)
    }

    private func toView(_ p: CGPoint) -> CGPoint {
        let s = displayScale, f = imageFrame, r = model.visibleRect
        return CGPoint(x: (p.x - r.minX) * s + f.minX, y: (p.y - r.minY) * s + f.minY)
    }

    private func toView(_ rect: CGRect) -> CGRect {
        let o = toView(rect.origin)
        return CGRect(x: o.x, y: o.y, width: rect.width * displayScale, height: rect.height * displayScale)
    }

    private func clampToVisible(_ p: CGPoint) -> CGPoint {
        let r = model.visibleRect
        return CGPoint(x: min(max(p.x, r.minX), r.maxX), y: min(max(p.y, r.minY), r.maxY))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        NSColor.underPageBackgroundColor.setFill()
        bounds.fill()

        let frame = imageFrame
        let s = displayScale, r = model.visibleRect

        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 14, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(frame)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.clip(to: frame)
        ctx.translateBy(x: frame.minX, y: frame.minY)
        ctx.scaleBy(x: s, y: s)
        ctx.translateBy(x: -r.minX, y: -r.minY)
        // Once one image pixel covers 2+ screen pixels, show hard-edged pixels instead of blurring them.
        let devicePixelsPerPixel = s * (window?.backingScaleFactor ?? 2)
        ctx.interpolationQuality = devicePixelsPerPixel >= 2 ? .none : .high
        Renderer.drawImage(model.base, in: model.fullRect, ctx: ctx)
        for a in model.doc.annotations where a.id != editingTextID {
            Renderer.draw(a, base: model.base, ctx: ctx, deviceScale: s)
        }
        if let d = draft { Renderer.draw(d, base: model.base, ctx: ctx, deviceScale: s) }
        ctx.restoreGState()

        if devicePixelsPerPixel >= 14 { drawPixelGrid(ctx, dirtyRect: dirtyRect) }
        drawSelection(ctx)
        drawCropDraft(ctx)
        drawLoupe(ctx)
    }

    /// Faint lines between image pixels at high zoom, for pixel-exact placement.
    private func drawPixelGrid(_ ctx: CGContext, dirtyRect: NSRect) {
        let frame = imageFrame.intersection(dirtyRect).intersection(bounds)
        guard !frame.isNull, frame.width > 0 else { return }
        let s = displayScale, r = model.visibleRect
        let tl = toImage(frame.origin), br = toImage(CGPoint(x: frame.maxX, y: frame.maxY))
        ctx.saveGState()
        ctx.setStrokeColor(NSColor(white: 0.5, alpha: 0.35).cgColor)
        ctx.setLineWidth(1 / (window?.backingScaleFactor ?? 2))
        var x = floor(tl.x)
        while x <= ceil(br.x) {
            let vx = (x - r.minX) * s + imageFrame.minX
            ctx.move(to: CGPoint(x: vx, y: frame.minY)); ctx.addLine(to: CGPoint(x: vx, y: frame.maxY))
            x += 1
        }
        var y = floor(tl.y)
        while y <= ceil(br.y) {
            let vy = (y - r.minY) * s + imageFrame.minY
            ctx.move(to: CGPoint(x: frame.minX, y: vy)); ctx.addLine(to: CGPoint(x: frame.maxX, y: vy))
            y += 1
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private var loupeVisible: Bool {
        (model.tool == .crop || model.showLoupe) && textField == nil && !spaceHeld
    }

    private func drawLoupe(_ ctx: CGContext) {
        guard loupeVisible, let v = hoverPoint, imageFrame.contains(v) else { return }
        let p = toImage(v)
        let px = Int(floor(p.x)), py = Int(floor(p.y))
        var lines = ["x \(px)  y \(py) px"]
        if let c = cropDraft {
            lines.append("\(Int(c.width)) × \(Int(c.height)) px")
        } else if let hex = Loupe.hexColor(of: model.base, x: px, y: py) {
            lines.append(hex)
        }
        Loupe.draw(in: ctx, image: model.base, pixelX: px, pixelY: py, cursor: v, bounds: bounds, lines: lines)
    }

    // MARK: Hover, pinch and scroll

    private var hoverPoint: CGPoint?
    private var spaceHeld = false
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseMoved(with event: NSEvent) {
        hoverPoint = convert(event.locationInWindow, from: nil)
        if loupeVisible { needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        hoverPoint = nil
        needsDisplay = true
    }

    override func magnify(with event: NSEvent) {
        setZoom(displayScale * (1 + event.magnification), anchor: convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        let anchor = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.command) {
            // ⌘-scroll zooms around the pointer.
            let step = event.hasPreciseScrollingDeltas ? 0.01 : 0.1
            setZoom(displayScale * exp(event.scrollingDeltaY * step), anchor: anchor)
            return
        }
        guard zoom != nil else { return }
        let mult: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
        pan.x += event.scrollingDeltaX * mult
        pan.y += event.scrollingDeltaY * mult
        normalizePan()
        if textField != nil { styleTextField() }
        needsDisplay = true
    }

    private func drawSelection(_ ctx: CGContext) {
        guard let a = model.selected, a.id != editingTextID, draft == nil else { return }
        let accent = NSColor.controlAccentColor.cgColor
        let box = toView(Renderer.bounds(of: a)).insetBy(dx: -4, dy: -4)
        ctx.saveGState()
        ctx.setStrokeColor(accent)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.stroke(box)
        ctx.restoreGState()
        for h in handles(for: a) {
            let dot = CGRect(x: h.viewPoint.x - 5, y: h.viewPoint.y - 5, width: 10, height: 10)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: dot)
            ctx.setStrokeColor(accent)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: dot)
        }
    }

    private func drawCropDraft(_ ctx: CGContext) {
        guard let c = cropDraft else { return }
        let frame = imageFrame, cr = toView(c)
        ctx.saveGState()
        ctx.addRect(frame)
        ctx.addRect(cr)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [6, 4])
        ctx.stroke(cr)
        ctx.restoreGState()

        let label = "\(Int(c.width)) × \(Int(c.height))" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = label.size(withAttributes: attrs)
        var origin = CGPoint(x: cr.minX, y: cr.maxY + 6)
        if origin.y + size.height + 6 > bounds.maxY { origin.y = cr.maxY - size.height - 10 }
        let pill = CGRect(x: origin.x, y: origin.y, width: size.width + 12, height: size.height + 4)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
        label.draw(at: CGPoint(x: pill.minX + 6, y: pill.minY + 2), withAttributes: attrs)
    }

    // MARK: Hit testing

    private func handles(for a: Annotation) -> [Handle] {
        switch a.kind {
        case .text:
            return []
        case .arrow:
            return [Handle(viewPoint: toView(a.start), point: a.start, opposite: nil, movesStart: true),
                    Handle(viewPoint: toView(a.end), point: a.end, opposite: nil, movesStart: false)]
        default:
            let r = a.rect
            let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                           CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
            return corners.indices.map {
                Handle(viewPoint: toView(corners[$0]), point: corners[$0], opposite: corners[($0 + 2) % 4], movesStart: false)
            }
        }
    }

    private func handleHit(_ v: CGPoint) -> (Annotation, Handle)? {
        guard let a = model.selected else { return nil }
        guard let h = handles(for: a).first(where: { hypot($0.viewPoint.x - v.x, $0.viewPoint.y - v.y) <= 8 }) else { return nil }
        return (a, h)
    }

    private func annotation(at p: CGPoint) -> Annotation? {
        let tolerance = 6 / displayScale
        return model.doc.annotations.reversed().first { Renderer.hitTest($0, point: p, tolerance: tolerance) }
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        if textField != nil {
            endTextEditing(commit: true)
            return
        }
        window?.makeFirstResponder(self)
        let v = convert(event.locationInWindow, from: nil)
        let p = toImage(v)

        // Hold Space and drag to pan a zoomed-in image.
        if spaceHeld {
            drag = .panning(v)
            NSCursor.closedHand.set()
            return
        }

        if model.tool != .crop, let (a, h) = handleHit(v) {
            model.beginInteractive()
            if let opposite = h.opposite {
                let corner = h.point
                model.interactive { d in
                    if let i = d.annotations.firstIndex(where: { $0.id == a.id }) {
                        d.annotations[i].start = opposite
                        d.annotations[i].end = corner
                    }
                }
            }
            drag = .handle(a.id, movesStart: h.movesStart)
            return
        }

        switch model.tool {
        case .select:
            if let hit = annotation(at: p) {
                model.selectedID = hit.id
                if event.clickCount == 2, hit.kind == .text {
                    beginTextEditing(existing: hit, at: hit.start)
                    return
                }
                model.beginInteractive()
                drag = .moving(hit.id, p)
            } else {
                model.selectedID = nil
            }
        case .text:
            if let hit = annotation(at: p), hit.kind == .text {
                beginTextEditing(existing: hit, at: hit.start)
            } else {
                model.selectedID = nil
                beginTextEditing(existing: nil, at: p)
            }
        case .crop:
            let c = cropPixel(p)
            drag = .cropping(c)
            cropDraft = CGRect(origin: c, size: CGSize(width: 1, height: 1))
        default:
            guard let kind = model.tool.kind else { return }
            model.selectedID = nil
            draft = model.newAnnotation(kind: kind, at: p)
            drag = .drawing
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let v = convert(event.locationInWindow, from: nil)
        let p = toImage(v)
        hoverPoint = v
        let shift = event.modifierFlags.contains(.shift)
        switch drag {
        case .none:
            return
        case .panning(let last):
            pan.x += v.x - last.x
            pan.y += v.y - last.y
            normalizePan()
            drag = .panning(v)
        case .drawing:
            guard var d = draft else { return }
            d.end = constrain(from: d.start, to: p, kind: d.kind, shift: shift)
            draft = d
        case .cropping(let start):
            // Pixel-exact: both the start pixel and the pixel under the pointer are included.
            var c = cropPixel(p)
            if shift {
                let side = max(abs(c.x - start.x), abs(c.y - start.y))
                c = cropPixel(CGPoint(x: start.x + (c.x < start.x ? -side : side), y: start.y + (c.y < start.y ? -side : side)))
            }
            cropDraft = CGRect(x: min(start.x, c.x), y: min(start.y, c.y),
                               width: abs(c.x - start.x) + 1, height: abs(c.y - start.y) + 1)
        case .moving(let id, let last):
            let dx = p.x - last.x, dy = p.y - last.y
            model.interactive { d in
                if let i = d.annotations.firstIndex(where: { $0.id == id }) { d.annotations[i].translate(dx: dx, dy: dy) }
            }
            drag = .moving(id, p)
        case .handle(let id, let movesStart):
            model.interactive { d in
                guard let i = d.annotations.firstIndex(where: { $0.id == id }) else { return }
                let a = d.annotations[i]
                if movesStart {
                    d.annotations[i].start = self.constrain(from: a.end, to: p, kind: a.kind, shift: shift)
                } else {
                    d.annotations[i].end = self.constrain(from: a.start, to: p, kind: a.kind, shift: shift)
                }
            }
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            drag = .none
            needsDisplay = true
        }
        switch drag {
        case .drawing:
            guard let d = draft else { return }
            draft = nil
            let length = hypot(d.end.x - d.start.x, d.end.y - d.start.y) * displayScale
            if length >= 4 { model.add(d) }
        case .cropping:
            if let c = cropDraft?.integral.intersection(model.visibleRect),
               c.width >= 2, c.height >= 2, (c.width * displayScale >= 8 || c.height * displayScale >= 8) {
                model.setCrop(c)
                model.tool = model.lastDrawingTool
            }
            cropDraft = nil
        case .moving, .handle:
            model.endInteractive()
        case .panning:
            window?.invalidateCursorRects(for: self)
        case .none:
            break
        }
    }

    /// The whole pixel containing `p`, kept inside the visible image.
    private func cropPixel(_ p: CGPoint) -> CGPoint {
        let r = model.visibleRect
        return CGPoint(x: min(max(floor(p.x), r.minX), r.maxX - 1), y: min(max(floor(p.y), r.minY), r.maxY - 1))
    }

    /// Shift: arrows snap to 45°, boxes/circles become squares/circles.
    private func constrain(from s: CGPoint, to p: CGPoint, kind: AnnotationKind, shift: Bool) -> CGPoint {
        guard shift else { return p }
        let dx = p.x - s.x, dy = p.y - s.y
        if kind == .arrow {
            let step = CGFloat.pi / 4
            let angle = (atan2(dy, dx) / step).rounded() * step
            let len = hypot(dx, dy)
            return CGPoint(x: s.x + cos(angle) * len, y: s.y + sin(angle) * len)
        }
        let m = max(abs(dx), abs(dy))
        return CGPoint(x: s.x + (dx < 0 ? -m : m), y: s.y + (dy < 0 ? -m : m))
    }

    private func cancelGesture() {
        switch drag {
        case .moving, .handle:
            model.endInteractive()
            model.undo()
        default:
            break
        }
        draft = nil
        cropDraft = nil
        drag = .none
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        switch event.keyCode {
        case 49 where mods.isEmpty: // space: hold to pan
            if !spaceHeld {
                spaceHeld = true
                window?.invalidateCursorRects(for: self)
                needsDisplay = true
            }
            return
        case 51, 117: // delete / forward delete
            if model.selectedID != nil { model.deleteSelected(); return }
        case 53: // escape
            if case .none = drag { model.selectedID = nil } else { cancelGesture() }
            needsDisplay = true
            return
        case 123...126 where mods.isEmpty:
            if let id = model.selectedID {
                let step = (event.modifierFlags.contains(.shift) ? 10 : 1) * model.scale
                let delta: (CGFloat, CGFloat) = [123: (-step, 0), 124: (step, 0), 125: (0, step), 126: (0, -step)][event.keyCode]!
                model.update(id) { $0.translate(dx: delta.0, dy: delta.1) }
                return
            }
        default:
            break
        }
        if mods.isEmpty, let ch = event.charactersIgnoringModifiers?.lowercased() {
            if ch == "l" { model.showLoupe.toggle(); return }
            if let tool = Tool.allCases.first(where: { $0.key == ch }) {
                model.tool = tool
                return
            }
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49, spaceHeld {
            spaceHeld = false
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
            return
        }
        super.keyUp(with: event)
    }

    @objc func copy(_ sender: Any?) { model.copyNow() }
    @objc func undo(_ sender: Any?) { model.undo() }
    @objc func redo(_ sender: Any?) { model.redo() }
    @objc func delete(_ sender: Any?) { model.deleteSelected() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): return model.canUndo
        case #selector(redo(_:)): return model.canRedo
        case #selector(delete(_:)): return model.selectedID != nil
        case #selector(toggleLoupe(_:)):
            item.state = model.showLoupe ? .on : .off
            return true
        default: return true
        }
    }

    override func resetCursorRects() {
        let cursor: NSCursor
        if spaceHeld {
            addCursorRect(bounds, cursor: .openHand)
            return
        }
        switch model.tool {
        case .select: cursor = .arrow
        case .text: cursor = .iBeam
        default: cursor = .crosshair
        }
        addCursorRect(bounds, cursor: cursor)
    }

    // MARK: Model updates

    private var lastVisibleRect: CGRect?

    private func modelDidChange() {
        if lastVisibleRect != model.visibleRect {
            // Crop changed: start again from fit-to-window.
            if lastVisibleRect != nil { zoom = nil; pan = .zero }
            lastVisibleRect = model.visibleRect
            zoomDidChange()
        }
        if model.tool != lastTool {
            lastTool = model.tool
            if textField != nil { endTextEditing(commit: true) }
            window?.invalidateCursorRects(for: self)
        }
        if textField != nil { styleTextField() }
        needsDisplay = true
        // Keep keyboard shortcuts working after toolbar clicks.
        if let w = window, w.isKeyWindow, !(w.firstResponder is NSText), w.firstResponder !== self {
            w.makeFirstResponder(self)
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        normalizePan()
        zoomDidChange()
    }

    // MARK: Text editing

    private func beginTextEditing(existing: Annotation?, at p: CGPoint) {
        endTextEditing(commit: true)
        editingTextID = existing?.id
        textAnchor = existing?.start ?? p
        if let e = existing { model.selectedID = e.id }

        let tf = NSTextField(string: existing?.text ?? "")
        tf.isBordered = false
        tf.isBezeled = false
        tf.drawsBackground = false
        tf.focusRingType = .none
        tf.usesSingleLineMode = false
        tf.lineBreakMode = .byClipping
        tf.cell?.wraps = false
        tf.delegate = self
        tf.wantsLayer = true
        tf.layer?.borderColor = NSColor.controlAccentColor.cgColor
        tf.layer?.borderWidth = 1
        tf.layer?.cornerRadius = 2
        tf.placeholderString = "Type text"
        textField = tf
        styleTextField()
        addSubview(tf)
        window?.makeFirstResponder(tf)
        needsDisplay = true
    }

    private func styleTextField() {
        guard let tf = textField else { return }
        let fontSize: CGFloat
        if let id = editingTextID, let a = model.doc.annotations.first(where: { $0.id == id }) {
            fontSize = a.fontSize
        } else {
            fontSize = StrokeSize.fontSize(model.size) * model.scale
        }
        tf.font = NSFont.systemFont(ofSize: max(6, fontSize * displayScale), weight: .bold)
        tf.textColor = model.color.nsColor
        let fit = tf.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 10_000, height: 10_000)) ?? .zero
        let o = toView(textAnchor)
        tf.frame = NSRect(x: o.x - 2, y: o.y, width: max(fit.width + 10, 60), height: max(fit.height, 16))
    }

    func controlTextDidChange(_ obj: Notification) { styleTextField() }

    func controlTextDidEndEditing(_ obj: Notification) { endTextEditing(commit: true) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            endTextEditing(commit: false)
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            endTextEditing(commit: true)
            return true
        }
        if selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
            textView.insertText("\n", replacementRange: textView.selectedRange())
            return true
        }
        return false
    }

    /// Commits any text still being typed (before copy, save or close).
    func commitTextEditing() { endTextEditing(commit: true) }

    private func endTextEditing(commit: Bool) {
        guard let tf = textField else { return }
        textField = nil
        let text = tf.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = editingTextID
        editingTextID = nil
        tf.delegate = nil
        tf.removeFromSuperview()
        if commit {
            if let id {
                if text.isEmpty { model.remove(id) } else { model.update(id) { $0.text = text } }
            } else if !text.isEmpty {
                var a = model.newAnnotation(kind: .text, at: textAnchor)
                a.text = text
                model.add(a)
            }
        }
        window?.makeFirstResponder(self)
        needsDisplay = true
    }
}
