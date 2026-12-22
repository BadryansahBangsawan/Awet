import Foundation

/// Finds names while you type. Case and accents do not count.
/// A name that starts with the query comes first, then a word that starts with it, then a match inside a word.
struct SearchIndex: Sendable {
    /// Order for equal matches: earlier entries win.
    struct Entry: Sendable {
        var id: String
        var name: String
        /// Other words that lead here, such as the English name. They count a little less than the name.
        var aliases: [String] = []
    }

    private struct Row: Sendable {
        var id: String
        var name: [UInt8]
        var aliases: [[UInt8]]
    }

    private let rows: [Row]

    init(_ entries: [Entry] = []) {
        rows = entries.map { Row(id: $0.id, name: Self.fold($0.name), aliases: $0.aliases.map(Self.fold)) }
    }

    /// Identifiers of the matches, best first. Every word of the query has to match.
    func search(_ query: String, limit: Int = .max) -> [String] {
        let whole = Self.fold(query)
        guard !whole.isEmpty else { return [] }
        let words = whole.split(separator: Self.space).map(Array.init)
        var hits: [(score: Int, length: Int, order: Int)] = []
        for (order, row) in rows.enumerated() {
            guard let score = Self.score(row, whole: whole, words: words) else { continue }
            hits.append((score, row.name.count, order))
        }
        hits.sort { ($0.score, $0.length, $0.order) < ($1.score, $1.length, $1.order) }
        return hits.prefix(limit).map { rows[$0.order].id }
    }

    /// Lower is better: 0 and 1 start of a name or alias, 2 and 3 start of a word, 4 and 5 inside, then loose words.
    private static func score(_ row: Row, whole: [UInt8], words: [[UInt8]]) -> Int? {
        if let score = score(row, whole) { return score }
        guard words.count > 1 else { return nil }
        var worst = 0
        for word in words {
            guard let score = score(row, word) else { return nil }
            worst = max(worst, score)
        }
        return worst + 6
    }

    private static func score(_ row: Row, _ query: [UInt8]) -> Int? {
        var best = place(of: query, in: row.name).map { $0 * 2 }
        for alias in row.aliases where best != 0 {
            guard let place = place(of: query, in: alias) else { continue }
            best = min(best ?? .max, place * 2 + 1)
        }
        return best
    }

    /// 0 at the start, 1 at the start of a word, 2 inside a word.
    private static func place(of query: [UInt8], in text: [UInt8]) -> Int? {
        let n = query.count, m = text.count
        guard n <= m else { return nil }
        return text.withUnsafeBufferPointer { t in
            query.withUnsafeBufferPointer { q in
                var found: Int?
                var i = 0
                while i <= m - n {
                    if t[i] == q[0] {
                        var j = 1
                        while j < n, t[i + j] == q[j] { j += 1 }
                        if j == n {
                            if i == 0 { return 0 }
                            if t[i - 1] == space { return 1 }
                            found = 2
                        }
                    }
                    i += 1
                }
                return found
            }
        }
    }

    private static let space = UInt8(ascii: " ")

    /// Lower case, no accents, and one space for every run of spaces and punctuation, so "zoom.us" has two words.
    static func fold(_ text: String) -> [UInt8] {
        let plain = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var result: [UInt8] = []
        result.reserveCapacity(plain.utf8.count)
        for scalar in plain.unicodeScalars {
            if scalar.properties.isAlphabetic || scalar.properties.numericType != nil || scalar.properties.isEmoji {
                result.append(contentsOf: String(scalar).utf8)
            } else if let last = result.last, last != space {
                result.append(space)
            }
        }
        if result.last == space { result.removeLast() }
        return result
    }
}
