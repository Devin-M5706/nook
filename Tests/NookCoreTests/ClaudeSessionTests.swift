import Foundation
import Testing
@testable import NookCore

private func session(_ pid: Int32, busy: Bool, updated: TimeInterval = 0, name: String? = nil) -> ClaudeSession {
    ClaudeSession(pid: pid, sessionId: "sess-\(pid)", name: name, cwd: "/Users/test/projects/demo", isBusy: busy,
                  startedAt: Date(timeIntervalSince1970: 1_800_000_000),
                  updatedAt: Date(timeIntervalSince1970: 1_800_000_000 + updated))
}

@Suite struct ClaudeSessionReaderTests {
    private var sessionsDir: URL { get throws { try claudeFixtureRoot().appendingPathComponent("sessions") } }

    @Test func readsLiveSessionsAndSkipsDeadAndKeyFiles() throws {
        let alive: Set<Int32> = [11111, 22222, 44444]
        let sessions = SessionReader.read(directory: try sessionsDir) { alive.contains($0) }
        #expect(sessions.map(\.pid) == [11111, 22222])
        let busy = sessions[0]
        #expect(busy.isBusy)
        #expect(busy.title == "fake-busy-session")
        #expect(busy.sessionId == "sess-demo-1")
        #expect(busy.startedAt == Date(timeIntervalSince1970: 1_764_496_800))
        #expect(busy.updatedAt == Date(timeIntervalSince1970: 1_764_500_400))
        let idle = sessions[1]
        #expect(!idle.isBusy)
        #expect(idle.name == nil)
        #expect(idle.title == "other")
    }

    @Test func parseToleratesOddFields() throws {
        let odd = #"{"pid":"not-a-number","sessionId":"s","cwd":"/Users/test/projects/demo","startedAt":1,"status":"busy","name":"   "}"#
        let s = try #require(SessionReader.parse(Data(odd.utf8), fallbackPid: 42))
        #expect(s.pid == 42)
        #expect(s.name == nil)
        #expect(s.isBusy)
        #expect(SessionReader.parse(Data("not json".utf8), fallbackPid: 1) == nil)
        #expect(SessionReader.parse(Data(#"{"status":"busy"}"#.utf8)) == nil, "no pid anywhere")
    }

    @Test func sortsBusyFirstThenMostRecent() {
        let sorted = SessionReader.sorted([session(1, busy: false, updated: 50), session(2, busy: true, updated: 10),
                                           session(3, busy: false, updated: 90), session(4, busy: true, updated: 20)])
        #expect(sorted.map(\.pid) == [4, 2, 3, 1])
    }

    @Test func ownProcessIsAliveAndBogusPidIsNot() {
        #expect(SessionReader.processIsAlive(getpid()))
        #expect(!SessionReader.processIsAlive(0))
        #expect(!SessionReader.processIsAlive(-5))
        #expect(!SessionReader.processIsAlive(999_999))  // above macOS's pid range
    }

    @Test func missingDirectoryIsEmpty() {
        #expect(SessionReader.read(directory: URL(fileURLWithPath: "/nonexistent/nook-test/sessions")).isEmpty)
    }
}

@Suite struct SessionTransitionTrackerTests {
    let allAlive: (Int32) -> Bool = { _ in true }

    @Test func busyToIdleFires() {
        var t = SessionTransitionTracker()
        #expect(t.update([session(1, busy: true)], isAlive: allAlive).isEmpty)
        let fired = t.update([session(1, busy: false)], isAlive: allAlive)
        #expect(fired.map(\.pid) == [1])
        // Only once.
        #expect(t.update([session(1, busy: false)], isAlive: allAlive).isEmpty)
    }

    @Test func idleAtStartNeverFires() {
        var t = SessionTransitionTracker()
        #expect(t.update([session(1, busy: false)], isAlive: allAlive).isEmpty)
        #expect(t.update([session(1, busy: false)], isAlive: allAlive).isEmpty)
    }

    @Test func exitingIsNotFinishing() {
        var t = SessionTransitionTracker()
        t.update([session(1, busy: true)], isAlive: allAlive)
        // Process gone: the session disappears from the list.
        #expect(t.update([], isAlive: { _ in false }).isEmpty)
        #expect(t.busyPids.isEmpty)
        // A recycled pid showing up idle later must not fire either.
        #expect(t.update([session(1, busy: false)], isAlive: allAlive).isEmpty)
    }

    @Test func briefDisappearanceStillFires() {
        var t = SessionTransitionTracker()
        t.update([session(1, busy: true)], isAlive: allAlive)
        // File unreadable for one read (mid-write) while the process lives on.
        #expect(t.update([], isAlive: allAlive).isEmpty)
        #expect(t.update([session(1, busy: false)], isAlive: allAlive).map(\.pid) == [1])
    }

    @Test func multipleSessionsIndependent() {
        var t = SessionTransitionTracker()
        t.update([session(1, busy: true), session(2, busy: true), session(3, busy: false)], isAlive: allAlive)
        let fired = t.update([session(1, busy: false), session(2, busy: true), session(3, busy: false)], isAlive: allAlive)
        #expect(fired.map(\.pid) == [1])
        #expect(t.update([session(1, busy: false), session(2, busy: false)], isAlive: allAlive).map(\.pid) == [2])
    }
}
