import NookCore
import SwiftUI

/// Timer colours and labels shared by the page, the compact pill, the toast and the page
/// dot. Focus is a warm tomato, breaks are green, countdown amber, the stopwatch white.
enum TimerStyle {
    static let tomato = Color(red: 0xFF / 255, green: 0x6B / 255, blue: 0x4A / 255)
    static let green = Color(red: 0x1E / 255, green: 0xD7 / 255, blue: 0x60 / 255)
    static let amber = Color(red: 0xFF / 255, green: 0xB5 / 255, blue: 0x47 / 255)
    static let white = Color(white: 0.92)

    static func accent(kind: TimerKind, phase: PomodoroPhase) -> Color {
        switch kind {
        case .pomodoro: return phase.isBreak ? green : tomato
        case .countdown: return amber
        case .stopwatch: return white
        }
    }

    static func accent(for engine: TimerEngine) -> Color {
        accent(kind: engine.kind, phase: engine.phase)
    }

    /// The alert takes the colour of what just ended.
    static func accent(for alert: TimerAlert) -> Color {
        accent(kind: alert.kind, phase: alert.ended ?? .focus)
    }

    /// The model's current colour: the alert's while ringing, else the engine's.
    @MainActor
    static func accent(for timer: TimerModel) -> Color {
        timer.alert.map { accent(for: $0) } ?? accent(for: timer.engine)
    }

    static func kindTitle(_ kind: TimerKind) -> String {
        switch kind {
        case .pomodoro: return "Pomodoro"
        case .countdown: return "Timer"
        case .stopwatch: return "Stopwatch"
        }
    }

    static func symbol(kind: TimerKind, phase: PomodoroPhase) -> String {
        switch kind {
        case .pomodoro: return phase.isBreak ? "cup.and.saucer.fill" : "flame.fill"
        case .countdown: return "timer"
        case .stopwatch: return "stopwatch"
        }
    }

    /// "Time's up" / "Focus done" / "Break over".
    static func alertTitle(_ alert: TimerAlert) -> String {
        guard alert.kind == .pomodoro, let ended = alert.ended else { return "Time's up" }
        return ended.isBreak ? "Break over" : "Focus done"
    }

    /// "Break 5:00", "Long break 15:00", "Focus 25:00"; nil when nothing follows.
    static func alertNext(_ alert: TimerAlert) -> String? {
        guard let next = alert.next else { return nil }
        let name: String
        switch next {
        case .focus: name = "Focus"
        case .shortBreak: name = "Break"
        case .longBreak: name = "Long break"
        }
        guard let length = alert.nextLength else { return name }
        return "\(name) \(TimerFormat.clock(length, roundingUp: true))"
    }

    /// The button that starts what's next: "Start break" / "Start focus".
    static func startNextTitle(_ next: PomodoroPhase) -> String {
        next.isBreak ? "Start break" : "Start focus"
    }

    /// The number the page shows: time left counting down, elapsed for the stopwatch.
    static func clock(_ engine: TimerEngine, at now: Date) -> String {
        if engine.kind == .stopwatch { return TimerFormat.clock(engine.elapsed(at: now)) }
        return TimerFormat.clock(engine.remaining(at: now) ?? engine.duration, roundingUp: true)
    }

    /// Ring fill, 0...1. Counting down it empties as time runs out; the stopwatch sweeps
    /// once a minute.
    static func ringFraction(_ engine: TimerEngine, at now: Date) -> Double {
        if engine.kind == .stopwatch {
            let e = engine.elapsed(at: now)
            return e <= 0 ? 0 : e.truncatingRemainder(dividingBy: 60) / 60
        }
        return 1 - min(max(engine.progress(at: now) ?? 0, 0), 1)
    }
}
