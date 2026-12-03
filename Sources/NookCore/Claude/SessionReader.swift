import Darwin
import Foundation

/// Reads `~/.claude/sessions/<pid>.json`, one file per running Claude Code process.
///
/// Privacy: only `*.json` files are opened. The same folder holds `*.key` files with auth
/// material; nothing here ever opens, stats or lists them beyond skipping the name. Only
/// the fields below are decoded.
enum SessionReader {
    private struct Raw: Decodable {
        var pid: Int32?
        var sessionId: String?
        var cwd: String?
        var startedAt: Double?
        var updatedAt: Double?
        var status: String?
        var name: String?

        enum CodingKeys: String, CodingKey { case pid, sessionId, cwd, startedAt, updatedAt, status, name }

        // Field by field, so one odd-typed field doesn't discard the whole session.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            pid = try? c.decodeIfPresent(Int32.self, forKey: .pid)
            sessionId = try? c.decodeIfPresent(String.self, forKey: .sessionId)
            cwd = try? c.decodeIfPresent(String.self, forKey: .cwd)
            startedAt = try? c.decodeIfPresent(Double.self, forKey: .startedAt)
            updatedAt = try? c.decodeIfPresent(Double.self, forKey: .updatedAt)
            status = try? c.decodeIfPresent(String.self, forKey: .status)
            name = try? c.decodeIfPresent(String.self, forKey: .name)
        }
    }

    /// Parses one session file. `fallbackPid` comes from the file name.
    static func parse(_ data: Data, fallbackPid: Int32? = nil) -> ClaudeSession? {
        guard let raw = try? JSONDecoder().decode(Raw.self, from: data),
              let pid = raw.pid ?? fallbackPid, pid > 0 else { return nil }
        let started = Date(timeIntervalSince1970: (raw.startedAt ?? 0) / 1000)
        let updated = raw.updatedAt.map { Date(timeIntervalSince1970: $0 / 1000) } ?? started
        let name = raw.name.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        return ClaudeSession(pid: pid, sessionId: raw.sessionId ?? "", name: name, cwd: raw.cwd ?? "",
                             isBusy: raw.status == "busy", startedAt: started, updatedAt: updated)
    }

    /// Live sessions in `directory`, sorted for display. Files for dead processes are
    /// stale leftovers and ignored.
    static func read(directory: URL, isAlive: (Int32) -> Bool = processIsAlive) -> [ClaudeSession] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
        var out: [ClaudeSession] = []
        for name in names where name.hasSuffix(".json") {
            let fallback = Int32(name.dropLast(5))
            let url = directory.appendingPathComponent(name, isDirectory: false)
            guard let data = try? Data(contentsOf: url),
                  let session = parse(data, fallbackPid: fallback),
                  isAlive(session.pid) else { continue }
            out.append(session)
        }
        return sorted(out)
    }

    /// Busy first, then most recently updated; pid breaks ties so order is stable.
    static func sorted(_ sessions: [ClaudeSession]) -> [ClaudeSession] {
        sessions.sorted {
            if $0.isBusy != $1.isBusy { return $0.isBusy }
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            return $0.pid < $1.pid
        }
    }

    /// `kill(pid, 0)`: 0 or EPERM means the process exists; ESRCH means it's gone.
    static func processIsAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 { return true }
        return errno != ESRCH
    }

}

/// Detects busy -> idle transitions across successive reads.
///
/// Remembers every pid it has seen busy until that pid is seen idle (fires) or its process
/// is gone (doesn't fire: exiting isn't finishing). Remembering across reads, rather than
/// diffing against only the previous read, means a session file that was briefly
/// unreadable mid-write still fires when it reappears idle.
struct SessionTransitionTracker {
    private(set) var busyPids: Set<Int32> = []

    /// Returns the sessions in `current` that we saw busy before and that are now idle.
    /// Sessions idle the first time we see them never fire.
    @discardableResult
    mutating func update(_ current: [ClaudeSession], isAlive: (Int32) -> Bool = SessionReader.processIsAlive) -> [ClaudeSession] {
        let finished = current.filter { !$0.isBusy && busyPids.contains($0.pid) }
        let listed = Set(current.map(\.pid))
        // Drop finished pids, and pids whose process exited (not listed and not alive).
        busyPids = busyPids.filter { pid in
            if finished.contains(where: { $0.pid == pid }) { return false }
            return listed.contains(pid) || isAlive(pid)
        }
        busyPids.formUnion(current.filter(\.isBusy).map(\.pid))
        return finished
    }
}
