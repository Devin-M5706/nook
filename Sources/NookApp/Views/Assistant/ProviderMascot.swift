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
        let image = Self.image(provider)
        switch provider {
        case .gemini:
            // Twinkle: a slow breath and a small sway; busy spins it steadily.
            let speed = busy ? 3.2 : 1.4
            let breath = 0.9 + 0.1 * (0.5 + 0.5 * sin(t * speed))
            let angle = busy ? (t * 90).truncatingRemainder(dividingBy: 360) : 8 * sin(t * 0.9)
            image
                .scaleEffect(breath)
                .rotationEffect(.degrees(angle))
                .shadow(color: AssistantStyle.gemini.opacity(busy ? 0.7 : 0.35), radius: busy ? 5 : 3)
        case .grok:
            // Bob: up and down with a squash at the bottom; busy bounces higher and quicker.
            let speed = busy ? 7.0 : 2.2
            let phase = sin(t * speed)
            let lift = (busy ? 0.14 : 0.05) * size * max(0, phase)
            let squash = phase < 0 ? 1 + 0.08 * -phase : 1
            image
                .scaleEffect(x: squash, y: 2 - squash, anchor: .bottom)
                .offset(y: -lift)
                .shadow(color: AssistantStyle.grok.opacity(busy ? 0.6 : 0.3), radius: busy ? 5 : 3)
        }
    }

    private static let images: [AssistantProvider: NSImage] = [
        .gemini: NSImage(data: MascotArt.gemini) ?? NSImage(),
        .grok: NSImage(data: MascotArt.grok) ?? NSImage(),
    ]

    static func image(_ provider: AssistantProvider) -> some View {
        Image(nsImage: images[provider] ?? NSImage())
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
    }
}
