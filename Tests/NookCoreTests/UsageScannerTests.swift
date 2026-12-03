import Foundation
import Testing
@testable import NookCore

/// The synthetic `Fixtures/claude` tree.
func claudeFixtureRoot() throws -> URL {
    try #require(Bundle.module.url(forResource: "claude", withExtension: nil, subdirectory: "Fixtures"))
}

/// A fresh temp dir, removed by the caller via `defer`.
func makeTempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("nook-claude-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private let fixtureNow = try! Date("2026-11-30T12:00:00Z", strategy: .iso8601)

private func append(_ text: String, to url: URL) throws {
    let h = try FileHandle(forWritingTo: url)
    defer { try? h.close() }
    try h.seekToEnd()
    try h.write(contentsOf: Data(text.utf8))
}

@Suite struct UsageScannerTests {
    @Test func scansFixtureRecursivelyWithDedupe() throws {
        let scanner = UsageScanner(projectsDirectory: try claudeFixtureRoot().appendingPathComponent("projects"))
        let (changed, stats) = scanner.scan(now: fixtureNow)
        #expect(changed)
        #expect(stats.filesSeen == 2)
        // msg_fake_01 streamed three times (max 1160), msg_fake_02 225, subagent 10.
        // Synthetic and usage-less lines are skipped.
        let entries = scanner.entries
        #expect(entries.count == 3)
        #expect(entries.map(\.tokens.total).reduce(0, +) == 1395)
        #expect(Set(entries.map(\.model)) == ["claude-opus-5-5", "claude-sonnet-4-5", "claude-haiku-4-5"])

        let again = scanner.scan(now: fixtureNow)
        #expect(!again.changed)
        #expect(again.stats.bytesRead == 0)
    }

    @Test func fixtureSummary() throws {
        let scanner = UsageScanner(projectsDirectory: try claudeFixtureRoot().appendingPathComponent("projects"))
        scanner.scan(now: fixtureNow)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let s = UsageAggregator.summarize(scanner.entries, now: fixtureNow, calendar: cal)
        #expect(s.today.total == 1395)
        #expect(s.byModel.first?.displayName == "Opus 5.5")
        #expect(s.window?.start == (try Date("2026-11-30T10:00:00Z", strategy: .iso8601)))
        #expect(s.window?.tokens.total == 1395)
    }

    @Test func readsOnlyAppendedCompleteLines() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("p/s.jsonl")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let first = assistantLine(id: "m1", request: "r1", at: "2026-11-30T11:00:00Z", output: 10) + "\n"
        try Data(first.utf8).write(to: file)

        let scanner = UsageScanner(projectsDirectory: dir)
        scanner.scan(now: fixtureNow)
        #expect(scanner.entries.count == 1)

        // Half a line: tentatively unparseable, kept as partial.
        let second = assistantLine(id: "m2", request: "r2", at: "2026-11-30T11:01:00Z", output: 20)
        let cut = second.index(second.startIndex, offsetBy: second.count / 2)
        try append(String(second[..<cut]), to: file)
        let r1 = scanner.scan(now: fixtureNow)
        #expect(!r1.changed)
        #expect(r1.stats.bytesRead == String(second[..<cut]).utf8.count)
        #expect(scanner.entries.count == 1)

        // The rest arrives without its newline: complete JSON, counted once.
        try append(String(second[cut...]), to: file)
        #expect(scanner.scan(now: fixtureNow).changed)
        #expect(scanner.entries.count == 2)

        // Newline arrives: same line, no double count.
        try append("\n", to: file)
        let r3 = scanner.scan(now: fixtureNow)
        #expect(!r3.changed)
        #expect(r3.stats.bytesRead == 1)
        #expect(scanner.entries.map(\.tokens.output).sorted() == [10, 20])
    }

    @Test func streamingRepeatAcrossScansKeepsMax() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("s.jsonl")
        try Data((assistantLine(id: "m", request: "r", at: "2026-11-30T11:00:00Z", output: 1) + "\n").utf8).write(to: file)
        let scanner = UsageScanner(projectsDirectory: dir)
        scanner.scan(now: fixtureNow)
        try append(assistantLine(id: "m", request: "r", at: "2026-11-30T11:00:01Z", output: 99) + "\n", to: file)
        scanner.scan(now: fixtureNow)
        #expect(scanner.entries.count == 1)
        #expect(scanner.entries.first?.tokens.output == 99)
    }

    @Test func truncationAndReplacementRescan() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("s.jsonl")
        let lines = (1...3).map { assistantLine(id: "m\($0)", request: "r", at: "2026-11-30T11:0\($0):00Z") + "\n" }.joined()
        try Data(lines.utf8).write(to: file)
        let scanner = UsageScanner(projectsDirectory: dir)
        scanner.scan(now: fixtureNow)
        #expect(scanner.entries.count == 3)

        // Truncated in place to something shorter: rescan from 0 picks up the new line.
        let shorter = assistantLine(id: "m9", request: "r", at: "2026-11-30T11:09:00Z") + "\n"
        let h = try FileHandle(forWritingTo: file)
        try h.truncate(atOffset: 0)
        try h.write(contentsOf: Data(shorter.utf8))
        try h.close()
        #expect(scanner.scan(now: fixtureNow).changed)
        #expect(scanner.entries.contains { $0.timestamp == (try! Date("2026-11-30T11:09:00Z", strategy: .iso8601)) })

        // Replaced by a new file (new inode) that's longer: rescan from 0, not from the old offset.
        let replacement = dir.appendingPathComponent("tmp")
        let longer = (10...14).map { assistantLine(id: "n\($0)", request: "r", at: "2026-11-30T11:\($0):00Z") + "\n" }.joined()
        try Data(longer.utf8).write(to: replacement)
        _ = try FileManager.default.replaceItemAt(file, withItemAt: replacement)
        scanner.scan(now: fixtureNow)
        #expect(scanner.entries.filter { $0.timestamp >= (try! Date("2026-11-30T11:10:00Z", strategy: .iso8601)) }.count == 5)
    }

    @Test func oldFilesAreSkippedButAppendsAreRead() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("old.jsonl")
        try Data((assistantLine(id: "m", request: "r", at: "2026-11-30T11:00:00Z") + "\n").utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: fixtureNow.addingTimeInterval(-9 * 86_400)], ofItemAtPath: file.path)

        let scanner = UsageScanner(projectsDirectory: dir)
        let first = scanner.scan(now: fixtureNow)
        #expect(first.stats.bytesRead == 0)
        #expect(scanner.entries.isEmpty)
        #expect(scanner.trackedFileCount == 1)

        let appended = assistantLine(id: "m2", request: "r", at: "2026-11-30T11:30:00Z") + "\n"
        try append(appended, to: file)
        let second = scanner.scan(now: fixtureNow)
        #expect(second.stats.bytesRead == appended.utf8.count)
        #expect(scanner.entries.count == 1)
    }

    @Test func entriesOlderThanRetentionAreDropped() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("s.jsonl")
        let text = [assistantLine(id: "old", request: "r", at: "2026-11-20T11:00:00Z"),
                    assistantLine(id: "new", request: "r", at: "2026-11-29T11:00:00Z")].joined(separator: "\n") + "\n"
        try Data(text.utf8).write(to: file)
        let scanner = UsageScanner(projectsDirectory: dir)
        scanner.scan(now: fixtureNow)
        #expect(scanner.entries.count == 1)
        // Time passes: the remaining one ages out too.
        #expect(scanner.scan(now: fixtureNow.addingTimeInterval(8 * 86_400)).changed)
        #expect(scanner.entries.isEmpty)
    }

    @Test func smallChunksGiveSameResult() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let src = try claudeFixtureRoot().appendingPathComponent("projects")
        try FileManager.default.copyItem(at: src, to: dir.appendingPathComponent("projects"))
        let scanner = UsageScanner(projectsDirectory: dir.appendingPathComponent("projects"), chunkSize: 7)
        scanner.scan(now: fixtureNow)
        #expect(scanner.entries.map(\.tokens.total).reduce(0, +) == 1395)
    }

    @Test func deletedFilesAreForgotten() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("s.jsonl")
        try Data((assistantLine(id: "m", request: "r", at: "2026-11-30T11:00:00Z") + "\n").utf8).write(to: file)
        let scanner = UsageScanner(projectsDirectory: dir)
        scanner.scan(now: fixtureNow)
        try FileManager.default.removeItem(at: file)
        scanner.scan(now: fixtureNow)
        #expect(scanner.trackedFileCount == 0)
    }

    @Test func missingDirectoryIsEmpty() {
        let scanner = UsageScanner(projectsDirectory: URL(fileURLWithPath: "/nonexistent/nook-test/projects"))
        let r = scanner.scan(now: fixtureNow)
        #expect(!r.changed)
        #expect(scanner.entries.isEmpty)
    }
}
