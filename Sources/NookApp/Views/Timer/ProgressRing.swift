import SwiftUI

/// A stroked progress ring with rounded caps over a faint track, starting at 12 o'clock.
/// Each second's change sweeps linearly while running, so the ring moves continuously
/// between ticks; jumps (reset, a new preset) spring instead.
struct ProgressRing: View {
    /// 0...1.
    let fraction: Double
    let tint: Color
    var lineWidth: CGFloat = 6
    /// Running: sweep linearly over the one-second tick.
    var running = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(0.12), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(running ? .linear(duration: 1) : .smooth(duration: 0.45), value: fraction)
        }
        .padding(lineWidth / 2)
        .accessibilityHidden(true)
    }
}
