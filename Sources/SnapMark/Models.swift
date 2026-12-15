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
    var sizeLevel: Int
    var lineWidth: CGFloat
    var fontSize: CGFloat
    var blockSize: CGFloat
    var text: String

    init(kind: AnnotationKind, start: CGPoint, end: CGPoint, color: RGBA, size: StrokeSize, scale: CGFloat, text: String = "") {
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

    mutating func apply(size: StrokeSize, scale: CGFloat) {
        sizeLevel = size.rawValue
        lineWidth = size.lineWidth * scale
        fontSize = size.fontSize * scale
        blockSize = size.blockSize * scale
    }
}

/// Non-destructive edits for one capture: the original image is never modified.
struct EditDocument: Codable, Equatable {
    var annotations: [Annotation] = []
    var crop: CGRect? = nil
    var isEmpty: Bool { annotations.isEmpty && crop == nil }
}

enum StrokeSize: Int, CaseIterable, Identifiable {
    case small = 0, medium, large
    var id: Int { rawValue }
    var label: String { ["S", "M", "L"][rawValue] }
    /// Sizes in points; multiplied by the capture's pixel scale.
    var lineWidth: CGFloat { [3, 5, 8][rawValue] }
    var fontSize: CGFloat { [16, 22, 32][rawValue] }
    var blockSize: CGFloat { [6, 10, 16][rawValue] }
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
