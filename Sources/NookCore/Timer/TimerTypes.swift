import Foundation

/// The Timer page's three modes.
public enum TimerKind: String, CaseIterable, Codable, Equatable, Sendable {
    case pomodoro, countdown, stopwatch
}

/// Where a pomodoro cycle is.
public enum PomodoroPhase: String, Codable, Equatable, Sendable {
    case focus, shortBreak, longBreak

    public var isBreak: Bool { self != .focus }
}

/// Pomodoro lengths, from Settings.
public struct PomodoroConfig: Codable, Equatable, Sendable {
    public var focus: TimeInterval
    public var shortBreak: TimeInterval
    public var longBreak: TimeInterval
    /// A long break replaces the short one after this many focus sessions.
    public var longBreakEvery: Int
    /// When a phase ends, start the next one by itself (it still rings).
    public var autoStartNext: Bool

    public init(focus: TimeInterval = 25 * 60, shortBreak: TimeInterval = 5 * 60,
                longBreak: TimeInterval = 15 * 60, longBreakEvery: Int = 4, autoStartNext: Bool = false) {
        self.focus = focus
        self.shortBreak = shortBreak
        self.longBreak = longBreak
        self.longBreakEvery = longBreakEvery
        self.autoStartNext = autoStartNext
    }

    public func length(of phase: PomodoroPhase) -> TimeInterval {
        switch phase {
        case .focus: return focus
        case .shortBreak: return shortBreak
        case .longBreak: return longBreak
        }
    }
}

/// Something the engine reports from `tick(now:)`.
public enum TimerEvent: Equatable, Sendable {
    /// A countdown or pomodoro phase reached zero. For pomodoro, `phase` is the phase that
    /// just ended and `next` the one the engine moved to.
    case finished(kind: TimerKind, phase: PomodoroPhase?, next: PomodoroPhase?)
}

/// The ring-off shown as a toast and on the Timer page until dismissed.
public struct TimerAlert: Equatable, Sendable {
    public var kind: TimerKind
    /// Pomodoro: the phase that ended, and the one that's next.
    public var ended: PomodoroPhase?
    public var next: PomodoroPhase?
    /// Length of the next phase, for "Break 5:00".
    public var nextLength: TimeInterval?
    public var firedAt: Date

    public init(kind: TimerKind, ended: PomodoroPhase? = nil, next: PomodoroPhase? = nil,
                nextLength: TimeInterval? = nil, firedAt: Date) {
        self.kind = kind
        self.ended = ended
        self.next = next
        self.nextLength = nextLength
        self.firedAt = firedAt
    }
}
