import AppKit
import ScreenCaptureKit

/// One display, frozen at native resolution.
struct FrozenScreen {
    let screen: NSScreen
    /// The display's frame in points (global AppKit coordinates).
    let frame: CGRect
    let image: CGImage
    /// Pixels per point for this display.
    var scale: CGFloat { CGFloat(image.width) / frame.width }
}

/// Captures displays losslessly at their full native pixel resolution and color space.
@MainActor
enum ScreenGrabber {
    static func captureAll() async throws -> [FrozenScreen] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var result: [FrozenScreen] = []
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  let display = content.displays.first(where: { $0.displayID == number.uint32Value }) else { continue }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let config = SCStreamConfiguration()
            // Every physical pixel the display renders, not a scaled-down copy.
            let pixelScale = CGFloat(filter.pointPixelScale)
            config.width = Int((filter.contentRect.width * pixelScale).rounded())
            config.height = Int((filter.contentRect.height * pixelScale).rounded())
            config.captureResolution = .best
            config.showsCursor = false
            config.scalesToFit = false
            // Keep the display's own color gamut (Display P3 on MacBooks) instead of clipping to sRGB.
            config.colorSpaceName = screen.canRepresent(.p3) ? CGColorSpace.displayP3 : CGColorSpace.sRGB
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            result.append(FrozenScreen(screen: screen, frame: screen.frame, image: image))
        }
        return result
    }

    static func screenUnderMouse(_ screens: [FrozenScreen]) -> FrozenScreen? {
        let mouse = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(mouse, $0.screen.frame, false) } ?? screens.first
    }
}

/// Full-screen overlay for choosing an area on a frozen copy of the screen, with a pixel loupe.
@MainActor
final class AreaSelector {
    static let shared = AreaSelector()

    enum Outcome {
        case captured(CGImage, scale: CGFloat)
        case windowMode
        case cancelled
    }

    private var windows: [OverlayWindow] = []
    private var completion: ((Outcome) -> Void)?
    private var previousApp: NSRunningApplication?
    private var cursorHidden = false
    private var activationObserver: NSObjectProtocol?
    var isActive: Bool { !windows.isEmpty }

    /// Only the guide lines and loupe mark the pointer while choosing. macOS honours a hide
    /// request only from the active app, so wait for Bear Shot to become active if it isn't yet.
    private func hidePointer() {
        guard isActive else { return }
        if NSApp.isActive {
            if !cursorHidden {
                NSCursor.hide()
                cursorHidden = true
            }
        } else if activationObserver == nil {
            activationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { AreaSelector.shared.hidePointer() }
            }
        }
    }

    private func restorePointer() {
        if let o = activationObserver {
            NotificationCenter.default.removeObserver(o)
            activationObserver = nil
        }
        if cursorHidden {
            NSCursor.unhide()
            cursorHidden = false
        }
    }

    func begin(_ screens: [FrozenScreen], completion: @escaping (Outcome) -> Void) {
        guard !isActive, !screens.isEmpty else { return }
        self.completion = completion
        previousApp = NSWorkspace.shared.frontmostApplication
        let mouseScreen = ScreenGrabber.screenUnderMouse(screens)?.screen

        for frozen in screens {
            let window = OverlayWindow(contentRect: frozen.screen.frame, styleMask: .borderless,
                                       backing: .buffered, defer: false)
            window.setFrame(frozen.screen.frame, display: false)
            window.level = .screenSaver
            window.isOpaque = true
            window.hasShadow = false
            window.backgroundColor = .black
            window.acceptsMouseMovedEvents = true
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

            let container = NSView(frame: NSRect(origin: .zero, size: frozen.screen.frame.size))
            container.wantsLayer = true
            container.layer?.contents = frozen.image
            container.layer?.contentsGravity = .resize
            container.layer?.contentsScale = frozen.scale
            let selection = SelectionView(frozen: frozen, selector: self)
            selection.frame = container.bounds
            selection.autoresizingMask = [.width, .height]
            container.addSubview(selection)
            window.contentView = container
            windows.append(window)

            if frozen.screen == mouseScreen { selection.syncToMouse() }
        }

        NSApp.activate(ignoringOtherApps: true)
        for window in windows { window.orderFrontRegardless() }
        let keyWindow = windows.first { $0.screen == mouseScreen } ?? windows.first
        keyWindow?.makeKeyAndOrderFront(nil)
        if let view = (keyWindow?.contentView?.subviews.first as? SelectionView) {
            keyWindow?.makeFirstResponder(view)
        }
        hidePointer()
    }

    func finish(_ outcome: Outcome) {
        guard isActive else { return }
        restorePointer()
        for window in windows { window.orderOut(nil) }
        windows.removeAll()
        let done = completion
        completion = nil
        if case .captured = outcome {} else {
            // Hand focus back to whatever you were using.
            previousApp?.activate()
        }
        done?(outcome)
    }

    fileprivate func focus(_ view: SelectionView) {
        guard let window = view.window, !window.isKeyWindow else { return }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
    }
}

