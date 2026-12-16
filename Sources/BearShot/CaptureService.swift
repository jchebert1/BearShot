import AppKit

enum CaptureMode {
    case area, window, screen
}

/// Area and full-screen captures freeze the displays with ScreenCaptureKit at native resolution
/// (Bear Shot's own selection screen with a pixel loupe). Window capture uses macOS's
/// `screencapture` so you can click any window.
@MainActor
final class CaptureService {
    static let shared = CaptureService()
    private var isCapturing = false

    func capture(_ mode: CaptureMode) {
        guard !isCapturing, !AreaSelector.shared.isActive else { return }
        guard Permissions.ensureScreenRecording() else { return }
        isCapturing = true

        switch mode {
        case .window:
            runScreencapture(["-i", "-W", "-o"])
        case .area, .screen:
            Task { @MainActor in
                do {
                    let screens = try await ScreenGrabber.captureAll()
                    if mode == .screen {
                        isCapturing = false
                        if let s = ScreenGrabber.screenUnderMouse(screens) { save(s.image, scale: s.scale) }
                    } else {
                        AreaSelector.shared.begin(screens) { outcome in self.areaFinished(outcome) }
                    }
                } catch {
                    NSLog("Bear Shot: ScreenCaptureKit failed (\(error)); using screencapture")
                    runScreencapture(mode == .screen ? ["-m"] : ["-i", "-o"])
                }
            }
        }
    }

    private func areaFinished(_ outcome: AreaSelector.Outcome) {
        isCapturing = false
        switch outcome {
        case .captured(let image, let scale):
            save(image, scale: scale)
        case .windowMode:
            capture(.window)
        case .cancelled:
            break
        }
    }

    /// Lossless PNG at full pixel resolution, tagged with the capture's color profile and Retina DPI.
    private func save(_ image: CGImage, scale: CGFloat) {
        if AppSettings.shared.playSound { Self.shutter?.play() }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("BearShot-\(UUID().uuidString).png")
        guard let png = Renderer.pngData(image, scale: scale), (try? png.write(to: tmp)) != nil else {
            NSSound.beep()
            return
        }
        finish(tmp)
    }

    private static let shutter = NSSound(
        contentsOfFile: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif",
        byReference: true)

    private func runScreencapture(_ modeArgs: [String]) {
        isCapturing = true
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("BearShot-\(UUID().uuidString).png")
        var args = modeArgs
        if !AppSettings.shared.playSound { args.append("-x") }
        args += ["-t", "png", tmp.path]

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = args
        process.terminationHandler = { _ in
            Task { @MainActor in
                CaptureService.shared.isCapturing = false
                CaptureService.shared.finish(tmp)
            }
        }
        do {
            try process.run()
        } catch {
            isCapturing = false
            NSAlert(error: error).runModal()
        }
    }

    private func finish(_ tmp: URL) {
        // No file means the capture was cancelled.
        guard FileManager.default.fileExists(atPath: tmp.path) else { return }
        let store = LibraryStore.shared
        guard let item = store.addCapture(from: tmp, moveSource: true) else { return }
        Clipboard.copyFile(at: store.fileURL(for: item))
        if AppSettings.shared.openEditorAfterCapture {
            EditorWindowController.show(item)
        }
    }
}
