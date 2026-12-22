import Foundation
import Observation

@MainActor @Observable
public final class DemoSaver: SaverService {
    public var apps: [SaverApp]
    public var lastError: String?

    /// The four apps of the approved design.
    public nonisolated static let design = [
        SaverApp(bundleID: "com.google.Chrome", name: "Google Chrome", isOn: true, isRunning: true, cpu: 0.03),
        SaverApp(bundleID: "com.hnc.Discord", name: "Discord", isOn: true, isRunning: true, cpu: 0.03),
        SaverApp(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", isOn: true, isRunning: true, cpu: 0.03),
        SaverApp(bundleID: "com.spotify.client", name: "Spotify", isRunning: true, cpu: 0.155),
    ]

    public init(apps: [SaverApp] = DemoSaver.design) { self.apps = apps }

    public func refresh() async {}
    public func choices() async -> [SaverChoice] {
        [
            SaverChoice(bundleID: "com.brave.Browser", name: "Brave", isRunning: true),
            SaverChoice(bundleID: "com.figma.Desktop", name: "Figma", isRunning: true),
            SaverChoice(bundleID: "ru.keepcoder.Telegram", name: "Telegram"),
            SaverChoice(bundleID: "us.zoom.xos", name: "zoom.us"),
        ].filter { choice in !apps.contains { $0.bundleID == choice.bundleID } }
    }
    public func add(_ choice: SaverChoice) {
        guard !apps.contains(where: { $0.bundleID == choice.bundleID }) else { return }
        apps.append(SaverApp(bundleID: choice.bundleID, name: choice.name, url: choice.url, isOn: true, isRunning: choice.isRunning))
    }
    public func set(_ bundleID: String, on: Bool) {
        guard let i = apps.firstIndex(where: { $0.bundleID == bundleID }) else { return }
        apps[i].isOn = on
    }
    public func remove(_ bundleID: String) { apps.removeAll { $0.bundleID == bundleID } }
}
