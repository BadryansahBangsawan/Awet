import AppKit
import AwetCore
import AwetScreens
import AwetUI

MainActor.assumeIsolated {
    let options = LaunchOptions(CommandLine.arguments)
    let app = NSApplication.shared
    AwetFont.register()
    if let request = options.snapshot {
        L10n.load(request.language)
        exit(SnapshotRunner.run(request))
    }
    if SingleInstance.handOver() { exit(0) }
    ScreenPresence.shared = .ofThisMac()
    let services = Composition.services(demo: options.isDemo, welcome: options.showsWelcome)
    L10n.load(services.preferences.language)
    let delegate = AppDelegate(services: services, demo: options.isDemo, reduceMotion: options.reduceMotion ? true : nil)
    app.delegate = delegate
    // The Dock icon appears only while the window is open.
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
