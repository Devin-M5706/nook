import Foundation

// Reads Claude Code's local state; never talks to the network.
//
//   ~/.claude/projects/**/*.jsonl  -> UsageScanner (incremental) -> UsageAggregator
//   ~/.claude/sessions/<pid>.json  -> SessionReader (+ SessionTransitionTracker)
//
// All file work happens on one serial background queue (ClaudeMonitorEngine); results
// arrive here on the main actor and `onChange` fires only when the snapshot differs.
// See ClaudeMonitorEngine for what triggers a re-read.

@MainActor
public final class ClaudeMonitor {
    public private(set) var snapshot: ClaudeSnapshot = .empty
    /// Fires on the main actor whenever `snapshot` changes.
    public var onChange: ((ClaudeSnapshot) -> Void)?
    /// Fires when a session goes from busy to idle (it finished and is waiting for you).
    public var onSessionFinished: ((ClaudeSession) -> Void)?

    /// `~/.claude`, or `$CLAUDE_CONFIG_DIR` when set.
    public nonisolated static var defaultRoot: URL {
        if let dir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true)
    }

    public private(set) var root: URL
    private var engine: ClaudeMonitorEngine?
    /// Bumped per start so a stopped engine's late deliveries are dropped.
    private var generation = 0

    public init(root: URL = ClaudeMonitor.defaultRoot) {
        self.root = root
    }

    public func start() {
        guard engine == nil else { return }
        generation += 1
        let gen = generation
        let engine = ClaudeMonitorEngine(root: root) { [weak self] update in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == gen else { return }
                    self.apply(update)
                }
            }
        }
        self.engine = engine
        engine.start()
    }

    public func stop() {
        generation += 1
        engine?.stop()
        engine = nil
    }

    /// Watch a different folder (e.g. after the user grants access to it).
    public func restart(root: URL) {
        stop()
        self.root = root
        start()
    }

    /// Force a re-read now.
    public func refresh() {
        engine?.refresh()
    }

    /// First and latest usage scan costs (diagnostics; blocks briefly on the scan queue).
    var scanStats: (first: UsageScanner.Stats?, last: UsageScanner.Stats?) {
        engine?.sync { ($0.firstScanStats, $0.lastScanStats) } ?? (nil, nil)
    }

    private func apply(_ update: ClaudeMonitorEngine.Update) {
        var next = snapshot
        next.available = update.available
        if let sessions = update.sessions { next.sessions = sessions }
        if !update.available {
            next.sessions = []
            next.usage = nil
        } else if let usage = update.usage {
            next.usage = usage
        }
        if next != snapshot {
            snapshot = next
            onChange?(next)
        }
        for session in update.finished { onSessionFinished?(session) }
    }
}
