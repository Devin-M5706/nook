import NookCore
import SwiftUI

/// Compact pill while the Timer page is the live activity: a small progress ring (or
/// `~/.nook/timer.gif`) left of the notch, the time right of it. Dimmed while paused.
struct TimerCompactView: View {
    let model: IslandModel

    var body: some View {
        let m = model.metrics
        let ear = m.compactEar
        let timer = model.timer
        let engine = timer.engine
        let accent = TimerStyle.accent(for: engine)
        let clock = TimerStyle.clock(engine, at: timer.now)
        let dim = engine.isRunning ? 1.0 : 0.5
        HStack(spacing: 0) {
            Group {
                if let gif = TimerArt.gif {
                    TimerGIFView(gif: gif, height: m.notch.height * 0.72, animate: engine.isRunning)
                } else {
                    ProgressRing(fraction: TimerStyle.ringFraction(engine, at: timer.now), tint: accent,
                                 lineWidth: 2.6, running: engine.isRunning)
                        .frame(width: m.notch.height * 0.5, height: m.notch.height * 0.5)
                }
            }
            .opacity(dim)
            .frame(width: ear, height: m.notch.height)
            .offset(x: 4)
            Spacer(minLength: 0)
            Text(clock)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(accent.opacity(dim))
                .contentTransition(.numericText(countsDown: engine.kind != .stopwatch))
                .animation(.smooth(duration: 0.3), value: clock)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: ear, height: m.notch.height)
                .offset(x: -4)
        }
        .frame(width: m.size(for: .compact).width, height: m.notch.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(engine: engine, clock: clock))
    }

    private func accessibilityText(engine: TimerEngine, clock: String) -> String {
        let name = engine.kind == .pomodoro ? TimerFormat.name(engine.phase) : TimerStyle.kindTitle(engine.kind)
        let what = engine.kind == .stopwatch ? "\(clock) elapsed" : "\(clock) left"
        return "\(name): \(what)" + (engine.isRunning ? "" : ", paused")
    }
}

/// Ring-off toast: a full ring with a swinging bell (or the timer GIF) on the left; on
/// the right "Time's up" / "Focus done" and, for pomodoro, what's next ("Break 5:00").
struct TimerToastView: View {
    let model: IslandModel
    let alert: TimerAlert

    var body: some View {
        let m = model.metrics
        let ear = m.toastEar
        let accent = TimerStyle.accent(for: alert)
        let next = TimerStyle.alertNext(alert)
        HStack(spacing: 0) {
            PulsingBell(tint: accent, diameter: m.notch.height * 0.62, lineWidth: 2.6)
                .frame(width: ear, height: m.notch.height)
                .offset(x: 6)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: -1) {
                Text(TimerStyle.alertTitle(alert))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                if let next {
                    Text(next)
                        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(TimerStyle.accent(kind: .pomodoro, phase: alert.next ?? .focus)
                            .opacity(0.9))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(width: ear - 10, height: m.notch.height, alignment: .leading)
            .offset(x: -4)
        }
        .frame(width: m.size(for: .toast).width, height: m.notch.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TimerStyle.alertTitle(alert) + (next.map { ". Next: \($0)" } ?? ""))
    }
}
