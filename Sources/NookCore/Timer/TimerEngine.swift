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
        // TODO(core agent): set `duration` for the starting kind.
    }

    // MARK: Readings

    public var isRunning: Bool { startedAt != nil }

    /// Started at least once since the last reset (running or paused part-way).
    public var hasStarted: Bool { isRunning || accumulated > 0 }

    public func elapsed(at now: Date) -> TimeInterval {
        // TODO(core agent)
        accumulated
    }

    /// Countdown/pomodoro: time left, never negative. Stopwatch: nil.
    public func remaining(at now: Date) -> TimeInterval? {
        // TODO(core agent)
        nil
    }

    /// 0...1 through the current countdown/phase. Stopwatch: nil.
    public func progress(at now: Date) -> Double? {
        // TODO(core agent)
        nil
    }

    // MARK: Actions

    /// Switch modes. Stops and resets the current run.
    public mutating func select(_ kind: TimerKind) {
        // TODO(core agent)
    }

    /// Countdown: set the length (also remembered as `countdownLength`). Resets the run.
    public mutating func setDuration(_ seconds: TimeInterval) {
        // TODO(core agent)
    }

    public mutating func start(now: Date) {
        // TODO(core agent)
    }

    public mutating func pause(now: Date) {
        // TODO(core agent)
    }

    /// Back to the start of the current countdown/phase (stopwatch: zero, laps cleared).
    /// Pomodoro keeps its phase and cycle count.
    public mutating func reset() {
        // TODO(core agent)
    }

    /// Pomodoro: back to the first focus session of a new cycle.
    public mutating func resetCycle() {
        // TODO(core agent)
    }

    /// Countdown/pomodoro: add (or with a negative value, remove) time from this run.
    public mutating func add(seconds: TimeInterval) {
        // TODO(core agent)
    }

    /// Pomodoro: end the current phase now and move to the next, without ringing.
    public mutating func skipPhase(now: Date) {
        // TODO(core agent)
    }

    /// Stopwatch: record a lap at the current elapsed time.
    public mutating func lap(now: Date) {
        // TODO(core agent)
    }

    /// Call about once a second while running. Returns `.finished` exactly once when a
    /// countdown or pomodoro phase reaches zero, however late the call comes. A countdown
    /// then stops at zero; a pomodoro moves to its next phase (and starts it at `now` if
    /// `config.autoStartNext`).
    public mutating func tick(now: Date) -> TimerEvent? {
        // TODO(core agent)
        nil
    }
}
