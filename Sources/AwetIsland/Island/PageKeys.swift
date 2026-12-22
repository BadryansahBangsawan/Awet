import Observation

/// Up, down, Return and Space inside a page. Each page says what they mean; left and right always turn pages.
@MainActor
@Observable
final class PageKeys {
    private(set) var index: Int?
    @ObservationIgnored private(set) var count = 0
    @ObservationIgnored private var open: (Int) -> Void = { _ in }
    @ObservationIgnored private var step: ((Int) -> Void)?
    @ObservationIgnored private var space: (() -> Void)?

    /// A list or a row of choices: arrows select, Return or Space opens.
    func select(count: Int, open: @escaping (Int) -> Void) {
        reset(keepIndex: true)
        self.count = count
        self.open = open
        if let index, index >= count { self.index = count > 0 ? count - 1 : nil }
    }

    /// A value: arrows change it, Space is its switch.
    func adjust(step: @escaping (Int) -> Void, space: @escaping () -> Void) {
        reset()
        (self.step, self.space) = (step, space)
    }

    func reset(keepIndex: Bool = false) {
        if !keepIndex { index = nil }
        (count, open, step, space) = (0, { _ in }, nil, nil)
    }

    /// `distance` is 1 for down and -1 for up. Returns false when the page has no use for the key.
    func move(_ distance: Int) -> Bool {
        if let step {
            step(-distance)
            return true
        }
        guard count > 0 else { return false }
        index = index.map { min(max($0 + distance, 0), count - 1) } ?? (distance > 0 ? 0 : count - 1)
        return true
    }

    func press(isSpace: Bool) -> Bool {
        if isSpace, let space {
            space()
            return true
        }
        guard let index, index < count else { return false }
        open(index)
        return true
    }
}
