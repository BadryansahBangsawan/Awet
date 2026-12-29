import AwetCore
import Foundation

/// Awet to the guard, one JSON object per line on its standard input. Sent on every change and every 2 seconds, because
/// the guard turns the cooler off when it hears nothing for `GuardTalk.patience`.
public struct GuardOrder: Codable, Sendable, Equatable {
    /// Rises by one per order. The report repeats it, so Awet knows what was heard.
    public var number: Int
    public var output: CoolerOutput
    /// nil is the careful 29. The guard never goes below `GuardTalk.coldestLimit`.
    public var lowestPlateC: Double?
    public var light: Bool?
    /// The cooler found before. Without one the guard connects to nothing until `searches` is true.
    public var cooler: UUID?
    /// Looks for a new cooler for 15 seconds. True only in the one order that starts the search.
    public var searches: Bool
    /// Off, checked, and the connection given up.
    public var letsGo: Bool
    /// The user pulled the cooler's plug: without a link it no longer counts as running. True in one order, like `searches`.
    public var isUnplugged: Bool
    public init(
        number: Int, output: CoolerOutput, lowestPlateC: Double?, light: Bool? = nil, cooler: UUID? = nil, searches: Bool = false,
        letsGo: Bool = false, isUnplugged: Bool = false
    ) {
        self.number = number
        self.output = output
        self.lowestPlateC = lowestPlateC
        self.light = light
        self.cooler = cooler
        self.searches = searches
        self.letsGo = letsGo
        self.isUnplugged = isUnplugged
    }
}

/// The guard to Awet, one JSON object per line on its standard output: on every reading and every change.
public struct GuardReport: Codable, Sendable, Equatable {
    /// Of the last order it heard; 0 before the first.
    public var number: Int
    public var link: CoolerLink
    public var cooler: UUID?
    public var reading: CoolerReading?
    /// What the cooler was really told, after the guard's own limits.
    public var output: CoolerOutput
    /// Only the guard's own: `.dew`, `.tooHot`, `.noEffect`.
    public var holds: [CoolerHold]
    /// 0 W was read after the last off.
    public var isOffChecked: Bool
    /// It was started, by this guard or one before, and 0 W was not read since. Also true while it cannot be reached.
    public var mayRun: Bool
    public init(
        number: Int, link: CoolerLink, cooler: UUID? = nil, reading: CoolerReading? = nil, output: CoolerOutput = .off,
        holds: [CoolerHold] = [], isOffChecked: Bool = false, mayRun: Bool = false
    ) {
        self.number = number
        self.link = link
        self.cooler = cooler
        self.reading = reading
        self.output = output
        self.holds = holds
        self.isOffChecked = isOffChecked
        self.mayRun = mayRun
    }
}

public enum GuardTalk {
    public static let patience: TimeInterval = 10
    public static let renewal: TimeInterval = 2
    public static let coldestLimit = CoolerAir.plateLimitsC.lowerBound
    public static let carefulLimit = CoolerAir.carefulPlateC
}

/// A file that is there from before the first command that starts the cooler until 0 W was read. It outlives a guard that
/// crashed, Awet and a restart of the Mac. It holds the cooler's identifier. Written only by the guard that holds the lock.
public struct GuardMark: Sendable {
    private let folder: String
    private let path: String
    public init(folder: URL) {
        self.folder = folder.path
        path = folder.appendingPathComponent("cooler.running").path
    }
    public var isSet: Bool { access(path, F_OK) == 0 }
    /// nil also when the file says nothing that can be read. It counts as set all the same.
    var cooler: UUID? {
        (try? String(contentsOfFile: path, encoding: .utf8)).flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
    /// False when there is no file: then the cooler must not be started.
    func set(_ cooler: UUID?) -> Bool {
        let file = open(path, O_CREAT | O_WRONLY | O_TRUNC | O_CLOEXEC, 0o600)
        guard file >= 0 else { return false }
        // Without the identifier, on a full disk, it still says that a cooler may run.
        _ = Array((cooler?.uuidString ?? "").utf8).withUnsafeBytes { write(file, $0.baseAddress, $0.count) }
        close(file)
        return true
    }
    func clear() { unlink(path) }
    /// For Awet: only while no guard runs, and without waiting for one.
    func clearIfNoGuardRuns() -> Bool {
        guard let lock = GuardLock(folder: folder), lock.take() else { return false }
        defer { lock.release() }
        clear()
        return !isSet
    }
}
