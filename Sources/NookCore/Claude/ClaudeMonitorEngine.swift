import Foundation
import os

/// The background half of `ClaudeMonitor`. Every stored property is touched only on
/// `queue` (hence `@unchecked Sendable`); results leave through `deliver`.
///
/// Triggers:
///   - FSEvents (file-level, ~1 s latency) on `projects/` and `sessions/`, or on the root
///     when either is missing so their creation is noticed. Events only mark which side
///     is dirty; rescans are coalesced to at most one per `minScanInterval`.
///   - While any session is busy, sessions are re-read every `busyPollInterval`: a
///     status flip is a small rewrite and we don't want to depend on its event alone.
///     Nothing busy: no polling.
///   - A single one-shot at the next hour boundary or window end re-aggregates from
///     memory (no disk), so the hourly chart, "today" and the window roll over on time
///     even when Claude is idle.
final class ClaudeMonitorEngine: @unchecked Sendable {
    struct Update: Sendable {
        var available: Bool
        var sessions: [ClaudeSession]?
        var usage: UsageSummary?
        var finished: [ClaudeSession] = []
    }

    let root: URL
    var minScanInterval: TimeInterval = 2
    var busyPollInterval: TimeInterval = 3
    var eventLatency: TimeInterval = 1
    var calendar: Calendar = .current

    private let deliver: @Sendable (Update) -> Void
    private let queue = DispatchQueue(label: "io.github.devin-m5706.nook.claude", qos: .utility)
    private let log = Logger(subsystem: "io.github.devin-m5706.nook", category: "claude")

    private var running = false
    /// Bumped by start/stop so delayed work from an earlier run does nothing.
    private var generation = 0
    private var available = false
    private var stream: FileEventStream?
    private var scanner: UsageScanner
    private var tracker = SessionTransitionTracker()
    private var sessions: [ClaudeSession]?
    private var summary: UsageSummary?

    private var projectsDirty = false
    private var sessionsDirty = false
    private var lastScan: DispatchTime?
    private var scanScheduled = false
    private var pollScheduled = false
    private var boundaryWork: DispatchWorkItem?

    /// First full usage scan's cost, for diagnostics.
    private(set) var firstScanStats: UsageScanner.Stats?
    private(set) var lastScanStats: UsageScanner.Stats?

    private var projectsPath: String { canonicalPath(root.appendingPathComponent("projects").path) }
    private var sessionsPath: String { canonicalPath(root.appendingPathComponent("sessions").path) }

    init(root: URL, deliver: @escaping @Sendable (Update) -> Void) {
        self.root = root
        self.deliver = deliver
        self.scanner = UsageScanner(projectsDirectory: root.appendingPathComponent("projects", isDirectory: true))
    }

    func start() {
        queue.async { [self] in
            guard !running else { return }
            running = true
            generation += 1
            begin()
        }
    }

    func stop() {
        queue.async { [self] in
            running = false
            generation += 1
            stream?.invalidate()
            stream = nil
            boundaryWork?.cancel()
            boundaryWork = nil
            scanScheduled = false
            pollScheduled = false
        }
    }

    /// Re-read everything now, skipping the coalescing delay. Also re-checks whether the
    /// root exists.
    func refresh() {
        queue.async { [self] in
            guard running else { return }
            if !available || stream == nil {
                begin()
                return
            }
            projectsDirty = true
            sessionsDirty = true
            performScan()
        }
    }

    /// Runs `body` on the engine queue and waits. Tests and diagnostics only.
    func sync<T>(_ body: (ClaudeMonitorEngine) -> T) -> T { queue.sync { body(self) } }

    // MARK: Setup

