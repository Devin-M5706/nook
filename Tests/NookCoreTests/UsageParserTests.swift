import Foundation
import Testing
@testable import NookCore

/// Builds a synthetic assistant line. Content is fake; only the shape matters.
func assistantLine(id: String?, request: String?, model: String = "claude-opus-5-5",
                   at timestamp: String = "2026-11-30T10:00:00.000Z", session: String = "sess-x",
                   input: Int = 1, output: Int = 2, cacheCreation: Int = 3, cacheRead: Int = 4) -> String {
    var top = "\"type\":\"assistant\",\"timestamp\":\"\(timestamp)\",\"sessionId\":\"\(session)\""
    if let request { top += ",\"requestId\":\"\(request)\"" }
    let idPart = id.map { "\"id\":\"\($0)\"," } ?? ""
    let usage = "{\"input_tokens\":\(input),\"output_tokens\":\(output),\"cache_creation_input_tokens\":\(cacheCreation),\"cache_read_input_tokens\":\(cacheRead)}"
    return "{\(top),\"message\":{\(idPart)\"model\":\"\(model)\",\"role\":\"assistant\",\"content\":[{\"type\":\"text\",\"text\":\"fake\"}],\"usage\":\(usage)}}"
}

private func iso(_ s: String) -> Date { try! Date(s, strategy: .iso8601) }

@Suite struct UsageLineParserTests {
    @Test func parsesAssistantUsage() throws {
        let line = assistantLine(id: "msg_a", request: "req_a", input: 10, output: 20, cacheCreation: 30, cacheRead: 40)
        let r = try #require(UsageLineParser.parse(Data(line.utf8)))
        #expect(r.key == "msg_a|req_a")
        #expect(r.entry.model == "claude-opus-5-5")
        #expect(r.entry.sessionId == "sess-x")
        #expect(r.entry.tokens == TokenCounts(input: 10, output: 20, cacheCreation: 30, cacheRead: 40))
        #expect(r.entry.timestamp == iso("2026-11-30T10:00:00Z"))
    }

    @Test func keyFallsBackToMessageIdThenNil() throws {
        #expect(UsageLineParser.parse(Data(assistantLine(id: "msg_b", request: nil).utf8))?.key == "msg_b")
        let unkeyed = try #require(UsageLineParser.parse(Data(assistantLine(id: nil, request: "req").utf8)))
        #expect(unkeyed.key == nil)
    }

    @Test func skipsSyntheticModel() {
        #expect(UsageLineParser.parse(Data(assistantLine(id: "m", request: "r", model: "<synthetic>").utf8)) == nil)
    }

    @Test func skipsLinesWithoutUsageOrNotAssistant() {
        let noUsage = #"{"type":"assistant","timestamp":"2026-11-30T10:00:00.000Z","message":{"id":"m","model":"claude-opus-5-5","content":[]}}"#
        let user = #"{"type":"user","timestamp":"2026-11-30T10:00:00.000Z","message":{"role":"assistant","usage":{"input_tokens":5}}}"#
        let garbage = #"{"type":"assistant","usage": nope"#
        #expect(UsageLineParser.parse(Data(noUsage.utf8)) == nil)
        #expect(UsageLineParser.parse(Data(user.utf8)) == nil)
        #expect(UsageLineParser.parse(Data(garbage.utf8)) == nil)
        #expect(UsageLineParser.parse(Data()) == nil)
    }

    @Test func missingTokenFieldsCountAsZero() throws {
        let line = #"{"type":"assistant","timestamp":"2026-11-30T10:00:00Z","requestId":"r","message":{"id":"m","model":"claude-opus-5-5","usage":{"output_tokens":7}}}"#
        let r = try #require(UsageLineParser.parse(Data(line.utf8)))
        #expect(r.entry.tokens == TokenCounts(output: 7))
    }

    @Test func timestampFastPathMatchesFoundation() {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let cases: [(String, Date)] = [
            ("2026-11-27T18:16:44.790Z", f.date(from: "2026-11-27T18:16:44.790Z")!),
            ("2026-11-27T18:16:44Z", f.date(from: "2026-11-27T18:16:44.000Z")!),
            ("2024-02-29T23:59:59.999Z", f.date(from: "2024-02-29T23:59:59.999Z")!),
            ("1999-12-31T00:00:00.5Z", f.date(from: "1999-12-31T00:00:00.500Z")!),
            ("2026-03-08T07:00:00+02:00", f.date(from: "2026-03-08T05:00:00.000Z")!),
            ("2026-03-08T07:00:00-0530", f.date(from: "2026-03-08T12:30:00.000Z")!),
        ]
        for (s, expected) in cases {
            let fast = UsageLineParser.parseTimestamp(s)
            #expect(fast.map { abs($0.timeIntervalSince(expected)) < 0.001 } == true, "\(s)")
        }
    }

    @Test func rejectsBadTimestamps() {
        #expect(UsageLineParser.parseTimestamp("") == nil)
        #expect(UsageLineParser.parseTimestamp("yesterday") == nil)
        #expect(UsageLineParser.parseTimestamp("2026-13-01T00:00:00Z") == nil)
    }
}

@Suite struct UsageDeduperTests {
    private func entry(_ output: Int, at t: TimeInterval = 0) -> UsageEntry {
        UsageEntry(timestamp: Date(timeIntervalSince1970: 1_800_000_000 + t), model: "m", sessionId: "s",
                   tokens: TokenCounts(input: 1, output: output))
    }

    @Test func streamingRepeatsCollapseToLargest() {
        var d = UsageDeduper()
        let c1 = d.insert(key: "a", entry: entry(1))
        #expect(c1)
        let c2 = d.insert(key: "a", entry: entry(50, at: 1))
        #expect(c2)
        // A smaller, later copy never shrinks the count.
        let c3 = d.insert(key: "a", entry: entry(10, at: 2))
        #expect(!c3)
        #expect(d.count == 1)
        #expect(d.entries.first?.tokens.output == 50)
    }

    @Test func equalTotalLaterCopyWins() {
        var d = UsageDeduper()
        d.insert(key: "a", entry: entry(5, at: 0))
        let c4 = d.insert(key: "a", entry: entry(5, at: 3))
        #expect(c4)
        let c5 = d.insert(key: "a", entry: entry(5, at: 3))
        #expect(!c5, "identical re-insert is not a change")
        #expect(d.entries.first?.timestamp == entry(5, at: 3).timestamp)
    }

    @Test func distinctKeysAreKept() {
        var d = UsageDeduper()
        d.insert(key: "a", entry: entry(1))
        d.insert(key: "b", entry: entry(1))
        #expect(d.count == 2)
    }

    @Test func pruneDropsOldEntries() {
        var d = UsageDeduper()
        d.insert(key: "old", entry: entry(1, at: 0))
        d.insert(key: "new", entry: entry(1, at: 100))
        let c6 = d.prune(before: Date(timeIntervalSince1970: 1_800_000_050))
        #expect(c6)
        #expect(d.count == 1)
        let c7 = d.prune(before: Date(timeIntervalSince1970: 1_800_000_050))
        #expect(!c7)
    }
}
