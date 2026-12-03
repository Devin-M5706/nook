import Foundation
import Testing
@testable import NookCore

/// End-to-end: a real ClaudeMonitor on a temp `~/.claude`, driven by FSEvents.
@Suite(.serialized) @MainActor struct ClaudeMonitorTests {
    private func waitUntil(_ timeout: TimeInterval = 10, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return condition()
    }

    private func writeSession(_ dir: URL, status: String) throws {
        let pid = getpid()
        let now = Int(Date().timeIntervalSince1970 * 1000)
        let json = #"{"pid":\#(pid),"sessionId":"sess-live","cwd":"/Users/test/projects/demo","startedAt":\#(now),"updatedAt":\#(now),"status":"\#(status)","name":"fake-live"}"#
        // Atomic replace, as Claude Code does.
        try Data(json.utf8).write(to: dir.appendingPathComponent("\(pid).json"), options: .atomic)
    }

    private func isoNow(_ offset: TimeInterval = 0) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: Date().addingTimeInterval(offset))
    }

    @Test func unavailableWhenRootMissing() async {
        let monitor = ClaudeMonitor(root: URL(fileURLWithPath: "/nonexistent/nook-test/.claude"))
        monitor.start()
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(!monitor.snapshot.available)
        #expect(monitor.snapshot.usage == nil)
        #expect(monitor.snapshot.sessions.isEmpty)
        monitor.stop()
    }

    @Test func liveUpdatesAndFinishedSession() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let projects = root.appendingPathComponent("projects/-Users-test-projects-demo", isDirectory: true)
        let sessions = root.appendingPathComponent("sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let transcript = projects.appendingPathComponent("s.jsonl")
        try Data((assistantLine(id: "m1", request: "r1", at: isoNow(-60), input: 100, output: 0, cacheCreation: 0, cacheRead: 0) + "\n").utf8)
            .write(to: transcript)
        try writeSession(sessions, status: "busy")

        let monitor = ClaudeMonitor(root: root)
        var changes = 0
        var finished: [ClaudeSession] = []
        monitor.onChange = { _ in changes += 1 }
        monitor.onSessionFinished = { finished.append($0) }
        monitor.start()
        defer { monitor.stop() }

        #expect(await waitUntil { monitor.snapshot.usage != nil && !monitor.snapshot.sessions.isEmpty })
        #expect(monitor.snapshot.available)
        #expect(monitor.snapshot.usage?.today.total == 100)
        #expect(monitor.snapshot.usage?.window != nil)
        #expect(monitor.snapshot.busyCount == 1)
        #expect(finished.isEmpty)

        // Append usage: picked up via FSEvents.
        let h = try FileHandle(forWritingTo: transcript)
        try h.seekToEnd()
        try h.write(contentsOf: Data((assistantLine(id: "m2", request: "r2", at: isoNow(), input: 23, output: 0, cacheCreation: 0, cacheRead: 0) + "\n").utf8))
        try h.close()
        #expect(await waitUntil { monitor.snapshot.usage?.today.total == 123 })

        // Busy -> idle while alive: fires once.
        try writeSession(sessions, status: "idle")
        #expect(await waitUntil { finished.count == 1 })
        #expect(finished.first?.title == "fake-live")
        #expect(monitor.snapshot.busyCount == 0)

        // Nothing changed: refresh doesn't fire onChange.
        let before = changes
        monitor.refresh()
        try? await Task.sleep(nanoseconds: 500_000_000)
        #expect(changes == before)
        #expect(finished.count == 1)
    }
}
