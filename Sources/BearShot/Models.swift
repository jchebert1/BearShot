import AppKit

/// A Codable sRGB color.
struct RGBA: Codable, Equatable, Hashable {
    var r: CGFloat
    var g: CGFloat
    var b: CGFloat
    var a: CGFloat

    init(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        r = c.redComponent; g = c.greenComponent; b = c.blueComponent; a = c.alphaComponent
    }

    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var luminance: CGFloat { 0.299 * r + 0.587 * g + 0.114 * b }

    static let red = RGBA(r: 1, g: 0.231, b: 0.188)
    static let orange = RGBA(r: 1, g: 0.584, b: 0)
    static let yellow = RGBA(r: 1, g: 0.8, b: 0)
    static let green = RGBA(r: 0.204, g: 0.78, b: 0.349)
    static let blue = RGBA(r: 0, g: 0.478, b: 1)
    static let purple = RGBA(r: 0.686, g: 0.322, b: 0.871)
    static let black = RGBA(r: 0, g: 0, b: 0)
    static let white = RGBA(r: 1, g: 1, b: 1)
    static let presets: [RGBA] = [.red, .orange, .yellow, .green, .blue, .purple, .black, .white]
}

enum AnnotationKind: String, Codable {
    case arrow, rect, ellipse, highlight, text, pixelate
}

/// One mark on a screenshot. All geometry is in image pixels, origin top-left.
struct Annotation: Codable, Equatable, Identifiable {
    var id: UUID
    var kind: AnnotationKind
    var start: CGPoint
    var end: CGPoint
    var color: RGBA
    /// Legacy S/M/L level (0–2), kept so older saved edits still load.
    var sizeLevel: Int
    /// Size in points from the slider; nil for marks made before the slider existed.
    var strokeSize: CGFloat?
    var lineWidth: CGFloat
    var fontSize: CGFloat
    var blockSize: CGFloat
    var text: String

    init(kind: AnnotationKind, start: CGPoint, end: CGPoint, color: RGBA, size: CGFloat, scale: CGFloat, text: String = "") {
        id = UUID()
        self.kind = kind
        self.start = start
        self.end = end
        self.color = color
        self.text = text
        sizeLevel = 0; lineWidth = 0; fontSize = 0; blockSize = 0
        apply(size: size, scale: scale)
    }

    var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    mutating func translate(dx: CGFloat, dy: CGFloat) {
        start.x += dx; start.y += dy
        end.x += dx; end.y += dy
    }

    /// The slider value this mark was drawn with.
    var pointSize: CGFloat { strokeSize ?? StrokeSize.legacy(level: sizeLevel) }

    mutating func apply(size: CGFloat, scale: CGFloat) {
        strokeSize = size
        sizeLevel = StrokeSize.nearestLegacyLevel(size)
        lineWidth = StrokeSize.lineWidth(size) * scale
        fontSize = StrokeSize.fontSize(size) * scale
        blockSize = StrokeSize.blockSize(size) * scale
    }
}

/// Non-destructive edits for one capture: the original image is never modified.
struct EditDocument: Codable, Equatable {
    var annotations: [Annotation] = []
    var crop: CGRect? = nil
    var isEmpty: Bool { annotations.isEmpty && crop == nil }
}

/// Mark size from the toolbar slider, in points (multiplied by the capture's pixel scale).
/// The slider sets the line width; text and pixelate block sizes follow from it.
/// 3, 5 and 8 match the old S, M and L.
enum StrokeSize {
    static let range: ClosedRange<CGFloat> = 1...24
    static let defaultValue: CGFloat = 5
    private static let legacyValues: [CGFloat] = [3, 5, 8]

    static func lineWidth(_ s: CGFloat) -> CGFloat { s }
    static func fontSize(_ s: CGFloat) -> CGFloat { 8 + 3 * s }
    static func blockSize(_ s: CGFloat) -> CGFloat { 2 * s }

    static func legacy(level: Int) -> CGFloat { legacyValues[min(max(level, 0), 2)] }

    static func nearestLegacyLevel(_ s: CGFloat) -> Int {
        legacyValues.indices.min { abs(legacyValues[$0] - s) < abs(legacyValues[$1] - s) } ?? 1
    }

    static func clamp(_ s: CGFloat) -> CGFloat { min(max(s.rounded(), range.lowerBound), range.upperBound) }
}

enum Tool: String, CaseIterable, Identifiable {
    case select, arrow, rect, ellipse, highlight, text, pixelate, crop

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "Select / Move"
        case .arrow: return "Arrow"
        case .rect: return "Box"
        case .ellipse: return "Circle"
        case .highlight: return "Highlighter"
        case .text: return "Text"
        case .pixelate: return "Pixelate (redact)"
        case .crop: return "Crop"
        }
    }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .rect: return "rectangle"
        case .ellipse: return "circle"
        case .highlight: return "highlighter"
        case .text: return "textformat"
        case .pixelate: return "checkerboard.rectangle"
        case .crop: return "crop"
        }
    }

    /// Single-key shortcut inside the editor.
    var key: String {
        switch self {
        case .select: return "v"
        case .arrow: return "a"
        case .rect: return "r"
        case .ellipse: return "o"
        case .highlight: return "h"
        case .text: return "t"
        case .pixelate: return "p"
        case .crop: return "c"
        }
    }

    var kind: AnnotationKind? {
        switch self {
        case .arrow: return .arrow
        case .rect: return .rect
        case .ellipse: return .ellipse
        case .highlight: return .highlight
        case .text: return .text
        case .pixelate: return .pixelate
        default: return nil
        }
    }
}
