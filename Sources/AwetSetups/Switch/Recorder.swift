import AwetCore
import Foundation

struct Recorder: Sendable {
    let outside: Outside

    func record(asking: Bool, windows: WindowPlacer?) async -> SetupRecording {
        var seen = Set<String>()
        let running = await outside.apps.running().filter { running in
            running.hasDockIcon && running.app.bundleID.lowercased() != outside.ownBundleID.lowercased()
                && seen.insert(running.app.bundleID.lowercased()).inserted
        }
        let finder = running.first { $0.app.bundleID == "com.apple.finder" }
        let apps = running.filter { $0.pid != finder?.pid }
        var recording = SetupRecording(items: apps.map { SetupItem(.app($0.app)) })
        if let folders = await outside.pages.finderFolders(asking: asking) {
            recording.items += folders.map { path in
                SetupItem(.folder(path: path.hasPrefix(outside.home + "/") ? "~" + path.dropFirst(outside.home.count) : path))
            }
        } else if let finder {
            recording.unreadable.append(finder.app)
        }
        for browser in apps.map(\.app) where BrowserScript.canRead(browser) {
            guard let tabs = await outside.pages.tabs(of: browser, asking: asking) else {
                recording.unreadable.append(browser)
                continue
            }
            var pages = Set<String>()
            for tab in tabs where Resolver.webAddress(tab)?.absoluteString == tab && pages.insert(tab).inserted {
                recording.items.append(SetupItem(.website(address: tab, browser: browser)))
            }
        }
        recording.layout = await windows?.capture(running)
        return recording
    }
}
