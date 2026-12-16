import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Draws screenshots and annotations. Every drawing function expects a
/// y-down context whose units are image pixels.
@MainActor
enum Renderer {

    // MARK: Image I/O

    nonisolated static func loadImage(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    /// PNG data that carries DPI, so a 2x capture pastes at its on-screen size.
    nonisolated static func pngData(_ image: CGImage, scale: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        let dpi = 72 * max(1, scale)
        let props: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// Bakes the crop and every annotation into a new image.
    static func flatten(base: CGImage, doc: EditDocument) -> CGImage? {
        let full = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        let crop = (doc.crop ?? full).integral.intersection(full)
        let w = Int(crop.width), h = Int(crop.height)
        guard w > 0, h > 0 else { return nil }
        let space: CGColorSpace = {
            if let cs = base.colorSpace, cs.model == .rgb { return cs }
            return CGColorSpace(name: CGColorSpace.sRGB)!
        }()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -crop.minX, y: -crop.minY)
        drawImage(base, in: full, ctx: ctx)
        for a in doc.annotations { draw(a, base: base, ctx: ctx, deviceScale: 1) }
        return ctx.makeImage()
    }

    // MARK: Drawing

    /// Draws a CGImage upright inside a y-down context.
    static func drawImage(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    /// `deviceScale` is how many base-space units one image pixel occupies
    /// (shadows ignore the CTM, so they need it to stay proportional).
    static func draw(_ a: Annotation, base: CGImage, ctx: CGContext, deviceScale: CGFloat) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setStrokeColor(a.color.cgColor)
        ctx.setFillColor(a.color.cgColor)
        ctx.setLineWidth(a.lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        switch a.kind {
        case .arrow:
            drawArrow(a, ctx: ctx)
        case .rect:
            ctx.stroke(a.rect)
        case .ellipse:
            ctx.strokeEllipse(in: a.rect)
        case .highlight:
            ctx.setBlendMode(.multiply)
            ctx.fill(a.rect)
        case .pixelate:
            drawPixelated(a, base: base, ctx: ctx)
        case .text:
            drawText(a, ctx: ctx, deviceScale: deviceScale)
        }
    }

    private static func drawArrow(_ a: Annotation, ctx: CGContext) {
        let s = a.start, e = a.end
        let dx = e.x - s.x, dy = e.y - s.y
        let len = hypot(dx, dy)
        guard len > 1 else { return }
        let ux = dx / len, uy = dy / len
        let head = min(max(a.lineWidth * 4.2, 14), len * 0.75)
        let halfW = head * 0.6
        let bx = e.x - ux * head, by = e.y - uy * head
        // Shaft (round cap tucks inside the head).
        ctx.move(to: s)
        ctx.addLine(to: CGPoint(x: bx, y: by))
        ctx.strokePath()
        // Head.
        let px = -uy, py = ux
        ctx.move(to: e)
        ctx.addLine(to: CGPoint(x: bx + px * halfW, y: by + py * halfW))
        ctx.addLine(to: CGPoint(x: bx - px * halfW, y: by - py * halfW))
        ctx.closePath()
        ctx.setLineWidth(max(1, a.lineWidth * 0.35))
        ctx.drawPath(using: .fillStroke)
    }

    private static func drawPixelated(_ a: Annotation, base: CGImage, ctx: CGContext) {
        let full = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        let r = a.rect.integral.intersection(full)
        guard r.width >= 2, r.height >= 2, let sub = base.cropping(to: r) else { return }
        let block = max(4, a.blockSize)
        let w = max(1, Int((r.width / block).rounded())), h = max(1, Int((r.height / block).rounded()))
        guard let small = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        small.interpolationQuality = .medium
        small.draw(sub, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let tiny = small.makeImage() else { return }
        ctx.interpolationQuality = .none
        drawImage(tiny, in: r, ctx: ctx)
    }

    static func textAttributes(_ a: Annotation) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: a.fontSize, weight: .bold),
         .foregroundColor: a.color.nsColor]
    }

    static func textSize(_ a: Annotation) -> CGSize {
        let s = NSAttributedString(string: a.text.isEmpty ? " " : a.text, attributes: textAttributes(a)).size()
        return CGSize(width: ceil(s.width), height: ceil(s.height))
    }

