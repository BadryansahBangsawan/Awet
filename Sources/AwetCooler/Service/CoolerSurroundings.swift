import AppKit
import AwetCore
import IOKit

/// What the battery room knows that matters here.
public struct CoolerPower: Sendable, Equatable {
    public var batteryC: Double?
    public var hasCharger: Bool
    public init(batteryC: Double?, hasCharger: Bool) {
        self.batteryC = batteryC
        self.hasCharger = hasCharger
    }
}

/// Time, sleep and slow work, so tests can hold them still.
@MainActor
protocol CoolerSurroundings: AnyObject {
    /// Seconds that only rise, sleep included. The clock of the Mac can be set back.
    var moment: TimeInterval { get }
    var date: Date { get }
    /// Awake only for itself: the lid is closed and no display shows anything.
    var isAwakeInTheDark: Bool { get }
    var onSleep: (() -> Void)? { get set }
    var onWake: (() -> Void)? { get set }
    /// Calls once a second until told to stop.
    func startTicking(_ tick: @escaping @MainActor () -> Void)
    func stopTicking()
    /// Reads away from the main thread.
    func read(_ chip: any ChipThermometer, _ done: @escaping @MainActor (ChipTemperature?) -> Void)
}

@MainActor
final class MacSurroundings: CoolerSurroundings {
    var onSleep: (() -> Void)?
    var onWake: (() -> Void)?
    private let queue = DispatchQueue(label: "com.awet.cooler.chip", qos: .utility)
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var observers: [NSObjectProtocol] = []

    var moment: TimeInterval { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000 }
    var date: Date { Date() }

    var isAwakeInTheDark: Bool { Self.lidIsClosed && CGDisplayIsAsleep(CGMainDisplayID()) != 0 }

    init() {
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onSleep?() }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onWake?() }
            },
        ]
    }

    deinit {
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    func startTicking(_ tick: @escaping @MainActor () -> Void) {
        stopTicking()
        // App Nap would stretch the second beyond the guard's patience, and the cooler would stop.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Awet follows the temperature of the Mac")
        let timer = Timer(timeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { tick() } }
        timer.tolerance = 0.1
        // Also while a menu is open or a window is dragged.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stopTicking() {
        timer?.invalidate()
        timer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    func read(_ chip: any ChipThermometer, _ done: @escaping @MainActor (ChipTemperature?) -> Void) {
        queue.async {
            let temperature = chip.read()
            DispatchQueue.main.async { MainActor.assumeIsolated { done(temperature) } }
        }
    }

    private static var lidIsClosed: Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        let state = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
        return state?.takeRetainedValue() as? Bool ?? false
    }
}