final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Draws the crosshair, selection and loupe over one frozen display.
@MainActor
final class SelectionView: NSView {
    private let frozen: FrozenScreen
    private unowned let selector: AreaSelector
    /// Pixel under the pointer (nil when the pointer is on another display).
    private var cursorPixel: CGPoint?
    private var anchorPixel: CGPoint?
    private var trackingArea: NSTrackingArea?

    init(frozen: FrozenScreen, selector: AreaSelector) {
        self.frozen = frozen
        self.selector = selector
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var scale: CGFloat { frozen.scale }

    private func pixel(at viewPoint: CGPoint) -> CGPoint {
        CGPoint(x: min(max(floor(viewPoint.x * scale), 0), CGFloat(frozen.image.width - 1)),
                y: min(max(floor(viewPoint.y * scale), 0), CGFloat(frozen.image.height - 1)))
    }

    private func viewPoint(ofPixel p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x + 0.5) / scale, y: (p.y + 0.5) / scale)
    }

    /// Selected pixels; both corner pixels are included.
    private var selectionPixels: CGRect? {
        guard let a = anchorPixel, let c = cursorPixel else { return nil }
        return CGRect(x: min(a.x, c.x), y: min(a.y, c.y), width: abs(c.x - a.x) + 1, height: abs(c.y - a.y) + 1)
    }

    /// For the offscreen overlay test.
    func setTestState(anchor: CGPoint?, cursor: CGPoint) {
        anchorPixel = anchor
        cursorPixel = cursor
    }

    func syncToMouse() {
        guard let window else {
            // Not in a window yet: work it out from screen coordinates.
            let m = NSEvent.mouseLocation, f = frozen.frame
            cursorPixel = pixel(at: CGPoint(x: m.x - f.minX, y: f.maxY - m.y))
            return
        }
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        cursorPixel = pixel(at: p)
        needsDisplay = true
    }

    // MARK: Events

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect, .cursorUpdate],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func mouseEntered(with event: NSEvent) {
        selector.focus(self)
        NSCursor.crosshair.set()
    }

    override func mouseExited(with event: NSEvent) {
        if anchorPixel == nil {
            cursorPixel = nil
            needsDisplay = true
        }
    }

    override func mouseMoved(with event: NSEvent) {
        cursorPixel = pixel(at: convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        selector.focus(self)
        let p = pixel(at: convert(event.locationInWindow, from: nil))
        cursorPixel = p
        anchorPixel = p
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        cursorPixel = pixel(at: convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        cursorPixel = pixel(at: convert(event.locationInWindow, from: nil))
        guard let rect = selectionPixels, rect.width >= 2, rect.height >= 2,
              let cropped = frozen.image.cropping(to: rect) else {
            // A click without a drag: keep choosing.
            anchorPixel = nil
            needsDisplay = true
            return
        }
        selector.finish(.captured(cropped, scale: scale))
    }

    override func rightMouseDown(with event: NSEvent) { selector.finish(.cancelled) }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: // Esc
            if anchorPixel != nil {
                anchorPixel = nil
                needsDisplay = true
            } else {
                selector.finish(.cancelled)
            }
        case 49: // Space: hand over to window capture
            selector.finish(.windowMode)
        case 123...126:
            nudge(event)
        default:
            super.keyDown(with: event)
        }
    }

    /// Arrow keys move the pointer by exactly one pixel (⇧ = 10).
    private func nudge(_ event: NSEvent) {
        guard let current = cursorPixel ?? Optional(pixel(at: CGPoint(x: bounds.midX, y: bounds.midY))) else { return }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        var p = current
        switch event.keyCode {
        case 123: p.x -= step
        case 124: p.x += step
        case 125: p.y += step
        default: p.y -= step
        }
        p.x = min(max(p.x, 0), CGFloat(frozen.image.width - 1))
        p.y = min(max(p.y, 0), CGFloat(frozen.image.height - 1))
        cursorPixel = p
        // Move the real pointer too (Quartz global coordinates: origin at the top-left of the main display).
        let v = viewPoint(ofPixel: p)
        let f = frozen.frame
        let mainHeight = NSScreen.screens.first?.frame.maxY ?? f.maxY
        CGWarpMouseCursorPosition(CGPoint(x: f.minX + v.x, y: mainHeight - (f.maxY - v.y)))
        needsDisplay = true
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        if let sel = selectionPixels {
            let r = CGRect(x: sel.minX / scale, y: sel.minY / scale, width: sel.width / scale, height: sel.height / scale)
            ctx.saveGState()
            ctx.addRect(bounds)
            ctx.addRect(r)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.35).cgColor)
            ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1 / scale)
            ctx.stroke(r.insetBy(dx: -0.5 / scale, dy: -0.5 / scale))
            ctx.restoreGState()
            drawSizeLabel("\(Int(sel.width)) × \(Int(sel.height))", near: r)
        } else if let c = cursorPixel {
            // Thin full-screen guides that invert whatever is beneath them.
            let v = viewPoint(ofPixel: c)
            ctx.saveGState()
            ctx.setBlendMode(.difference)
            ctx.setStrokeColor(NSColor(white: 0.55, alpha: 1).cgColor)
            ctx.setLineWidth(1 / scale)
            ctx.move(to: CGPoint(x: v.x, y: 0)); ctx.addLine(to: CGPoint(x: v.x, y: bounds.maxY))
            ctx.move(to: CGPoint(x: 0, y: v.y)); ctx.addLine(to: CGPoint(x: bounds.maxX, y: v.y))
            ctx.strokePath()
            ctx.restoreGState()
        }

        if let c = cursorPixel {
            var lines = ["x \(Int(c.x))  y \(Int(c.y)) px"]
            if let sel = selectionPixels {
                lines.append("\(Int(sel.width)) × \(Int(sel.height)) px")
            } else if let hex = Loupe.hexColor(of: frozen.image, x: Int(c.x), y: Int(c.y)) {
                lines.append(hex)
            }
            Loupe.draw(in: ctx, image: frozen.image, pixelX: Int(c.x), pixelY: Int(c.y),
                       cursor: viewPoint(ofPixel: c), bounds: bounds, lines: lines)
        }
        if anchorPixel == nil { drawHint() }
    }

    private func drawSizeLabel(_ text: String, near r: CGRect) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        var origin = CGPoint(x: r.minX, y: r.maxY + 8)
        if origin.y + size.height + 8 > bounds.maxY { origin.y = r.minY - size.height - 14 }
        if origin.y < 4 { origin.y = r.minY + 6 }
        let pill = CGRect(x: origin.x, y: origin.y, width: size.width + 14, height: size.height + 6)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 5, yRadius: 5).fill()
        (text as NSString).draw(at: CGPoint(x: pill.minX + 7, y: pill.minY + 3), withAttributes: attrs)
    }

    private func drawHint() {
        let text = "Drag to capture · Arrow keys move 1 px · Space: window · Esc: cancel" as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .medium),
                                                    .foregroundColor: NSColor.white]
        let size = text.size(withAttributes: attrs)
        let pill = CGRect(x: bounds.midX - size.width / 2 - 12, y: 40, width: size.width + 24, height: size.height + 12)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 8, yRadius: 8).fill()
        text.draw(at: CGPoint(x: pill.minX + 12, y: pill.minY + 6), withAttributes: attrs)
    }
}
