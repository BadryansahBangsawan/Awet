import Foundation

enum LowPowerSwitch {
    /// Fixed arguments only; affects the battery profile and leaves the one for the adapter alone.
    static func set(_ on: Bool) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-b", "lowpowermode", on ? "1" : "0"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return }
        process.waitUntilExit()
    }
}
