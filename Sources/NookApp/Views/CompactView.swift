import NookCore
import SwiftUI

/// The "live activity" pill: artwork in the left ear, equaliser in the right ear,
/// nothing over the hardware notch.
struct CompactView: View {
    let model: IslandModel
    let namespace: Namespace.ID

    var body: some View {
        let m = model.metrics
        let ear = m.compactEar
        let art = max(14, m.notch.height - 10)
        HStack(spacing: 0) {
            ArtworkView(image: model.artwork, accent: model.accent, cornerRadius: 6)
                .matchedGeometryEffect(id: "artwork", in: namespace)
                .frame(width: art, height: art)
                .frame(width: ear, height: m.notch.height)
                .offset(x: 4)
            Spacer(minLength: 0)
            EqualizerView(playing: model.snapshot.isPlaying, tint: model.accent)
                .frame(width: art * 0.95, height: art * 0.72)
                .frame(width: ear, height: m.notch.height)
                .offset(x: -4)
        }
        .frame(width: m.size(for: .compact).width, height: m.notch.height)
    }
}

/// Five bars driven by layered sines. While paused (or with Reduce Motion) the bars rest
/// low and no timeline runs at all, so a paused pill costs nothing.
struct EqualizerView: View {
    let playing: Bool
    let tint: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let bars = 5
    private static let seeds: [(Double, Double, Double)] = [
        (5.1, 0.0, 2.3), (6.7, 1.3, 3.1), (4.3, 2.1, 1.7), (7.3, 0.7, 2.9), (5.9, 2.9, 1.9),
    ]

    var body: some View {
        if playing && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in
                bars(levels: Self.levels(at: ctx.date.timeIntervalSinceReferenceDate))
            }
        } else {
            bars(levels: Array(repeating: playing ? 0.55 : 0.18, count: Self.bars))
        }
    }

    private func bars(levels: [Double]) -> some View {
        GeometryReader { geo in
            // Bars a touch wider than the gaps, like the system's own indicator.
            let n = CGFloat(Self.bars)
            let w = geo.size.width / (n + (n - 1) * 0.7)
            let gap = w * 0.7
            HStack(alignment: .center, spacing: gap) {
                ForEach(0..<Self.bars, id: \.self) { i in
                    Capsule()
                        .fill(tint.gradient)
                        .frame(width: w, height: max(w, geo.size.height * levels[i]))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .opacity(playing ? 1 : 0.6)
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: playing)
    }

    static func levels(at t: Double) -> [Double] {
        seeds.map { s in
            let a = sin(t * s.0 + s.1)
            let b = sin(t * s.2 + s.1 * 1.7)
            return 0.22 + 0.78 * (0.5 + 0.32 * a + 0.18 * b)
        }
    }
}
