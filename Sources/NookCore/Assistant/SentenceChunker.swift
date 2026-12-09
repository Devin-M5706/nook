import Foundation

/// Turns a streamed answer into whole sentences so speech can start before the stream ends.
///
/// Feed fragments as they arrive; each call returns the sentences it completed. A sentence
/// ends at a newline, or at `.`, `?` or `!` (plus any closing quotes or brackets) followed by
/// whitespace. A period is not an ending when it belongs to an abbreviation ("e.g.", "Mr.",
/// "U.S.", an initial) or when the next word starts lowercase. "3.14" never splits because no
/// whitespace follows the point. When the text so far ends right at a possible boundary the
/// chunker waits for the next fragment rather than guess; `flush()` returns whatever is left.
public struct SentenceChunker: Sendable, Equatable {
    private var buffer = ""

    public init() {}

    /// Text received but not yet returned as a sentence.
    public var pending: String { buffer }

    /// Appends `fragment` and returns every sentence it completed, trimmed, in order.
    public mutating func feed(_ fragment: String) -> [String] {
        buffer += fragment
        let chars = Array(buffer)
        var out: [String] = []
        var start = 0
        var i = 0

        func emit(_ end: Int) {
            let s = String(chars[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { out.append(s) }
        }

        scan: while i < chars.count {
            let c = chars[i]
            if c.isNewline {
                emit(i)
                i += 1
                start = i
                continue
            }
            guard Self.terminators.contains(c) else { i += 1; continue }

            // Take the whole run: "?!", "...", a closing quote or bracket.
            var j = i + 1
            while j < chars.count, Self.terminators.contains(chars[j]) || Self.closers.contains(chars[j]) {
                j += 1
            }
            if j == chars.count { break scan }          // can't tell yet
            guard chars[j].isWhitespace else { i = j; continue }  // "3.14", "a.b", "?x"

            let singlePeriod = c == "." && (j == i + 1 || !Self.terminators.contains(chars[i + 1]))
            if singlePeriod {
                if Self.isAbbreviation(chars, before: i) { i = j; continue }
                if !chars[j].isNewline {
                    var k = j
                    while k < chars.count, chars[k].isWhitespace, !chars[k].isNewline { k += 1 }
                    if k == chars.count { break scan }  // next word not here yet
                    if chars[k].isLowercase { i = j; continue }
                }
            }
            emit(j)
            start = j
            i = j
        }

        buffer = String(chars[start...])
        return out
    }

    /// Returns the unfinished remainder (trimmed, nil if empty) and clears it.
    public mutating func flush() -> String? {
        let rest = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return rest.isEmpty ? nil : rest
    }

    /// Drops anything buffered.
    public mutating func reset() { buffer = "" }

    // MARK: Heuristics

    static let terminators: Set<Character> = [".", "?", "!", "…"]
    static let closers: Set<Character> = ["\"", "'", ")", "]", "”", "’", "»"]
    private static let openers: Set<Character> = ["\"", "'", "(", "[", "“", "‘", "«"]

    /// Words that are almost always followed by more of the same sentence. "etc.", "Inc." and
    /// "no." are left out on purpose: they end sentences too often.
    static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "vs", "mt", "ft",
        "approx", "dept", "fig", "gen", "gov", "sen", "rep", "capt", "lt", "col", "sgt",
    ]

    /// Whether the word ending just before the period at `index` is an abbreviation.
    private static func isAbbreviation(_ chars: [Character], before index: Int) -> Bool {
        var t = index
        while t > 0, !chars[t - 1].isWhitespace { t -= 1 }
        var word = chars[t..<index].drop { openers.contains($0) }
        while let last = word.last, closers.contains(last) { word = word.dropLast() }
        guard !word.isEmpty else { return false }
        if word.count == 1, word.first!.isLetter { return true }   // an initial: "J. Smith"
        if word.contains(".") { return true }                       // "e.g", "U.S", "a.m"
        return abbreviations.contains(String(word).lowercased())
    }
}
