import Foundation

/// `--demo`, or `--snapshot <name> <file.png> [--dark] [--reduce-motion] [--language en]`.
struct LaunchOptions {
    struct Snapshot {
        var name: String
        var file: URL
        var dark: Bool
        var reduceMotion: Bool
        var language: String
    }
    var isDemo = false
    var reduceMotion = false
    var snapshot: Snapshot?

    init(_ arguments: [String]) {
        isDemo = arguments.contains("--demo")
        reduceMotion = arguments.contains("--reduce-motion")
        guard let i = arguments.firstIndex(of: "--snapshot") else { return }
        let words = arguments[(i + 1)...].prefix { !$0.hasPrefix("--") }
        // Pictures are Indonesian unless asked otherwise, whatever the Mac speaks.
        let language = arguments.firstIndex(of: "--language").flatMap { arguments.dropFirst($0 + 1).first }
        snapshot = Snapshot(
            name: words.first ?? "", file: URL(fileURLWithPath: words.dropFirst().first ?? "snapshot.png"),
            dark: arguments.contains("--dark"), reduceMotion: reduceMotion,
            language: language ?? "id")
    }
}
