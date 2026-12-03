import Foundation

/// The Timer page's state machine. A value type driven by wall-clock dates passed in, so
/// it survives sleep (a countdown whose end passed while asleep finishes on the next tick)
/// and relaunch (it's Codable). No timers or AppKit in here: `TimerModel` ticks it.
///
/// One kind is selected at a time. Countdown and pomodoro count down from `duration`;
/// the stopwatch counts up and never finishes.
public struct TimerEngine: Codable, Equatable, Sendable {
    public private(set) var kind: TimerKind
    public var config: PomodoroConfig
    /// Pomodoro: the current phase.
    public private(set) var phase: PomodoroPhase
    /// Pomodoro: focus sessions finished in the current cycle (resets after a long break).
    public private(set) var completedFocus: Int
    /// Countdown and pomodoro: the length being counted down. Stopwatch: unused.
    public private(set) var duration: TimeInterval
    /// The countdown length chosen last, restored when switching back to countdown.
    public private(set) var countdownLength: TimeInterval
    /// When the current run started; nil while paused or stopped.
    public private(set) var startedAt: Date?
    /// Time counted before the current run (from earlier runs before a pause).
    public private(set) var accumulated: TimeInterval
    /// Stopwatch: elapsed time at each lap, oldest first.
    public private(set) var laps: [TimeInterval]

    public init(kind: TimerKind = .pomodoro, config: PomodoroConfig = .init(),
                countdownLength: TimeInterval = 10 * 60) {
        self.kind = kind
        self.config = config
        self.phase = .focus
        self.completedFocus = 0
        self.countdownLength = countdownLength
        self.duration = 0
        self.startedAt = nil
        self.accumulated = 0
        self.laps = []
        self.duration = fullLength
    }

    // MARK: Readings

    public var isRunning: Bool { startedAt != nil }

    /// Started at least once since the last reset (running or paused part-way).
    public var hasStarted: Bool { isRunning || accumulated > 0 }

    public func elapsed(at now: Date) -> TimeInterval {
        accumulated + (startedAt.map { now.timeIntervalSince($0) } ?? 0)
    }

    /// Countdown/pomodoro: time left, never negative. Stopwatch: nil.
    public func remaining(at now: Date) -> TimeInterval? {
        guard countsDown else { return nil }
        return max(0, duration - elapsed(at: now))
    }

    /// 0...1 through the current countdown/phase. Stopwatch: nil.
    public func progress(at now: Date) -> Double? {
        guard countsDown else { return nil }
        guard duration > 0 else { return 0 }
        return min(1, max(0, elapsed(at: now) / duration))
    }

    // MARK: Actions

    /// Switch modes. Stops and resets the current run. Selecting the current kind does
    /// nothing. Pomodoro starts a fresh cycle; the stopwatch's laps are cleared.
    public mutating func select(_ kind: TimerKind) {
        guard kind != self.kind else { return }
        self.kind = kind
        if kind == .pomodoro {
            phase = .focus
            completedFocus = 0
        }
        reset()
    }

    /// Countdown: set the length (also remembered as `countdownLength`), at least 1 s.
    /// Resets the run. Ignored for other kinds.
    public mutating func setDuration(_ seconds: TimeInterval) {
        guard kind == .countdown else { return }
        countdownLength = max(1, seconds)
        reset()
    }

    /// Does nothing if already running. A countdown or phase already at zero starts again
    /// from its full length.
    public mutating func start(now: Date) {
        guard !isRunning else { return }
        if countsDown, (remaining(at: now) ?? 0) <= 0 { accumulated = 0 }
        startedAt = now
    }

    public mutating func pause(now: Date) {
        guard isRunning else { return }
        accumulated = elapsed(at: now)
        startedAt = nil
    }

    /// Back to the start of the current countdown/phase (stopwatch: zero, laps cleared).
    /// Pomodoro keeps its phase and cycle count, and picks up config changes.
    public mutating func reset() {
        startedAt = nil
        accumulated = 0
        laps = []
        duration = fullLength
    }

    /// Pomodoro: back to the first focus session of a new cycle.
    public mutating func resetCycle() {
        guard kind == .pomodoro else { return }
        phase = .focus
        completedFocus = 0
        reset()
    }

    /// Countdown/pomodoro: add (or with a negative value, remove) time from this run.
    /// Works running or paused, and never ends the run by itself: at least one second
    /// is always left. `now` is only read while running.
    public mutating func add(seconds: TimeInterval, now: Date = Date()) {
        guard countsDown else { return }
        duration = max(elapsed(at: now) + 1, duration + seconds)
    }

    /// Pomodoro: end the current phase now and move to the next, without ringing. A
    /// skipped focus session counts as completed, so skipping still moves the cycle toward
    /// its long break. The next phase is stopped unless `config.autoStartNext`.
    public mutating func skipPhase(now: Date) {
        guard kind == .pomodoro else { return }
        _ = advancePhase(now: now)
    }

    /// Stopwatch: record a lap at the current elapsed time. Only while running.
    public mutating func lap(now: Date) {
        guard kind == .stopwatch, isRunning else { return }
        laps.append(elapsed(at: now))
    }

    /// Call about once a second while running. Returns `.finished` exactly once when a
    /// countdown or pomodoro phase reaches zero, however late the call comes. A countdown
    /// then stops at zero; a pomodoro moves to its next phase (and starts it at `now` if
    /// `config.autoStartNext`). A late tick moves on by one phase only, never several.
    public mutating func tick(now: Date) -> TimerEvent? {
        guard countsDown, isRunning, let left = remaining(at: now), left <= 0 else { return nil }
        switch kind {
        case .countdown:
            accumulated = duration
            startedAt = nil
            return .finished(kind: .countdown, phase: nil, next: nil)
        case .pomodoro:
            let ended = phase
            let next = advancePhase(now: now)
            return .finished(kind: .pomodoro, phase: ended, next: next)
        case .stopwatch:
            return nil
        }
    }

    // MARK: Private

    private var countsDown: Bool { kind != .stopwatch }

    /// The full length of the current countdown or phase (0 for the stopwatch).
    private var fullLength: TimeInterval {
        switch kind {
        case .pomodoro: return config.length(of: phase)
        case .countdown: return countdownLength
        case .stopwatch: return 0
        }
    }

    /// Moves a pomodoro on from the current phase, counting a focus session as completed.
    /// Returns the new phase.
    private mutating func advancePhase(now: Date) -> PomodoroPhase {
        let next: PomodoroPhase
        switch phase {
        case .focus:
            completedFocus += 1
            next = completedFocus % max(1, config.longBreakEvery) == 0 ? .longBreak : .shortBreak
        case .shortBreak:
            next = .focus
        case .longBreak:
            completedFocus = 0
            next = .focus
        }
        phase = next
        reset()
        if config.autoStartNext { startedAt = now }
        return next
    }
}