    private func begin() {
        var isDir: ObjCBool = false
        available = FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir) && isDir.boolValue
        guard available else {
            log.info("Claude Code folder not found; not watching")
            stream?.invalidate()
            stream = nil
            deliver(Update(available: false, sessions: [], usage: nil))
            return
        }
        startStream()
        projectsDirty = true
        sessionsDirty = true
        performScan()
    }

    private func startStream() {
        stream?.invalidate()
        let fm = FileManager.default
        var paths: [String] = []
        for p in [projectsPath, sessionsPath] where fm.fileExists(atPath: p) { paths.append(p) }
        if paths.count < 2 { paths.append(canonicalPath(root.path)) }
        stream = FileEventStream(paths: paths, latency: eventLatency, queue: queue) { [weak self] changed, rescan in
            self?.handleEvents(changed, mustRescan: rescan)
        }
        if stream == nil { log.error("Could not start FSEvents stream") }
    }

    private func handleEvents(_ paths: [String], mustRescan: Bool) {
        guard running else { return }
        let projects = projectsPath, sessionsDir = sessionsPath
        var sawDirectoryChange = false
        for p in paths {
            if p.hasPrefix(sessionsDir + "/") {
                if p.hasSuffix(".json") { sessionsDirty = true }
            } else if p.hasPrefix(projects + "/") {
                // Transcripts, or folders appearing/vanishing. A no-op scan costs one stat
                // per transcript, so err toward scanning.
                projectsDirty = true
            } else if p == projects || p == sessionsDir {
                sawDirectoryChange = true
            }
        }
        if mustRescan || sawDirectoryChange {
            projectsDirty = true
            sessionsDirty = true
            // A watched folder appeared or vanished: re-point the stream.
            if sawDirectoryChange { startStream() }
        }
        if projectsDirty || sessionsDirty { scheduleScan() }
    }

    // MARK: Scanning

    private func scheduleScan() {
        guard !scanScheduled else { return }
        let wait: TimeInterval
        if let last = lastScan {
            wait = minScanInterval - Double(DispatchTime.now().uptimeNanoseconds - last.uptimeNanoseconds) / 1e9
        } else {
            wait = 0
        }
        if wait <= 0 {
            performScan()
            return
        }
        scanScheduled = true
        let gen = generation
        queue.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.generation == gen, self.running else { return }
            self.scanScheduled = false
            self.performScan()
        }
    }

    private func performScan() {
        guard running, available else { return }
        lastScan = .now()
        if sessionsDirty {
            sessionsDirty = false
            readSessions()
        }
        if projectsDirty {
            projectsDirty = false
            let (changed, stats) = scanner.scan(now: Date())
            lastScanStats = stats
            if firstScanStats == nil {
                firstScanStats = stats
                log.info("First usage scan: \(stats.filesRead, privacy: .public)/\(stats.filesSeen, privacy: .public) files, \(stats.bytesRead, privacy: .public) bytes, \(stats.entries, privacy: .public) entries in \(stats.duration, format: .fixed(precision: 3), privacy: .public)s")
            }
            if changed || summary == nil { reaggregate() }
        }
    }

    private func readSessions() {
        let dir = root.appendingPathComponent("sessions", isDirectory: true)
        let current = SessionReader.read(directory: dir)
        let finished = tracker.update(current)
        let changed = current != sessions
        sessions = current
        if changed || !finished.isEmpty {
            deliver(Update(available: true, sessions: current, usage: summary, finished: finished))
        }
        schedulePollIfBusy()
    }

    private func schedulePollIfBusy() {
        guard running, !pollScheduled, sessions?.contains(where: \.isBusy) == true else { return }
        pollScheduled = true
        let gen = generation
        queue.asyncAfter(deadline: .now() + busyPollInterval) { [weak self] in
            guard let self, self.generation == gen, self.running else { return }
            self.pollScheduled = false
            self.readSessions()
        }
    }

    private func reaggregate() {
        let now = Date()
        let new = UsageAggregator.summarize(scanner.entries, now: now, calendar: calendar)
        if new != summary {
            summary = new
            deliver(Update(available: true, sessions: sessions, usage: new))
        }
        scheduleBoundary(now: now)
    }

    private func scheduleBoundary(now: Date) {
        boundaryWork?.cancel()
        let next = UsageAggregator.nextBoundary(after: now, summary: summary, calendar: calendar)
        let gen = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == gen, self.running else { return }
            self.reaggregate()
        }
        boundaryWork = work
        // Wall-clock deadline so it still fires on time after the Mac sleeps. A little
        // slack past the boundary keeps the recompute on the right side of it.
        let delay = max(0, next.timeIntervalSince(now)) + 0.5
        queue.asyncAfter(wallDeadline: .now() + delay, execute: work)
    }
}
