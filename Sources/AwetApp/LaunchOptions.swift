import Foundation

/// `--demo`, or `--snapshot <name> <file.png> [--dark] [--reduce-motion]`.
struct LaunchOptions {
    struct Snapshot {
        var name: String
        var file: URL
        var dark: Bool
        var reduceMotion: Bool
    }
    var isDemo = false
    var reduceMotion = false
    var snapshot: Snapshot?

    init(_ arguments: [String]) {
        isDemo = arguments.contains("--demo")
        reduceMotion = arguments.contains("--reduce-motion")
        guard let i = arguments.firstIndex(of: "--snapshot") else { return }
        let words = arguments[(i + 1)...].prefix { !$0.hasPrefix("--") }
        snapshot = Snapshot(
            name: words.first ?? "", file: URL(fileURLWithPath: words.dropFirst().first ?? "snapshot.png"),
            dark: arguments.contains("--dark"), reduceMotion: reduceMotion)
    }
}
