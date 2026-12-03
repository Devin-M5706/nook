import Foundation

public enum TimerFormat {
    /// `0:07`, `4:05`, `25:00`, `1:02:03`. Rounds partial seconds up while counting down
    /// (so 0.2 s left reads 0:01 and the alarm fires at 0:00), down when counting up.
    public static func clock(_ seconds: TimeInterval, roundingUp: Bool = false) -> String {
        let clamped = seconds.isFinite ? max(0, seconds) : 0
        let total = Int(roundingUp ? clamped.rounded(.up) : clamped.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        func pad(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return h > 0 ? "\(h):\(pad(m)):\(pad(s))" : "\(m):\(pad(s))"
    }

    /// Short name for a phase: "Focus", "Short break", "Long break".
    public static func name(_ phase: PomodoroPhase) -> String {
        switch phase {
        case .focus: return "Focus"
        case .shortBreak: return "Short break"
        case .longBreak: return "Long break"
        }
    }
}
