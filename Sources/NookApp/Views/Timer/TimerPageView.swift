import NookCore
import SwiftUI

/// The expanded island's Timer page: a kind picker on top, then the ring, the big clock
/// and the controls, then a row that depends on the kind (pomodoro lengths, countdown
/// presets, stopwatch laps). While a timer is ringing the middle becomes "Time's up".
///
/// Reads `model.timer` only. `timer.now` advances every tick, so the clock redraws.
struct TimerPageView: View {
    let model: IslandModel

    var body: some View {
        let timer = model.timer
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                TimerKindPicker(selected: timer.engine.kind, select: timer.select)
                Spacer(minLength: 0)
                if timer.alert == nil {
                    TimerStatusText(engine: timer.engine)
                }
            }
            Group {
                if let alert = timer.alert {
                    TimerAlertPanel(timer: timer, alert: alert)
                } else {
                    TimerMainRow(timer: timer)
                }
            }
            .frame(maxHeight: .infinity)
            if timer.alert == nil {
                TimerBottomRow(timer: timer)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Kind picker

/// Pomodoro · Timer · Stopwatch as island capsules; the selection pill slides.
private struct TimerKindPicker: View {
    let selected: TimerKind
    let select: (TimerKind) -> Void

    @Namespace private var pill

    var body: some View {
        HStack(spacing: 0) {
            ForEach(TimerKind.allCases, id: \.self) { kind in
                let on = kind == selected
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { select(kind) }
                } label: {
                    Text(TimerStyle.kindTitle(kind))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(on ? 0.95 : 0.5))
                        .padding(.horizontal, 9)
                        .frame(height: 20)
                        .background {
                            if on {
                                Capsule()
                                    .fill(.white.opacity(0.16))
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel(TimerStyle.kindTitle(kind))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(.white.opacity(0.07)))
    }
}

/// Top-right: "Running", "Paused" or nothing before the first start.
private struct TimerStatusText: View {
    let engine: TimerEngine

    var body: some View {
        let text: String
        if engine.isRunning {
            text = "Running"
        } else if engine.hasStarted {
            text = "Paused"
        } else {
            text = ""
        }
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.white.opacity(0.45))
            .contentTransition(.opacity)
            .animation(.easeOut(duration: 0.2), value: text)
    }
}

// MARK: - Main row

/// Ring with the kind's glyph (or the timer GIF), the big clock with a detail line under
/// it, and the transport-style controls on the right.
private struct TimerMainRow: View {
    let timer: TimerModel

    var body: some View {
        let engine = timer.engine
        let now = timer.now
        let accent = TimerStyle.accent(for: engine)
        let clock = TimerStyle.clock(engine, at: now)
        HStack(spacing: 14) {
            ZStack {
                ProgressRing(fraction: TimerStyle.ringFraction(engine, at: now), tint: accent,
                             lineWidth: 5, running: engine.isRunning)
                if let gif = TimerArt.gif {
                    TimerGIFView(gif: gif, height: 30, animate: engine.isRunning)
                } else {
                    Image(systemName: TimerStyle.symbol(kind: engine.kind, phase: engine.phase))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(accent)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 62, height: 62)
            .shadow(color: accent.opacity(engine.isRunning ? 0.35 : 0), radius: 10)

            VStack(alignment: .leading, spacing: 1) {
                Text(clock)
                    .font(.system(size: 36, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white.opacity(engine.isRunning || !engine.hasStarted ? 1 : 0.6))
                    .contentTransition(.numericText(countsDown: engine.kind != .stopwatch))
                    .animation(.smooth(duration: 0.3), value: clock)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                TimerDetailLine(engine: engine, now: now)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            TimerControls(timer: timer)
        }
    }
}

/// Under the clock: pomodoro phase + cycle dots; countdown "of 10:00"; stopwatch the
/// current lap.
private struct TimerDetailLine: View {
    let engine: TimerEngine
    let now: Date

    var body: some View {
        let accent = TimerStyle.accent(for: engine)
        HStack(spacing: 6) {
            switch engine.kind {
            case .pomodoro:
                Text(TimerFormat.name(engine.phase))
                    .foregroundStyle(accent)
                CycleDots(engine: engine)
            case .countdown:
                Text("of \(TimerFormat.clock(engine.duration, roundingUp: true))")
                    .foregroundStyle(.white.opacity(0.5))
            case .stopwatch:
                if let last = engine.laps.last {
                    Text("Lap \(engine.laps.count + 1)")
                        .foregroundStyle(.white.opacity(0.75))
                    Text(TimerFormat.clock(max(0, engine.elapsed(at: now) - last)))
                        .foregroundStyle(.white.opacity(0.5))
                        .monospacedDigit()
                } else {
                    Text(engine.hasStarted ? "Counting up" : "Ready")
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
        }
        .font(.system(size: 11.5, weight: .semibold))
        .lineLimit(1)
    }
}

/// One dot per focus session in a cycle, filled for those done; the one in progress is
/// a ring.
private struct CycleDots: View {
    let engine: TimerEngine

    var body: some View {
        let n = max(engine.config.longBreakEvery, 1)
        let accent = TimerStyle.tomato
        HStack(spacing: 4) {
            ForEach(0..<n, id: \.self) { i in
                let done = i < engine.completedFocus
                let current = i == engine.completedFocus && engine.phase == .focus
                Circle()
                    .fill(done ? accent : .white.opacity(current ? 0 : 0.2))
                    .overlay(Circle().strokeBorder(accent, lineWidth: current ? 1.2 : 0))
                    .frame(width: 6, height: 6)
            }
        }
        .animation(.smooth, value: engine.completedFocus)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(engine.completedFocus) of \(n) focus sessions done")
    }
}

/// Reset, play/pause, and a third control by kind: skip (pomodoro), +1 minute
/// (countdown) or lap (stopwatch). Sizes match the music transport.
private struct TimerControls: View {
    let timer: TimerModel

    var body: some View {
        let engine = timer.engine
        HStack(spacing: 4) {
            IslandButton("arrow.counterclockwise", size: 14, diameter: 32,
                         tint: .white.opacity(engine.hasStarted ? 1 : 0.4),
                         help: "Reset", action: timer.reset)
            IslandButton(diameter: 38, help: engine.isRunning ? "Pause" : "Start", action: timer.toggle) {
                Image(systemName: engine.isRunning ? "pause.fill" : "play.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
            }
            switch engine.kind {
            case .pomodoro:
                IslandButton("forward.end.fill", size: 14, diameter: 32, help: "Skip to next phase",
                             action: timer.skipPhase)
            case .stopwatch:
                IslandButton("flag.fill", size: 13, diameter: 32,
                             tint: .white.opacity(engine.isRunning ? 1 : 0.4),
                             help: "Lap", action: timer.lap)
            case .countdown:
                IslandButton("goforward.60", size: 15, diameter: 32, help: "Add a minute") {
                    timer.add(seconds: 60)
                }
            }
        }
    }
}

// MARK: - Bottom row

private struct TimerBottomRow: View {
    let timer: TimerModel

    var body: some View {
        let engine = timer.engine
        HStack(spacing: 5) {
            switch engine.kind {
            case .pomodoro:
                let c = engine.config
                chip("Focus", minutes(c.focus), on: engine.phase == .focus)
                chip("Break", minutes(c.shortBreak), on: engine.phase == .shortBreak)
                chip("Long break", minutes(c.longBreak), on: engine.phase == .longBreak)
                Text("every \(c.longBreakEvery)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.35))
                    .lineLimit(1)
                    .padding(.leading, 2)
            case .countdown:
                ForEach(TimerPresets.minutes, id: \.self) { m in
                    PresetChip(minutes: m, on: engine.duration == TimeInterval(m * 60)) {
                        timer.setCountdown(minutes: m)
                    }
                }
            case .stopwatch:
                LapList(laps: engine.laps)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 17)
    }

    private func minutes(_ s: TimeInterval) -> String { "\(Int((s / 60).rounded()))m" }

    private func chip(_ name: String, _ value: String, on: Bool) -> some View {
        let tint = on ? TimerStyle.accent(for: timer.engine) : Color.white
        return HStack(spacing: 4) {
            Text(name).foregroundStyle(tint.opacity(on ? 1 : 0.75))
            Text(value).foregroundStyle(.white.opacity(0.45)).monospacedDigit()
        }
        .font(.system(size: 10, weight: .medium))
        .lineLimit(1)
        .padding(.horizontal, 7)
        .frame(height: 17)
        .background(Capsule().fill(on ? tint.opacity(0.16) : .white.opacity(0.07)))
    }
}

enum TimerPresets {
    static let minutes = [1, 5, 10, 15, 25, 45, 60]
}

/// A countdown length chip; highlighted amber when it's the current length.
private struct PresetChip: View {
    let minutes: Int
    let on: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(minutes == 60 ? "1h" : "\(minutes)m")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(on ? TimerStyle.amber : .white.opacity(0.75))
                .padding(.horizontal, 8)
                .frame(height: 17)
                .background(Capsule().fill(on ? TimerStyle.amber.opacity(0.18)
                                           : .white.opacity(hovering ? 0.13 : 0.07)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
        .help("\(minutes) minute timer")
        .accessibilityLabel("\(minutes) minutes")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The last three laps, newest first: "Lap 3  0:46" (each lap's own split).
private struct LapList: View {
    let laps: [TimeInterval]

    var body: some View {
        if laps.isEmpty {
            Text("Laps show here")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.35))
        } else {
            let splits = laps.enumerated().map { i, t in t - (i > 0 ? laps[i - 1] : 0) }
            HStack(spacing: 12) {
                ForEach(Array(splits.enumerated().suffix(3).reversed()), id: \.offset) { i, split in
                    HStack(spacing: 4) {
                        Text("Lap \(i + 1)").foregroundStyle(.white.opacity(0.5))
                        Text(TimerFormat.clock(split)).foregroundStyle(.white.opacity(0.75)).monospacedDigit()
                    }
                }
            }
            .font(.system(size: 10, weight: .medium))
            .lineLimit(1)
        }
    }
}

// MARK: - Time's up

/// The ringing state: the full ring pulsing, "Focus done" (or "Time's up") with what's
/// next, then Stop and, for pomodoro, Start break / Start focus.
private struct TimerAlertPanel: View {
    let timer: TimerModel
    let alert: TimerAlert

    var body: some View {
        let accent = TimerStyle.accent(for: alert)
        HStack(spacing: 14) {
            PulsingBell(tint: accent, diameter: 62)
            VStack(alignment: .leading, spacing: 2) {
                Text(TimerStyle.alertTitle(alert))
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if alert.kind == .pomodoro, let next = TimerStyle.alertNext(alert) {
                    Text("Next: \(next)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(TimerStyle.accent(kind: .pomodoro, phase: alert.next ?? .focus))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            VStack(alignment: .trailing, spacing: 6) {
                if alert.kind == .pomodoro, let next = alert.next {
                    AlertButton(title: TimerStyle.startNextTitle(next),
                                fill: TimerStyle.accent(kind: .pomodoro, phase: next), foreground: .black,
                                action: timer.startNextPhase)
                }
                AlertButton(title: "Stop", fill: .white.opacity(0.14), foreground: .white,
                            action: timer.dismissAlert)
            }
        }
    }
}

private struct AlertButton: View {
    let title: String
    let fill: Color
    let foreground: Color
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(foreground)
                .frame(minWidth: 72)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Capsule().fill(fill).brightness(hovering ? 0.08 : 0))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
    }
}

/// A full ring around a bell (or the timer GIF) that breathes while the alarm rings.
/// Still under Reduce Motion and in snapshots.
struct PulsingBell: View {
    let tint: Color
    let diameter: CGFloat
    var lineWidth: CGFloat = 5
    var showRing = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.islandSnapshotMode) private var snapshotMode
    @State private var pulsing = false

    /// Rocks between ±10° while pulsing; level when still.
    private var bellAngle: Double {
        if reduceMotion || snapshotMode { return 0 }
        return pulsing ? 10 : -10
    }

    var body: some View {
        let still = reduceMotion || snapshotMode
        ZStack {
            if showRing {
                ProgressRing(fraction: 1, tint: tint, lineWidth: lineWidth)
                    .shadow(color: tint.opacity(pulsing ? 0.7 : 0.3), radius: pulsing ? 10 : 5)
            }
            if let gif = TimerArt.gif {
                TimerGIFView(gif: gif, height: diameter * (showRing ? 0.48 : 0.9))
            } else {
                Image(systemName: "bell.fill")
                    .font(.system(size: diameter * (showRing ? 0.3 : 0.62), weight: .semibold))
                    .foregroundStyle(tint)
                    .rotationEffect(.degrees(bellAngle), anchor: .top)
            }
        }
        .frame(width: diameter, height: diameter)
        .scaleEffect(pulsing ? 1.05 : 1)
        .onAppear {
            guard !still else { return }
            withAnimation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true)) { pulsing = true }
        }
        .accessibilityHidden(true)
    }
}
