import AppKit
import ImageIO
import SwiftUI

struct HistoryView: View {
    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var settings = AppSettings.shared
    @ViewState private var permissionGranted = Permissions.screenRecordingGranted

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if !permissionGranted { permissionBanner }
            if store.items.isEmpty { emptyState } else { grid }
        }
        .frame(minWidth: 640, minHeight: 420)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissionGranted = Permissions.screenRecordingGranted
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Screenshots").font(.title2.weight(.semibold))
                Text("\(store.items.count) saved · press \(settings.shortcut.display) to capture")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button { NSWorkspace.shared.open(store.picturesDir) } label: {
                Label("Open Folder", systemImage: "folder")
            }
            Button { Windows.showSettings() } label: {
                Label("Settings", systemImage: "gearshape")
            }
            Button { CaptureService.shared.capture(.area) } label: {
                Label("New Screenshot", systemImage: "camera.viewfinder")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var permissionBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text("Screen Recording permission needed").fontWeight(.semibold)
                Text("In System Settings › Privacy & Security › Screen & System Audio Recording, turn on Bear Shot, then click Reopen Bear Shot. Already on? Remove it with −, then click Open System Settings.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open System Settings") { Permissions.requestAndOpenSettings() }
            Button("Reopen Bear Shot") { Permissions.relaunch() }
                .help("macOS applies the permission only after Bear Shot restarts")
        }
        .padding(12)
        .background(Color.orange.opacity(0.1))
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.secondary)
            Text("No screenshots yet").font(.title3.weight(.semibold))
            Text("Press \(settings.shortcut.display) anywhere, or click the Bear Shot icon in the menu bar.")
                .foregroundStyle(.secondary)
            Button("Take a Screenshot") { CaptureService.shared.capture(.area) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var grid: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                ForEach(dayGroups) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(group.title)
                            .font(.headline)
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 320), spacing: 14)],
                                  alignment: .leading, spacing: 14) {
                            ForEach(group.items) { CaptureCard(item: $0) }
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    private var dayGroups: [DayGroup] {
        let cal = Calendar.current
        let grouped = Dictionary(grouping: store.items) { cal.startOfDay(for: $0.date) }
        return grouped.keys.sorted(by: >).map { day in
            DayGroup(id: day, title: DayGroup.title(for: day),
                     items: grouped[day]!.sorted { $0.date > $1.date })
        }
    }
}

struct DayGroup: Identifiable {
    let id: Date
    let title: String
    let items: [CaptureItem]

    static func title(for day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        let f = DateFormatter()
        f.dateFormat = cal.isDate(day, equalTo: Date(), toGranularity: .year) ? "EEEE, MMMM d" : "EEEE, MMMM d, yyyy"
        return f.string(from: day)
    }
}

struct CaptureCard: View {
    let item: CaptureItem
    @ViewState private var hovering = false
    @ViewState private var copied = false

    private var store: LibraryStore { LibraryStore.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topTrailing) {
                ThumbnailView(url: store.fileURL(for: item), version: item.version)
                    .frame(maxWidth: .infinity)
                    .frame(height: 150)
                    .background(Color.primary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.1)))
                if hovering {
                    HStack(spacing: 4) {
                        cardButton(copied ? "checkmark" : "doc.on.doc", "Copy to clipboard", copy)
                        cardButton("pencil", "Edit", edit)
                        cardButton("trash", "Move to Trash", delete)
                    }
                    .padding(6)
                }
            }
            HStack(spacing: 6) {
                Text(item.date, style: .time)
                if item.isEdited {
                    Text("Edited")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                        .foregroundStyle(Color.accentColor)
                }
                Spacer()
                Text("\(Int(item.finalPixelSize.width)) × \(Int(item.finalPixelSize.height))")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12).fill(hovering ? Color.primary.opacity(0.06) : Color.clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2, perform: edit)
        .onDrag { NSItemProvider(contentsOf: store.fileURL(for: item)) ?? NSItemProvider() }
        .contextMenu {
            Button("Open in Editor", action: edit)
            Button("Copy", action: copy)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.fileURL(for: item)]) }
            Divider()
            Button("Move to Trash", role: .destructive, action: delete)
        }
        .help("\(item.fileName)\nDouble-click to edit · drag into any app")
    }

    private func cardButton(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 26)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func copy() {
        Clipboard.copyFile(at: store.fileURL(for: item))
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
    }

    private func edit() { EditorWindowController.show(item) }
    private func delete() { store.delete(item) }
}

struct ThumbnailView: View {
    let url: URL
    let version: Int
    @ViewState private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(6)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: "\(url.path)#\(version)") {
            image = await ThumbnailLoader.load(url: url, version: version)
        }
    }
}

@MainActor
enum ThumbnailLoader {
    private static let cache = NSCache<NSString, NSImage>()

    static func load(url: URL, version: Int) async -> NSImage? {
        let key = "\(url.path)#\(version)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let path = url.path
        let cg: CGImage? = await Task.detached(priority: .userInitiated) {
            guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL,
                                                       [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 600,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        }.value
        guard let cg else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        cache.setObject(img, forKey: key)
        return img
    }
}
