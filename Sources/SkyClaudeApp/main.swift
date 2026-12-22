import AppKit
import SkyCore

// SkyClaude.app — menu bar agent. See docs/superpowers/specs for the design.

let options: LaunchOptions
do {
    options = try LaunchOptions.parse(Array(CommandLine.arguments.dropFirst()))
} catch {
    FileHandle.standardError.write(Data("SkyClaude: \(error)\nusage: \(LaunchOptions.usage)\n".utf8))
    exit(64)
}

Log.shared = Log(url: options.logURL, level: options.logLevel)

// One instance per socket: if a live app answers, leave it alone.
if IPCClient.ping(path: options.socket, timeout: 0.5) != nil {
    Log.info("another instance is already running on \(options.socket); exiting")
    Log.shared.flush()
    exit(0)
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    if let forced = options.appearance { application.appearance = NSAppearance(named: forced == "dark" ? .darkAqua : .aqua) }

    let mainSize = NSScreen.screens.first?.frame.size ?? NSSize(width: 1470, height: 956)
    let platform: PlatformServices = options.demo
        ? DemoPlatform(screenSize: Point(x: mainSize.width, y: mainSize.height))
        : MacPlatform()

    let controller = AppController(options: options, platform: platform)
    application.delegate = controller
    controller.installSignalHandlers()
    application.run()
}
