import AppKit

MainActor.assumeIsolated {
    let args = CommandLine.arguments
    // Developer hook: render a sample set of annotations onto an image and exit.
    if let i = args.firstIndex(of: "--render-test"), args.count > i + 2 {
        RenderTest.run(input: args[i + 1], output: args[i + 2])
        exit(0)
    }

    if let i = args.firstIndex(of: "--overlay-test"), args.count > i + 2 {
        OverlayTest.run(input: args[i + 1], outputPrefix: args[i + 2])
        exit(0)
    }

    // Developer hook: grab each display the way a capture does and report size/color, then exit.
    if let i = args.firstIndex(of: "--capture-test"), args.count > i + 1 {
        let output = args[i + 1]
        _ = NSApplication.shared
        Task { @MainActor in
            await CaptureTest.run(output: output)
            exit(0)
        }
        RunLoop.main.run()
    }

    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
