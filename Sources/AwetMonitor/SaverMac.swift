import Foundation

/// When a process was born. A process number is reused; the number and this together are not.
struct ProcessStart: Codable, Sendable, Equatable {
    var seconds: UInt64
    var microseconds: UInt64
}

struct SaverProcess: Sendable, Equatable {
    var pid: Int32
    var parent: Int32
    var uid: UInt32
    var start: ProcessStart
    var path: String
    /// The process macOS holds responsible for this one, which is the app for XPC services outside its bundle.
    var responsible: Int32
}

struct SaverRunningApp: Sendable, Equatable {
    var bundleID: String
    var name: String
    /// Path of the .app bundle.
    var path: String
    var pid: Int32
    /// Has a Dock icon.
    var isRegular: Bool
}

/// Everything the saver asks of the Mac. Releasing a token ends what it watches.
@MainActor
protocol SaverMac: AnyObject {
    var ownPID: Int32 { get }
    var ownUID: UInt32 { get }
    func processes() -> [SaverProcess]
    func startTime(of pid: Int32) -> ProcessStart?
    /// `setpriority(PRIO_DARWIN_PROCESS)`. False when macOS refused.
    func setBackground(_ pid: Int32, _ on: Bool) -> Bool
    func cpuSeconds(of pid: Int32) -> Double
    func runningApps() -> [SaverRunningApp]
    func installedApps() async -> [SaverRunningApp]
    func frontApp() -> SaverRunningApp?
    func onBattery() -> Bool
    /// Calls back when the Mac goes onto the charger or off it.
    func watchPower(_ changed: @escaping @MainActor () -> Void) -> AnyObject
    /// Calls back when an app starts, quits or comes to the front.
    func watchApps(_ changed: @escaping @MainActor () -> Void) -> AnyObject
    func every(_ seconds: TimeInterval, _ tick: @escaping @MainActor () -> Void) -> AnyObject
}
