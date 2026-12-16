// Generates Bear Shot's app icon set: swift make-icon.swift <output.iconset>
// Design ("bear in the frame"): a bear face inside white viewfinder corners on a blue-purple squircle.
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
    let ctx = NSGraphicsContext.current!.cgContext
    func rgb(_ hex: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    // Draw in a 1024-unit, y-down design space mapped onto the standard macOS icon body.
    let body = CGRect(x: s * 0.098, y: s * 0.098, width: s * 0.804, height: s * 0.804)
    ctx.translateBy(x: body.minX, y: body.maxY)
    ctx.scaleBy(x: body.width / 1024, y: -body.height / 1024)

    // Squircle with a top-left to bottom-right gradient.
    let squircle = CGPath(roundedRect: CGRect(x: 0, y: 0, width: 1024, height: 1024),
                          cornerWidth: 230, cornerHeight: 230, transform: nil)
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: [rgb(0x3B82F6), rgb(0x8B5CF6)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 1024, y: 1024), options: [])
    ctx.restoreGState()

    // Viewfinder corners.
    ctx.setStrokeColor(rgb(0xFFFFFF))
    ctx.setLineWidth(56)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    for corner in [[(200, 340), (200, 200), (340, 200)], [(684, 200), (824, 200), (824, 340)],
                   [(824, 684), (824, 824), (684, 824)], [(340, 824), (200, 824), (200, 684)]] {
        ctx.move(to: CGPoint(x: corner[0].0, y: corner[0].1))
        for p in corner.dropFirst() { ctx.addLine(to: CGPoint(x: p.0, y: p.1)) }
    }
    ctx.strokePath()

    func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: UInt32) {
        ctx.setFillColor(rgb(color))
        ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }
    func ellipse(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ color: UInt32) {
        ctx.setFillColor(rgb(color))
        ctx.fillEllipse(in: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2))
    }

    // Bear: ears, head, muzzle, nose, mouth, eyes.
    circle(400, 395, 62, 0xFFFFFF)
    circle(624, 395, 62, 0xFFFFFF)
    circle(400, 395, 28, 0xC4B5FD)
    circle(624, 395, 28, 0xC4B5FD)
    circle(512, 530, 168, 0xFFFFFF)
    ellipse(512, 590, 80, 60, 0xEDE9FE)
    ellipse(512, 566, 26, 18, 0x1E1B4B)
    ctx.setStrokeColor(rgb(0x1E1B4B))
    ctx.setLineWidth(10)
    ctx.move(to: CGPoint(x: 512, y: 584))
    ctx.addLine(to: CGPoint(x: 512, y: 612))
    ctx.move(to: CGPoint(x: 490, y: 620))
    ctx.addQuadCurve(to: CGPoint(x: 534, y: 620), control: CGPoint(x: 512, y: 636))
    ctx.strokePath()
    circle(455, 500, 15, 0x1E1B4B)
    circle(569, 500, 15, 0x1E1B4B)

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
