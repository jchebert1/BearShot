import AppKit
import ImageIO
import UniformTypeIdentifiers

struct CaptureItem: Codable, Identifiable, Equatable {
    var id: UUID
    var date: Date
    var fileName: String
    var pixelWidth: Int
    var pixelHeight: Int
    var scale: CGFloat
    var doc: EditDocument
    var version: Int = 0

    var isEdited: Bool { !doc.isEmpty }
    var finalPixelSize: CGSize {
        doc.crop?.size ?? CGSize(width: pixelWidth, height: pixelHeight)
    }
}

/// Screenshot history.
/// - Final images (what you'd paste/share) live in ~/Pictures/Bear Shot.
/// - Untouched originals plus edit data live in ~/Library/Application Support/Bear Shot,
///   so every edit can be changed later.
@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var items: [CaptureItem] = []
    let picturesDir: URL
    let dataDir: URL
    var originalsDir: URL { dataDir.appendingPathComponent("Originals", isDirectory: true) }
    private var indexURL: URL { dataDir.appendingPathComponent("library.json") }

    private init() {
        let fm = FileManager.default
        let pictures = fm.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        picturesDir = pictures.appendingPathComponent("Bear Shot", isDirectory: true)
        dataDir = support.appendingPathComponent("Bear Shot", isDirectory: true)
        // The app used to be called SnapMark: carry its screenshots and history over once.
        Self.migrate(from: pictures.appendingPathComponent("SnapMark", isDirectory: true), to: picturesDir)
        Self.migrate(from: support.appendingPathComponent("SnapMark", isDirectory: true), to: dataDir)
        try? fm.createDirectory(at: picturesDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: dataDir.appendingPathComponent("Originals", isDirectory: true),
                                withIntermediateDirectories: true)
        // Load right away: files opened at launch can arrive before applicationDidFinishLaunching,
        // and saving before loading would overwrite the history.
        load()
    }

    /// Moves an old folder to its new name. If both exist, moves over whatever the new one lacks.
    private static func migrate(from old: URL, to new: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: old.path) else { return }
        if !fm.fileExists(atPath: new.path) {
            do {
                try fm.moveItem(at: old, to: new)
                return
            } catch {
                NSLog("Bear Shot: couldn't rename \(old.path): \(error)")
            }
        }
        try? fm.createDirectory(at: new, withIntermediateDirectories: true)
        for name in (try? fm.contentsOfDirectory(atPath: old.path)) ?? [] {
            let src = old.appendingPathComponent(name), dst = new.appendingPathComponent(name)
            if fm.fileExists(atPath: dst.path) {
                // Merge folders such as Originals one level down.
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: src.path, isDirectory: &isDir), isDir.boolValue { migrate(from: src, to: dst) }
            } else {
                try? fm.moveItem(at: src, to: dst)
            }
        }
        if ((try? fm.contentsOfDirectory(atPath: old.path)) ?? ["?"]).filter({ $0 != ".DS_Store" }).isEmpty {
            try? fm.removeItem(at: old)
        }
    }

    func fileURL(for item: CaptureItem) -> URL { picturesDir.appendingPathComponent(item.fileName) }
    func originalURL(for item: CaptureItem) -> URL { originalURL(forID: item.id) }
    func originalURL(forID id: UUID) -> URL { originalsDir.appendingPathComponent("\(id.uuidString).png") }
    func item(_ id: UUID) -> CaptureItem? { items.first { $0.id == id } }

    func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([CaptureItem].self, from: data) else {
            items = []
            return
        }
        let fm = FileManager.default
        // A screenshot deleted in Finder drops out of the history too.
        items = decoded
            .filter { fm.fileExists(atPath: fileURL(for: $0).path) && fm.fileExists(atPath: originalURL(for: $0).path) }
            .sorted { $0.date > $1.date }
        if items.count != decoded.count { persist() }
    }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(items)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            NSLog("Bear Shot: failed to save library: \(error)")
        }
    }

    private func uniqueFileName(for date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = "Bear Shot \(f.string(from: date))"
        var name = "\(base).png"
        var n = 2
        while FileManager.default.fileExists(atPath: picturesDir.appendingPathComponent(name).path) {
            name = "\(base) \(n).png"
            n += 1
        }
        return name
    }

    /// Adds an image file to the history. `moveSource` consumes the file (used for fresh captures).
    func addCapture(from url: URL, moveSource: Bool) -> CaptureItem? {
        let fm = FileManager.default
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let dpi = (props?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
        let scale = max(1, (dpi / 72).rounded())
        let date = Date()
        let item = CaptureItem(id: UUID(), date: date, fileName: uniqueFileName(for: date),
                               pixelWidth: img.width, pixelHeight: img.height,
                               scale: scale, doc: EditDocument())
        let original = originalURL(for: item)
        let isPNG = (CGImageSourceGetType(src) as String?) == UTType.png.identifier
        do {
            if isPNG {
                if moveSource { try fm.moveItem(at: url, to: original) } else { try fm.copyItem(at: url, to: original) }
            } else {
                guard let png = Renderer.pngData(img, scale: scale) else { return nil }
                try png.write(to: original)
                if moveSource { try? fm.removeItem(at: url) }
            }
            try fm.copyItem(at: original, to: fileURL(for: item))
        } catch {
            NSLog("Bear Shot: failed to store capture: \(error)")
            return nil
        }
        items.insert(item, at: 0)
        persist()
        return item
    }

    /// Saves edits and the flattened image that goes in the Pictures folder.
    func saveEdit(id: UUID, doc: EditDocument, png: Data) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        do {
            try png.write(to: fileURL(for: items[idx]), options: .atomic)
        } catch {
            NSLog("Bear Shot: failed to write image: \(error)")
        }
        items[idx].doc = doc
        items[idx].version += 1
        persist()
    }

    func delete(_ item: CaptureItem) {
        EditorWindowController.closeEditor(for: item.id)
        let fm = FileManager.default
        try? fm.trashItem(at: fileURL(for: item), resultingItemURL: nil)
        try? fm.removeItem(at: originalURL(for: item))
        items.removeAll { $0.id == item.id }
        persist()
    }
}

@MainActor
enum Clipboard {
    /// Puts the image on the clipboard as PNG and TIFF, so every app can paste it.
    static func copyImage(png: Data) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let entry = NSPasteboardItem()
        entry.setData(png, forType: .png)
        if let rep = NSBitmapImageRep(data: png), let tiff = rep.tiffRepresentation {
            entry.setData(tiff, forType: .tiff)
        }
        pb.writeObjects([entry])
    }

    static func copyFile(at url: URL) {
        if let data = try? Data(contentsOf: url) { copyImage(png: data) }
    }
}
