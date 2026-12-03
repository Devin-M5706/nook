import Foundation

/// One parsed assistant line: its usage plus the key used to collapse streaming repeats.
struct UsageRecord: Equatable, Sendable {
    /// `message.id|requestId` (or just `message.id`); nil when the line has neither, in
    /// which case the scanner keys it by file and byte offset instead.
    var key: String?
    var entry: UsageEntry
}

/// Parses one line of a Claude Code transcript (`~/.claude/projects/**/*.jsonl`).
///
/// Privacy: the Decodable below names only the fields Nook needs. Everything else in the
/// line (message content, prompts, tool input, paths) is skipped by the decoder and never
/// stored. Nothing here logs.
enum UsageLineParser {
    private struct Line: Decodable {
        var type: String?
        var timestamp: String?
        var sessionId: String?
        var requestId: String?
        var message: Message?

        struct Message: Decodable {
            var id: String?
            var model: String?
            var usage: Usage?
        }

        struct Usage: Decodable {
            var input_tokens: Int?
            var output_tokens: Int?
            var cache_creation_input_tokens: Int?
            var cache_read_input_tokens: Int?
        }
    }

    static let syntheticModel = "<synthetic>"

    private static let assistantMarker = Array("\"assistant\"".utf8)
    private static let usageMarker = Array("\"usage\"".utf8)

    /// Cheap byte check that skips the JSON decoder for lines that can't be assistant
    /// usage lines (user turns, tool results, summaries: most of the bytes on disk).
    static func mightContainUsage(_ bytes: UnsafeRawBufferPointer) -> Bool {
        contains(bytes, assistantMarker) && contains(bytes, usageMarker)
    }

    static func parse(_ line: Data, decoder: JSONDecoder = JSONDecoder()) -> UsageRecord? {
        let plausible = line.withUnsafeBytes { mightContainUsage($0) }
        guard plausible, let decoded = try? decoder.decode(Line.self, from: line) else { return nil }
        return record(from: decoded)
    }

    private static func record(from line: Line) -> UsageRecord? {
        guard line.type == "assistant",
              let message = line.message,
              let usage = message.usage,
              let stamp = line.timestamp,
              let date = parseTimestamp(stamp) else { return nil }
        let model = message.model ?? "unknown"
        guard model != syntheticModel else { return nil }
        let tokens = TokenCounts(input: max(0, usage.input_tokens ?? 0),
                                 output: max(0, usage.output_tokens ?? 0),
                                 cacheCreation: max(0, usage.cache_creation_input_tokens ?? 0),
                                 cacheRead: max(0, usage.cache_read_input_tokens ?? 0))
        let key: String?
        switch (message.id, line.requestId) {
        case let (id?, req?): key = "\(id)|\(req)"
        case let (id?, nil): key = id
        default: key = nil
        }
        let entry = UsageEntry(timestamp: date, model: model, sessionId: line.sessionId ?? "", tokens: tokens)
        return UsageRecord(key: key, entry: entry)
    }

    // MARK: Timestamps

    /// Fast path for `2026-11-27T18:16:44.790Z` and `...+02:00`; falls back to Foundation
    /// for anything unusual. A formatter per line would dominate the first scan.
    static func parseTimestamp(_ string: String) -> Date? {
        var s = string
        if let fast = s.withUTF8({ fastParse($0) }) { return fast }
        return try? Date(string, strategy: .iso8601)
    }

    private static func fastParse(_ u: UnsafeBufferPointer<UInt8>) -> Date? {
        guard u.count >= 20, u[4] == 0x2D, u[7] == 0x2D, u[10] == 0x54 || u[10] == 0x20,
              u[13] == 0x3A, u[16] == 0x3A else { return nil }
        func num(_ from: Int, _ len: Int) -> Int? {
            var v = 0
            for i in from..<(from + len) {
                let c = u[i]
                guard c >= 0x30, c <= 0x39 else { return nil }
                v = v * 10 + Int(c - 0x30)
            }
            return v
        }
        guard let year = num(0, 4), let month = num(5, 2), let day = num(8, 2),
              let hour = num(11, 2), let minute = num(14, 2), let second = num(17, 2),
              (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second < 61
        else { return nil }

        var i = 19
        var fraction = 0.0
        if i < u.count, u[i] == 0x2E {
            i += 1
            var scale = 0.1
            let start = i
            while i < u.count, u[i] >= 0x30, u[i] <= 0x39 {
                fraction += Double(u[i] - 0x30) * scale
                scale /= 10
                i += 1
            }
            guard i > start else { return nil }
        }
        guard i < u.count else { return nil }
        var offset = 0
        switch u[i] {
        case 0x5A: // Z
            guard i + 1 == u.count else { return nil }
        case 0x2B, 0x2D: // + -
            let sign = u[i] == 0x2B ? 1 : -1
            let rest = u.count - i - 1
            if rest == 5, u[i + 3] == 0x3A, let h = num(i + 1, 2), let m = num(i + 4, 2) {
                offset = sign * (h * 3600 + m * 60)
            } else if rest == 4, let h = num(i + 1, 2), let m = num(i + 3, 2) {
                offset = sign * (h * 3600 + m * 60)
            } else {
                return nil
            }
        default:
            return nil
        }

        // Days from civil (Howard Hinnant), proleptic Gregorian, UTC.
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146_097 + doe - 719_468
        let seconds = days * 86_400 + hour * 3600 + minute * 60 + second - offset
        return Date(timeIntervalSince1970: Double(seconds) + fraction)
    }

    // MARK: Bytes

    static func contains(_ haystack: UnsafeRawBufferPointer, _ needle: [UInt8]) -> Bool {
        guard let base = haystack.baseAddress, haystack.count >= needle.count else { return false }
        return needle.withUnsafeBytes { n in
            memmem(base, haystack.count, n.baseAddress!, n.count) != nil
        }
    }
}

/// Collapses streaming repeats: Claude Code writes the same assistant message several
/// times as it streams. Keyed by `message.id|requestId`; the copy with the largest total
/// wins, and on a tie the later one (the final write).
struct UsageDeduper: Sendable {
    private(set) var byKey: [String: UsageEntry] = [:]

    var entries: [UsageEntry] { Array(byKey.values) }
    var count: Int { byKey.count }

    /// Returns true if the stored set changed.
    @discardableResult
    mutating func insert(key: String, entry: UsageEntry) -> Bool {
        if let old = byKey[key] {
            guard entry.tokens.total >= old.tokens.total, entry != old else { return false }
        }
        byKey[key] = entry
        return true
    }

    /// Drops entries older than `cutoff`. Returns true if anything was removed.
    @discardableResult
    mutating func prune(before cutoff: Date) -> Bool {
        let before = byKey.count
        byKey = byKey.filter { $0.value.timestamp >= cutoff }
        return byKey.count != before
    }

    mutating func removeAll() { byKey.removeAll() }
}
