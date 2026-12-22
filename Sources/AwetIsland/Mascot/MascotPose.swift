import Foundation

/// Which row of the sheet fits what happens now. The hand wins, then the air, then speech, then the mood.
struct MascotPose: Equatable {
    var mood: CompanionMood = .relaxed
    var act: MascotBrain.Act = .stand
    var isHeld = false
    var isAirborne = false
    var isWalking = false
    var isTalking = false
    var isThinking = false
    var isBlinking = false
    var isPleased = false
    /// The pointer moves, so the eyes follow it.
    var isWatching = false

    var sprite: SpriteState {
        if isHeld { return .seret }
        if isAirborne { return .lompat }
        if isWalking { return .jalan }
        if isPleased { return .selesai }
        if isThinking { return .kerja }
        if isTalking { return .ngomong }
        guard mood == .relaxed else { return mood.sprite }
        switch act {
        case .sit: return .duduk
        case .nap: return .tidur
        case .wave: return .selesai
        case .hop, .stand, .walk: return isBlinking ? .kedip : isWatching ? .lirik : .santai
        }
    }
}

/// Recognises stroking: the pointer goes back and forth over the mascot without a button.
struct StrokeReader {
    private var last: CGFloat?
    private var direction = 0
    private var turns: [TimeInterval] = []

    mutating func move(x: CGFloat, at now: TimeInterval) -> Bool {
        defer { last = x }
        guard let last, x != last else { return false }
        let heading = x > last ? 1 : -1
        if heading != direction {
            direction = heading
            turns.append(now)
        }
        turns.removeAll { now - $0 > 1.6 }
        guard turns.count >= 4 else { return false }
        self = StrokeReader()
        return true
    }
}
