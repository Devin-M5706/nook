import AppKit
import NookCore
import SwiftUI

/// The AI section's mascot, the way the Claude section has its pixel critter. A small
/// animation done in code: Gemini's sparkle twinkles and turns, Grok's character bobs and
/// squashes. Both move faster while the assistant is busy, and hold still in snapshots and
/// with Reduce Motion.
struct ProviderMascot: View {
    let provider: AssistantProvider
    var size: CGFloat = 26
    /// Listening, thinking or answering.
    var busy = false

    @Environment(\.islandSnapshotMode) private var snapshotMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let still = snapshotMode || reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { context in
            let t = still ? 0 : context.date.timeIntervalSinceReferenceDate
            mascot(at: t)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func mascot(at t: Double) -> some View {
        switch provider {
        case .gemini:
            // Twinkle: a slow breath and a small sway; busy spins it steadily.
            let speed = busy ? 3.2 : 1.4
            let breath = 0.9 + 0.1 * (0.5 + 0.5 * sin(t * speed))
            let angle = busy ? (t * 90).truncatingRemainder(dividingBy: 360) : 8 * sin(t * 0.9)
            Self.geminiImage
                .scaleEffect(breath)
                .rotationEffect(.degrees(angle))
                .shadow(color: AssistantStyle.gemini.opacity(busy ? 0.7 : 0.35), radius: busy ? 5 : 3)
        case .grok:
            // Bob: up and down with a squash at the bottom; busy bounces higher and quicker.
            let speed = busy ? 7.0 : 2.2
            let phase = sin(t * speed)
            let lift = (busy ? 0.12 : 0.04) * size * max(0, phase)
            let squash = phase < 0 ? 1 + 0.07 * -phase : 1
            GrokBall(t: t, busy: busy)
                .scaleEffect(x: squash, y: 2 - squash, anchor: .bottom)
                .offset(y: -lift)
                .shadow(color: .white.opacity(busy ? 0.35 : 0.18), radius: busy ? 5 : 3)
        }
    }

    private static let geminiNSImage = NSImage(data: MascotArt.gemini) ?? NSImage()

    private static var geminiImage: some View {
        Image(nsImage: geminiNSImage)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
    }
}

/// Grok's mascot, drawn rather than bitmapped so it's a full circle at any size: a white
/// ball lit from the upper right with two slanted capsule eyes. The eyes do the acting:
/// they blink every few seconds and glance around, quicker while the assistant is busy.
private struct GrokBall: View {
    let t: Double
    let busy: Bool

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            // Blink: a quick close once per cycle, offset so it doesn't land at t = 0.
            let cycle = busy ? 2.6 : 4.2
            let into = (t + 1.3).truncatingRemainder(dividingBy: cycle)
            let blink = into < 0.14 ? max(0.12, abs(into - 0.07) / 0.07) : 1
            // Glance: eyes drift side to side; busy looks around faster and further.
            let look = busy ? CGPoint(x: 0.07 * sin(t * 2.3), y: -0.03 + 0.03 * sin(t * 3.1))
                            : CGPoint(x: 0.04 * sin(t * 0.7), y: 0.015 * sin(t * 0.5))
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [.white, Color(white: 0.93), Color(white: 0.74)],
                                         center: UnitPoint(x: 0.66, y: 0.3),
                                         startRadius: 0, endRadius: d * 0.78))
                // A soft rim darkening toward the lower left, like the reference's shading.
                Circle()
                    .stroke(LinearGradient(colors: [.clear, .black.opacity(0.22)],
                                           startPoint: UnitPoint(x: 0.7, y: 0.2),
                                           endPoint: UnitPoint(x: 0.15, y: 0.9)),
                            lineWidth: d * 0.06)
                    .blur(radius: d * 0.03)
                    .clipShape(Circle())
                eye(d: d, blink: blink)
                    .offset(x: d * (-0.15 + look.x), y: d * (-0.02 + look.y))
                eye(d: d, blink: blink)
                    .offset(x: d * (0.13 + look.x), y: d * (-0.08 + look.y))
            }
            .frame(width: d, height: d)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func eye(d: CGFloat, blink: CGFloat) -> some View {
        Capsule()
            .fill(Color(white: 0.06))
            .frame(width: d * 0.11, height: d * 0.26)
            .scaleEffect(x: 1, y: blink)
            .rotationEffect(.degrees(-32))
    }
}
