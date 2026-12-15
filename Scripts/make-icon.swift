// Generates SnapMark's app icon set: swift make-icon.swift <output.iconset>
import AppKit

let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)

    // Body
    let body = NSRect(x: s * 0.098, y: s * 0.098, width: s * 0.804, height: s * 0.804)
    let shape = NSBezierPath(roundedRect: body, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(starting: NSColor(srgbRed: 0.30, green: 0.47, blue: 1.0, alpha: 1),
               ending: NSColor(srgbRed: 0.52, green: 0.27, blue: 0.93, alpha: 1))!
        .draw(in: shape, angle: -60)

    // Viewfinder corners
    NSColor.white.setStroke()
    let r = body.insetBy(dx: s * 0.15, dy: s * 0.15)
    let len = r.width * 0.26
    let corners: [(CGPoint, CGFloat, CGFloat)] = [
        (CGPoint(x: r.minX, y: r.maxY), 1, -1), (CGPoint(x: r.maxX, y: r.maxY), -1, -1),
        (CGPoint(x: r.minX, y: r.minY), 1, 1), (CGPoint(x: r.maxX, y: r.minY), -1, 1),
    ]
    for (p, dx, dy) in corners {
        let path = NSBezierPath()
        path.lineWidth = s * 0.05
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: CGPoint(x: p.x, y: p.y + dy * len))
        path.line(to: p)
        path.line(to: CGPoint(x: p.x + dx * len, y: p.y))
        path.stroke()
    }

    // Arrow
    let yellow = NSColor(srgbRed: 1.0, green: 0.82, blue: 0.2, alpha: 1)
    yellow.setStroke()
    yellow.setFill()
    let a = CGPoint(x: r.minX + r.width * 0.22, y: r.minY + r.height * 0.22)
    let b = CGPoint(x: r.maxX - r.width * 0.30, y: r.maxY - r.height * 0.30)
    let shaft = NSBezierPath()
    shaft.lineWidth = s * 0.06
    shaft.lineCapStyle = .round
    shaft.move(to: a)
    shaft.line(to: b)
    shaft.stroke()
    let head = s * 0.17
    let ang = atan2(b.y - a.y, b.x - a.x)
    let tip = CGPoint(x: b.x + cos(ang) * head * 0.45, y: b.y + sin(ang) * head * 0.45)
    let tri = NSBezierPath()
    tri.move(to: tip)
    tri.line(to: CGPoint(x: tip.x - cos(ang - 0.5) * head, y: tip.y - sin(ang - 0.5) * head))
    tri.line(to: CGPoint(x: tip.x - cos(ang + 0.5) * head, y: tip.y - sin(ang + 0.5) * head))
    tri.close()
    tri.lineJoinStyle = .round
    tri.lineWidth = s * 0.02
    tri.fill()
    tri.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, px) in sizes {
    try! render(px).write(to: outDir.appendingPathComponent("\(name).png"))
}
print("Icon set written to \(outDir.path)")
