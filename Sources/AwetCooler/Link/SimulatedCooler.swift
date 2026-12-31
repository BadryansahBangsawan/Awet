#if DEBUG
import Foundation

/// A cooler that behaves as the owner's did on 2026-12-29, with a plate that falls 2 degrees a second at 40 W.
/// It understands bytes, not commands, so the codec is part of every test.
struct SimulatedCooler {
    private(set) var plateC: Double
    var hotC = 35.0
    /// Seconds until a command shows.
    var delay: TimeInterval = 0.5
    /// This many of the next writes get lost.
    var losesWrites = 0
    /// Never answers and never hears.
    var isSilent = false
    /// Hears a question, but no command works any more.
    var ignoresCommands = false
    /// Level 1 on a Mac as recorded on 2026-12-30: quick at first, then slower and slower towards this plate. nil: the steady fall.
    var levelOneSettlesAt: Double?
    /// Under a working Mac as recorded on 2026-12-31 (chip 85 to 100 degrees): how warm its underside gets without a cooler. The plate
    /// drops at once when level 1 starts and jumps back at once when it stops, the Mac behind it follows in some ten seconds.
    var macSettlesAt: Double? { didSet { undersideC = plateC } }
    private var undersideC = 0.0
    /// The most its power supply gives.
    var mostWatts = 40
    /// Everything that reached it.
    private(set) var heard: [Data] = []
    private(set) var isLightOn: Bool?
    private(set) var level: Int
    private(set) var isFanOnly = false
    private(set) var isTurning: Bool
    private var time: TimeInterval
    private var pending: [(at: TimeInterval, bytes: [UInt8])] = []

    init(plateC: Double, level: Int = 0, at time: TimeInterval = 0) {
        self.plateC = plateC
        self.level = level
        self.time = time
        isTurning = level > 0
    }

    /// As another guard left it.
    init(plateC: Double, watts: Int, at time: TimeInterval) {
        self.init(plateC: plateC, level: watts == 2 ? 1 : ([8, 14, 18, 25, 40].firstIndex(of: watts) ?? -1) + 1, at: time)
        isFanOnly = watts == 2
    }

    var watts: Int { isFanOnly ? 2 : level == 0 ? 0 : min([8, 14, 18, 25, 40][level - 1], mostWatts) }

    mutating func advance(to now: TimeInterval) {
        while let next = pending.first, next.at <= now {
            pending.removeFirst()
            warm(until: next.at)
            obey(next.bytes)
        }
        warm(until: now)
    }

    private mutating func warm(until now: TimeInterval) {
        let seconds = max(0, now - time)
        time = max(time, now)
        if let levelOneSettlesAt, watts == 8 {
            plateC = levelOneSettlesAt + (plateC - levelOneSettlesAt) * exp(-seconds / 4)
            return
        }
        if let macSettlesAt {
            var left = seconds
            while left > 0 {
                let step = min(left, 0.05)
                let plate = 0.87 * (undersideC - plateC) - (watts > 2 ? 5.16 * Double(watts) / 8 : 0)
                undersideC += step * (0.39 * (plateC - undersideC) + 0.3 * (macSettlesAt - undersideC))
                plateC += step * plate
                left -= step
            }
            return
        }
        plateC = max(-30, plateC + seconds * (watts > 2 ? -Double(watts) / 20 : plateC < 40 ? 0.5 : 0))
    }

    private mutating func obey(_ bytes: [UInt8]) {
        switch bytes {
        case [0x06, 0x05, 0, 0, 0xFB, 0]: (level, isFanOnly, isTurning) = (0, false, false)
        case [0x05, 0x07, 0, 0, 1]: isFanOnly = true
        case [0x05, 0x07, 0, 0, 0]: isFanOnly = false
        case [0x05, 0x01, 0, 0, 0]: isLightOn = true
        case [0x05, 0x01, 0, 0, 3]: isLightOn = false
        default:
            // In fan only the maker's cooler keeps blowing.
            guard bytes.count == 6, bytes.starts(with: [0x06, 0x05, 0, 0, 4]), (1...5).contains(bytes[5]), !isFanOnly else { return }
            level = Int(bytes[5])
            isTurning = true
        }
    }

    /// The answer, when there is one.
    mutating func receive(_ data: Data, at now: TimeInterval) -> Data? {
        advance(to: now)
        guard !isSilent else { return nil }
        guard losesWrites == 0 else {
            losesWrites -= 1
            return nil
        }
        heard.append(data)
        guard data == Data([0x05, 0x06, 0x20, 0, 0]) else {
            if !ignoresCommands { pending.append((now + delay, [UInt8](data))) }
            return nil
        }
        let rpm = isTurning ? 3400 : 0
        return Data([
            0x8B, 0x06, 0x20, 0, UInt8(bitPattern: Int8(plateC.rounded(.down))), UInt8(bitPattern: Int8(hotC)), UInt8(rpm & 0xFF), UInt8(rpm >> 8),
            UInt8(watts), 0x0F, 0x01,
        ])
    }
}
#endif
