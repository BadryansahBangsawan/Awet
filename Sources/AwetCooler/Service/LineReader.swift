import Foundation

/// Puts lines together that a pipe hands over in pieces.
struct LineReader {
    /// No report is near this long. Without an end the bytes would pile up.
    static let longest = 65_536

    private var rest = Data()

    mutating func feed(_ data: Data) -> [Data] {
        rest.append(data)
        var parts = rest.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        rest = Data(parts.removeLast())
        if rest.count > Self.longest { rest = Data() }
        return parts.filter { !$0.isEmpty }.map { Data($0) }
    }
}
