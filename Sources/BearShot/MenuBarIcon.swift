import AppKit

/// The menu-bar icon: a bear's head inside viewfinder corners, a one-color version of the app icon.
/// It is a template image, so macOS tints it for light and dark menu bars and the clicked state.
enum MenuBarIcon {
    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            // Designed on a 36-unit grid (18 pt at 2x).
            ctx.scaleBy(x: 0.5, y: 0.5)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.setStrokeColor(NSColor.black.cgColor)

            // Viewfinder corners.
            ctx.setLineWidth(2.6)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for corner in [[(4.0, 10.5), (4.0, 4.0), (10.5, 4.0)], [(25.5, 4.0), (32.0, 4.0), (32.0, 10.5)],
                           [(32.0, 25.5), (32.0, 32.0), (25.5, 32.0)], [(10.5, 32.0), (4.0, 32.0), (4.0, 25.5)]] {
                ctx.move(to: CGPoint(x: corner[0].0, y: corner[0].1))
                for p in corner.dropFirst() { ctx.addLine(to: CGPoint(x: p.0, y: p.1)) }
            }
            ctx.strokePath()

            func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> CGRect {
                CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2)
            }
            // Bear: ears and head...
            ctx.fillEllipse(in: oval(12.6, 13.2, 2.9, 2.9))
            ctx.fillEllipse(in: oval(23.4, 13.2, 2.9, 2.9))
            ctx.fillEllipse(in: oval(18, 19.4, 7, 7))
            // ...with eyes and nose cut out.
            ctx.setBlendMode(.clear)
            ctx.fillEllipse(in: oval(15.2, 18.4, 1.25, 1.25))
            ctx.fillEllipse(in: oval(20.8, 18.4, 1.25, 1.25))
            ctx.fillEllipse(in: oval(18, 21.6, 1.7, 1.2))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Bear Shot"
        return image
    }
}
