import Foundation
import Testing
@testable import NookCore

private func calendar(_ zone: String) -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: zone)!
    return c
}

private func utc(_ s: String) -> Date { try! Date(s, strategy: .iso8601) }

private func e(_ s: String, _ total: Int = 100, model: String = "claude-opus-5-5") -> UsageEntry {
    UsageEntry(timestamp: utc(s), model: model, sessionId: "sess", tokens: TokenCounts(input: total))
}

@Suite struct UsageAggregatorTests {
    let utcCal = calendar("UTC")

    @Test func emptyInput() {
        let s = UsageAggregator.summarize([], now: utc("2026-11-30T12:34:00Z"), calendar: utcCal)
        #expect(s.today == .zero)
        #expect(s.window == nil)
        #expect(s.byModel.isEmpty)
        #expect(s.hourly.count == 24)
        #expect(s.hourly.allSatisfy { $0.tokens == 0 })
        #expect(s.hourly.last?.start == utc("2026-11-30T12:00:00Z"))
        #expect(s.hourly.first?.start == utc("2026-11-29T13:00:00Z"))
    }

    @Test func todayStartsAtLocalMidnight() {
        let entries = [e("2026-11-29T23:59:59Z", 1), e("2026-11-30T00:00:00Z", 10), e("2026-11-30T09:00:00Z", 100)]
        let s = UsageAggregator.summarize(entries, now: utc("2026-11-30T10:00:00Z"), calendar: utcCal)
        #expect(s.today.total == 110)
        // Same instants in New York: local midnight is 05:00Z, so only the 09:00Z entry is today.
        let ny = UsageAggregator.summarize(entries, now: utc("2026-11-30T10:00:00Z"), calendar: calendar("America/New_York"))
        #expect(ny.today.total == 100)
    }

    @Test func windowStartIsFlooredToTheHour() throws {
        let s = UsageAggregator.summarize([e("2026-11-30T10:47:12Z")], now: utc("2026-11-30T11:00:00Z"), calendar: utcCal)
        let w = try #require(s.window)
        #expect(w.start == utc("2026-11-30T10:00:00Z"))
        #expect(w.end == utc("2026-11-30T15:00:00Z"))
        #expect(w.tokens.total == 100)
    }

    @Test func entryExactlyAtWindowEndStartsNewWindow() throws {
        let entries = [e("2026-11-30T10:10:00Z", 1), e("2026-11-30T14:59:59Z", 10), e("2026-11-30T15:00:00Z", 100)]
        let windows = UsageAggregator.windows(sorted: entries)
        #expect(windows.count == 2)
        #expect(windows[0].tokens.total == 11)
        #expect(windows[1].start == utc("2026-11-30T15:00:00Z"))
        let s = UsageAggregator.summarize(entries, now: utc("2026-11-30T15:30:00Z"), calendar: utcCal)
        #expect(try #require(s.window).tokens.total == 100)
    }

    @Test func windowIsNilAtAndAfterItsEnd() {
        let entries = [e("2026-11-30T10:10:00Z")]
        #expect(UsageAggregator.summarize(entries, now: utc("2026-11-30T14:59:59Z"), calendar: utcCal).window != nil)
        #expect(UsageAggregator.summarize(entries, now: utc("2026-11-30T15:00:00Z"), calendar: utcCal).window == nil)
    }

    @Test func gapOfFiveHoursStartsNewWindowFlooredAgain() throws {
        // 09:59 starts a 09:00-14:00 window. 14:59 is after its end: new window at 14:00.
        let entries = [e("2026-11-30T09:59:00Z", 1), e("2026-11-30T14:59:00Z", 10), e("2026-11-30T15:30:00Z", 100)]
        let windows = UsageAggregator.windows(sorted: entries)
        #expect(windows.map(\.start) == [utc("2026-11-30T09:00:00Z"), utc("2026-11-30T14:00:00Z")])
        let s = UsageAggregator.summarize(entries, now: utc("2026-11-30T16:00:00Z"), calendar: utcCal)
        #expect(try #require(s.window).tokens.total == 110)
    }

    @Test func continuousUseChainsWindows() {
        // One entry every 30 min from 08:15 to 19:45: windows 08-13, 13-18, 18-23.
        var entries: [UsageEntry] = []
        var t = utc("2026-11-30T08:15:00Z")
        while t <= utc("2026-11-30T19:45:00Z") {
            entries.append(UsageEntry(timestamp: t, model: "m", sessionId: "s", tokens: TokenCounts(output: 1)))
            t += 1800
        }
        let windows = UsageAggregator.windows(sorted: entries)
        #expect(windows.map(\.start) == ["08", "13", "18"].map { utc("2026-11-30T\($0):00:00Z") })
        #expect(windows.map(\.tokens.output) == [10, 10, 4])
    }

    @Test func unsortedInputIsHandled() throws {
        let entries = [e("2026-11-30T12:00:00Z", 10), e("2026-11-30T10:30:00Z", 1)]
        let w = try #require(UsageAggregator.summarize(entries, now: utc("2026-11-30T12:30:00Z"), calendar: utcCal).window)
        #expect(w.start == utc("2026-11-30T10:00:00Z"))
        #expect(w.tokens.total == 11)
    }