    private static func drawText(_ a: Annotation, ctx: CGContext, deviceScale: CGFloat) {
        guard !a.text.isEmpty else { return }
        let str = NSAttributedString(string: a.text, attributes: textAttributes(a))
        // A soft contrasting glow keeps text readable on any background.
        let glow = a.color.luminance > 0.6
            ? NSColor.black.withAlphaComponent(0.8)
            : NSColor.white.withAlphaComponent(0.95)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        ctx.setShadow(offset: .zero, blur: max(1.5, a.fontSize * 0.18 * deviceScale), color: glow.cgColor)
        str.draw(at: a.start)
        str.draw(at: a.start)
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: Geometry

    static func bounds(of a: Annotation) -> CGRect {
        switch a.kind {
        case .text: return CGRect(origin: a.start, size: textSize(a))
        case .arrow: return a.rect.insetBy(dx: -a.lineWidth * 2, dy: -a.lineWidth * 2)
        default: return a.rect.insetBy(dx: -a.lineWidth / 2, dy: -a.lineWidth / 2)
        }
    }

    static func hitTest(_ a: Annotation, point p: CGPoint, tolerance t: CGFloat) -> Bool {
        let slack = t + a.lineWidth / 2
        switch a.kind {
        case .arrow:
            return distance(from: p, toSegment: a.start, a.end) <= slack + a.lineWidth
        case .text, .highlight, .pixelate:
            return bounds(of: a).insetBy(dx: -t, dy: -t).contains(p)
        case .rect:
            let outer = a.rect.insetBy(dx: -slack, dy: -slack)
            let inner = a.rect.insetBy(dx: slack, dy: slack)
            return outer.contains(p) && !(inner.width > 0 && inner.height > 0 && inner.contains(p))
        case .ellipse:
            let r = a.rect
            let rx = max(r.width / 2, 1), ry = max(r.height / 2, 1)
            let v = hypot((p.x - r.midX) / rx, (p.y - r.midY) / ry)
            return abs(v - 1) * min(rx, ry) <= slack
        }
    }

    static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

/// `Bear Shot --capture-test out.png`: reports what a capture of each display produces.
@MainActor
enum CaptureTest {
    static func run(output: String) async {
        do {
            let screens = try await ScreenGrabber.captureAll()
            for (i, s) in screens.enumerated() {
                let f = s.screen.frame
                print("display \(i): \(Int(f.width))x\(Int(f.height)) pt, backing \(s.screen.backingScaleFactor)x -> captured \(s.image.width)x\(s.image.height) px, \(s.image.bitsPerComponent)-bit, color: \(s.image.colorSpace?.name.map { $0 as String } ?? "?")")
            }
            if let first = screens.first, let png = Renderer.pngData(first.image, scale: first.scale) {
                try png.write(to: URL(fileURLWithPath: output))
                print("wrote \(png.count) bytes")
            }
        } catch {
            print("capture failed: \(error)")
        }
    }
}

/// `Bear Shot --overlay-test in.png outPrefix`: renders the capture screen (hover and drag states)
/// over an image, treating it as a 2x display.
@MainActor
enum OverlayTest {
    static func run(input: String, outputPrefix: String) {
        guard let img = Renderer.loadImage(URL(fileURLWithPath: input)), let screen = NSScreen.main else { return }
        let frame = CGRect(x: 0, y: 0, width: CGFloat(img.width) / 2, height: CGFloat(img.height) / 2)
        let frozen = FrozenScreen(screen: screen, frame: frame, image: img)
        let states: [(String, CGPoint?, CGPoint)] = [
            ("hover", nil, CGPoint(x: img.width / 3, y: img.height / 3)),
            ("drag", CGPoint(x: img.width / 5, y: img.height / 5), CGPoint(x: img.width * 3 / 5, y: img.height / 2)),
        ]
        for (name, anchor, cursor) in states {
            let view = SelectionView(frozen: frozen, selector: AreaSelector.shared)
            view.frame = frame
            view.setTestState(anchor: anchor, cursor: cursor)
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSImage(cgImage: img, size: frame.size).draw(in: view.bounds)
            NSGraphicsContext.restoreGraphicsState()
            view.cacheDisplay(in: view.bounds, to: rep)
            let url = URL(fileURLWithPath: "\(outputPrefix)-\(name).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            print("wrote \(url.path)")
        }
    }
}

/// `Bear Shot --render-test in.png out.png` draws every tool onto an image.
@MainActor
enum RenderTest {
    static func run(input: String, output: String) {
        guard let img = Renderer.loadImage(URL(fileURLWithPath: input)) else {
            print("Could not load \(input)"); return
        }
        let W = CGFloat(img.width), H = CGFloat(img.height)
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * W, y: y * H) }
        func ann(_ k: AnnotationKind, _ s: CGPoint, _ e: CGPoint, _ c: RGBA, _ text: String = "") -> Annotation {
            Annotation(kind: k, start: s, end: e, color: c, size: StrokeSize.defaultValue, scale: 2, text: text)
        }
        var doc = EditDocument()
        doc.annotations = [
            ann(.pixelate, pt(0.52, 0.70), pt(0.92, 0.92), .red),
            ann(.highlight, pt(0.52, 0.48), pt(0.92, 0.58), .yellow),
            ann(.arrow, pt(0.08, 0.08), pt(0.40, 0.34), .red),
            ann(.rect, pt(0.52, 0.08), pt(0.92, 0.40), .blue),
            ann(.ellipse, pt(0.08, 0.52), pt(0.40, 0.92), .green),
            ann(.text, pt(0.08, 0.40), pt(0.08, 0.40), .red, "Hello Bear Shot"),
        ]
        doc.crop = CGRect(x: 0.02 * W, y: 0.02 * H, width: 0.96 * W, height: 0.96 * H)
        guard let out = Renderer.flatten(base: img, doc: doc), let png = Renderer.pngData(out, scale: 2) else {
            print("Render failed"); return
        }
        do { try png.write(to: URL(fileURLWithPath: output)); print("Wrote \(output) \(out.width)x\(out.height)") }
        catch { print("Write failed: \(error)") }
    }
}
