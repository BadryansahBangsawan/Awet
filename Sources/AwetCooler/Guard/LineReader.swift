import Foundation

/// Cuts what comes through a pipe into lines, also when one comes in pieces.
struct LineReader {
    /// An order has a few hundred bytes. More without an end is no order.
    private static let longest = 16_384
    private var rest = Data()

    mutating func take(_ data: Data) -> [Data] {
        rest.append(data)
        var lines = rest.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).map { Data($0) }
        rest = lines.removeLast()
        if rest.count > Self.longest { rest = Data() }
        return lines.filter { !$0.isEmpty }
    }

    /// The orders in it. A broken line is skipped and is no sign of life.
    mutating func orders(in data: Data) -> [GuardOrder] {
        take(data).compactMap { try? JSONDecoder().decode(GuardOrder.self, from: $0) }
    }
}