    @Test func hourlyBucketsAcrossMidnight() {
        let entries = [e("2026-11-29T23:30:00Z", 5), e("2026-11-30T00:10:00Z", 7), e("2026-11-30T01:59:59Z", 9),
                       e("2026-11-29T01:59:59Z", 1000)] // 24h+ ago: outside the buckets
        let s = UsageAggregator.summarize(entries, now: utc("2026-11-30T01:20:00Z"), calendar: utcCal)
        #expect(s.hourly.count == 24)
        #expect(s.hourly.last?.start == utc("2026-11-30T01:00:00Z"))
        #expect(s.hourly[23].tokens == 9)
        #expect(s.hourly[22].tokens == 7)
        #expect(s.hourly[21].tokens == 5)
        #expect(s.hourly.map(\.tokens).reduce(0, +) == 21)
        #expect(s.today.total == 16)
    }

    @Test func hourlyBucketsAreContiguous() {
        let s = UsageAggregator.summarize([], now: utc("2026-11-30T05:00:00Z"), calendar: calendar("Asia/Kolkata"))
        for (a, b) in zip(s.hourly, s.hourly.dropFirst()) { #expect(b.start.timeIntervalSince(a.start) == 3600) }
        // Kolkata is UTC+5:30, so local hours start at :30 UTC.
        #expect(s.hourly.last?.start == utc("2026-11-30T04:30:00Z"))
    }

    @Test func fallBackDayHas25HoursAndTwoOneAMBuckets() {
        // New York, 2026-11-01: 01:00-02:00 happens twice (EDT then EST).
        let ny = calendar("America/New_York")
        let now = utc("2026-11-01T23:30:00Z") // 18:30 EST
        let entries = [e("2026-11-01T04:00:00Z", 1),  // 00:00 EDT, local midnight
                       e("2026-11-01T05:30:00Z", 2),  // 01:30 EDT
                       e("2026-11-01T06:30:00Z", 4),  // 01:30 EST
                       e("2026-11-01T03:59:00Z", 1000)] // 23:59 the day before
        let s = UsageAggregator.summarize(entries, now: now, calendar: ny)
        #expect(s.today.total == 7)
        #expect(s.hourly.count == 24)
        let labels = s.hourly.map { ny.component(.hour, from: $0.start) }
        #expect(labels.filter { $0 == 1 }.count == 2)
        let ones = s.hourly.filter { ny.component(.hour, from: $0.start) == 1 }.map(\.tokens)
        #expect(ones == [2, 4])
    }

    @Test func springForwardDayIsSafe() {
        // New York, 2026-03-08: 02:00-03:00 doesn't exist.
        let ny = calendar("America/New_York")
        let now = utc("2026-03-08T08:15:00Z") // 04:15 EDT
        let entries = [e("2026-03-08T05:00:00Z", 1), // 00:00 EST
                       e("2026-03-08T07:30:00Z", 2)] // 03:30 EDT
        let s = UsageAggregator.summarize(entries, now: now, calendar: ny)
        #expect(s.today.total == 3)
        #expect(s.hourly.last?.start == utc("2026-03-08T08:00:00Z"))
        #expect(!s.hourly.map { ny.component(.hour, from: $0.start) }.suffix(5).contains(2))
        #expect(s.hourly[22].tokens == 2)
    }

    @Test func byModelIsTodayOnlySortedByTotal() {
        let entries = [e("2026-11-30T01:00:00Z", 10, model: "claude-haiku-4-5"),
                       e("2026-11-30T02:00:00Z", 300, model: "claude-opus-5-5"),
                       e("2026-11-30T03:00:00Z", 50, model: "claude-sonnet-4-5"),
                       e("2026-11-30T04:00:00Z", 60, model: "claude-sonnet-4-5"),
                       e("2026-11-29T04:00:00Z", 9999, model: "claude-old-1")]
        let s = UsageAggregator.summarize(entries, now: utc("2026-11-30T05:00:00Z"), calendar: utcCal)
        #expect(s.byModel.map(\.model) == ["claude-opus-5-5", "claude-sonnet-4-5", "claude-haiku-4-5"])
        #expect(s.byModel.map(\.tokens.total) == [300, 110, 10])
        #expect(s.byModel.map(\.tokens.total).reduce(0, +) == s.today.total)
    }

    @Test func nextBoundaryIsTheEarlierOfNextHourAndWindowEnd() {
        let now = utc("2026-11-30T12:20:00Z")
        #expect(UsageAggregator.nextBoundary(after: now, summary: nil, calendar: utcCal) == utc("2026-11-30T13:00:00Z"))
        var s = UsageSummary.empty
        s.window = UsageWindow(start: utc("2026-11-30T08:00:00Z"), end: utc("2026-11-30T12:40:00Z"), tokens: .zero)
        #expect(UsageAggregator.nextBoundary(after: now, summary: s, calendar: utcCal) == utc("2026-11-30T12:40:00Z"))
    }
}
