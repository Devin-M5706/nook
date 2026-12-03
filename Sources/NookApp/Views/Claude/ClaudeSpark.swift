import SwiftUI

enum ClaudeStyle {
    /// Warm clay orange, the colour of Claude Code's terminal spinner.
    static let clay = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
    static let clayLight = Color(red: 0xF0 / 255, green: 0xA0 / 255, blue: 0x84 / 255)
}

/// The spinner from Claude Code's terminal: `·  ✢  ✳  ✶  ✻  ✽` forward then back, one
/// glyph every 120 ms, breathing gently with a soft clay glow.
///
/// Idle it is a still `✻` and runs no timeline at all, so a resting spark costs nothing.
/// Reduce Motion gets the still glyph (with its glow) even while active.
struct ClaudeSpark: View {
    var active: Bool
    var size: CGFloat = 14
    var tint: Color = ClaudeStyle.clay
    /// Offline rendering: draw the frame at this time instead of running a timeline.
    var frozenTime: Double?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // U+FE0E keeps ✳ (and friends) as text glyphs, never colour emoji.
    static let glyphs = ["·", "✢", "✳\u{FE0E}", "✶", "✻", "✽"]
    static let rest = "✻"
    static let frameInterval = 0.12
    static let breathPeriod = 1.8

    /// Ping-pong: 0 1 2 3 4 5 4 3 2 1 0 1 …
    static func frameIndex(at t: Double) -> Int {
        let cycle = glyphs.count * 2 - 2
        let step = Int((t / frameInterval).rounded(.down)) % cycle
        return step < glyphs.count ? step : cycle - step
    }

    var body: some View {
        Group {
            if active && !reduceMotion {
                if let frozenTime {
                    frame(at: frozenTime)
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 24)) { ctx in
                        frame(at: ctx.date.timeIntervalSinceReferenceDate)
                    }
                }
            } else {
                glyph(Self.rest, glow: active ? 0.45 : 0)
                    .opacity(active ? 1 : 0.8)
            }
        }
        .frame(width: size * 1.3, height: size * 1.3)
        .accessibilityHidden(true)
    }

    private func frame(at t: Double) -> some View {
        let breath = 0.5 + 0.5 * sin(t * 2 * .pi / Self.breathPeriod)
        return glyph(Self.glyphs[Self.frameIndex(at: t)], glow: 0.3 + 0.35 * breath)
            .scaleEffect(0.94 + 0.12 * breath)
    }

    private func glyph(_ g: String, glow: Double) -> some View {
        Text(g)
            .font(.system(size: size, weight: .heavy))
            .foregroundStyle(tint)
            .fixedSize()
            .shadow(color: tint.opacity(glow), radius: size * 0.45)
            .shadow(color: tint.opacity(glow * 0.5), radius: size * 0.15)
    }
}

/// Claude Code's playful status gerunds, cross-fading every ~2.5 s while active.
/// `seed` staggers rows so two busy sessions don't say the same word.
struct ClaudeStatusVerb: View {
    var active: Bool
    var seed: Int = 0
    var size: CGFloat = 11
    var tint: Color = ClaudeStyle.clayLight

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.islandSnapshotMode) private var snapshotMode

    static let verbs = ["Pondering…", "Noodling…", "Cogitating…", "Tinkering…", "Brewing…",
                        "Conjuring…", "Percolating…", "Ruminating…", "Spelunking…", "Whirring…"]
    static let interval = 2.5

    static func index(at t: Double, seed: Int) -> Int {
        let n = verbs.count
        return ((Int((t / interval).rounded(.down)) + seed) % n + n) % n
    }

    var body: some View {
        if active && !reduceMotion && !snapshotMode {
            // Ticks aligned to interval boundaries, so the index changes on the tick.
            let now = Date().timeIntervalSinceReferenceDate
            let start = Date(timeIntervalSinceReferenceDate: (now / Self.interval).rounded(.down) * Self.interval)
            TimelineView(.periodic(from: start, by: Self.interval)) { ctx in
                Rotating(index: Self.index(at: ctx.date.timeIntervalSinceReferenceDate, seed: seed),
                         label: label)
            }
        } else {
            label(active ? Self.verbs[Self.index(at: 0, seed: seed)] : "idle")
        }
    }

    private func label(_ text: String) -> Text {
        Text(text)
            .font(.system(size: size, weight: .medium))
            .foregroundColor(active ? tint : .white.opacity(0.4))
    }

    /// A separate view so `.animation(value:)` sees the index change and cross-fades.
    private struct Rotating: View {
        let index: Int
        let label: (String) -> Text

        var body: some View {
            ZStack(alignment: .trailing) {
                label(ClaudeStatusVerb.verbs[index])
                    .lineLimit(1)
                    .fixedSize()
                    .id(index)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 4)),
                        removal: .opacity.combined(with: .offset(y: -4))))
            }
            .animation(.easeInOut(duration: 0.45), value: index)
        }
    }
}

/// The finished-turn flourish: the spark spins down, settles on `✻`, then gives a tiny pop
/// with a soft ring. Runs once on appear; snapshots and Reduce Motion show the end state.
struct ClaudeDoneSpark: View {
    var size: CGFloat = 16
    var tint: Color = ClaudeStyle.clay

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.islandSnapshotMode) private var snapshotMode
    @State private var rotation: Double?
    @State private var pop: CGFloat = 1
    @State private var ringScale: CGFloat = 0.6
    @State private var ringOpacity: Double = 0

    var body: some View {
        let still = snapshotMode || reduceMotion
        ZStack {
            Circle()
                .stroke(tint, lineWidth: 1.4)
                .frame(width: size, height: size)
                .scaleEffect(ringScale)
                .opacity(ringOpacity)
            Text(ClaudeSpark.rest)
                .font(.system(size: size, weight: .heavy))
                .foregroundStyle(tint)
                .fixedSize()
                .shadow(color: tint.opacity(0.5), radius: size * 0.4)
                .rotationEffect(.degrees(rotation ?? (still ? 0 : -540)))
                .scaleEffect(pop)
        }
        .frame(width: size * 1.4, height: size * 1.4)
        .onAppear {
            guard !still else { return }
            // Fast at first, easing to a stop: a spinner winding down.
            withAnimation(.timingCurve(0.1, 0.75, 0.25, 1, duration: 0.85)) {
                rotation = 0
            } completion: {
                withAnimation(.easeOut(duration: 0.09)) { pop = 1.32 } completion: {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.45)) { pop = 1 }
                }
                ringOpacity = 0.8
                withAnimation(.easeOut(duration: 0.6)) {
                    ringScale = 2
                    ringOpacity = 0
                }
            }
        }
        .accessibilityHidden(true)
    }
}
