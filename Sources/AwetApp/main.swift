import AppKit
import AwetCore
import AwetScreens
import AwetUI

MainActor.assumeIsolated {
    let options = LaunchOptions(CommandLine.arguments)
    let app = NSApplication.shared
    AwetFont.register()
    if let request = options.snapshot {
        L10n.load("id")
        exit(SnapshotRunner.run(request))
    }
    guard let services = Composition.services(demo: options.isDemo) else {
        FileHandle.standardError.write(Data("Awet: layanan asli belum dipasang. Jalankan dengan --demo.\n".utf8))
        exit(64)
    }
    L10n.load(services.preferences.language)
    let delegate = AppDelegate(services: services, reduceMotion: options.reduceMotion ? true : nil)
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
}
