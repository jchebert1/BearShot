import AppKit

/// The pixel magnifier shown beside the pointer, in the capture screen and the editor.
@MainActor
enum Loupe {
    /// Pixels shown across (odd, so one sits in the middle).
    static let cells = 17
    static let cellSize: CGFloat = 8
    static var magnifierSize: CGFloat { CGFloat(cells) * cellSize }
    static let infoHeight: CGFloat = 40
    private static let gap: CGFloat = 26

    /// Draws a magnified view of the pixels around (`pixelX`, `pixelY`) of `image`, placed beside
    /// `cursor` (in a y-down context) and kept inside `bounds`.
    static func draw(in ctx: CGContext, image: CGImage, pixelX px: Int, pixelY py: Int,
                     cursor: CGPoint, bounds: CGRect, lines: [String]) {
        let size = CGSize(width: magnifierSize, height: magnifierSize + infoHeight)
        var origin = CGPoint(x: cursor.x + gap, y: cursor.y + gap)
        if origin.x + size.width > bounds.maxX - 6 { origin.x = cursor.x - gap - size.width }
        if origin.y + size.height > bounds.maxY - 6 { origin.y = cursor.y - gap - size.height }
        origin.x = max(bounds.minX + 6, origin.x)
        origin.y = max(bounds.minY + 6, origin.y)

        let frame = CGRect(origin: origin, size: size)
        let mag = CGRect(origin: origin, size: CGSize(width: magnifierSize, height: magnifierSize))
        let outline = CGPath(roundedRect: frame, cornerWidth: 10, cornerHeight: 10, transform: nil)

        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 14, color: NSColor.black.withAlphaComponent(0.55).cgColor)
        ctx.addPath(outline)
        ctx.setFillColor(NSColor(white: 0.11, alpha: 0.97).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        // Magnified pixels, hard-edged.
        ctx.saveGState()
        ctx.addPath(outline)
        ctx.clip()
        ctx.clip(to: mag)
        ctx.setFillColor(NSColor(white: 0.2, alpha: 1).cgColor)
        ctx.fill(mag)
        let half = cells / 2
        let source = CGRect(x: px - half, y: py - half, width: cells, height: cells)
        let clipped = source.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        if !clipped.isNull, clipped.width > 0, let sub = image.cropping(to: clipped) {
            let dest = CGRect(x: mag.minX + (clipped.minX - source.minX) * cellSize,
                              y: mag.minY + (clipped.minY - source.minY) * cellSize,
                              width: clipped.width * cellSize, height: clipped.height * cellSize)
            ctx.interpolationQuality = .none
            Renderer.drawImage(sub, in: dest, ctx: ctx)
        }

        // Pixel grid.
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.22).cgColor)
        ctx.setLineWidth(0.5)
        for i in 1..<cells {
            let o = CGFloat(i) * cellSize
            ctx.move(to: CGPoint(x: mag.minX + o, y: mag.minY)); ctx.addLine(to: CGPoint(x: mag.minX + o, y: mag.maxY))
            ctx.move(to: CGPoint(x: mag.minX, y: mag.minY + o)); ctx.addLine(to: CGPoint(x: mag.maxX, y: mag.minY + o))
        }
        ctx.strokePath()

        // The exact pixel under the pointer.
        let center = CGRect(x: mag.minX + CGFloat(half) * cellSize, y: mag.minY + CGFloat(half) * cellSize,
                            width: cellSize, height: cellSize)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.85).cgColor)
        ctx.setLineWidth(3)
        ctx.stroke(center.insetBy(dx: -1, dy: -1))
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(center.insetBy(dx: -1, dy: -1))
        ctx.restoreGState()

        // Readout.
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        var y = mag.maxY + 5
        for line in lines.prefix(2) {
            (line as NSString).draw(at: CGPoint(x: mag.minX + 8, y: y), withAttributes: attrs)
            y += 16
        }
    }

    /// sRGB hex of one pixel, e.g. "#1E90FF".
    static func hexColor(of image: CGImage, x: Int, y: Int) -> String? {
        guard x >= 0, y >= 0, x < image.width, y < image.height,
              let pixel = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        let ok: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                      bytesPerRow: 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard ok else { return nil }
        return String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
    }
}
