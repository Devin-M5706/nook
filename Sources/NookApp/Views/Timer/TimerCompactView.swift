import NookCore
import SwiftUI

/// Compact pill while the Timer page is the live activity. TODO(ui agent): ring (or
/// timer.gif) left of the notch, remaining time right.
struct TimerCompactView: View {
    let model: IslandModel

    var body: some View {
        let m = model.metrics
        Text(TimerFormat.clock(model.timer.engine.remaining(at: model.timer.now) ?? 0))
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .frame(width: m.size(for: .compact).width, height: m.notch.height, alignment: .trailing)
    }
}

/// The ring-off toast. TODO(ui agent).
struct TimerToastView: View {
    let model: IslandModel
    let alert: TimerAlert

    var body: some View {
        let m = model.metrics
        Text("Time's up")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: m.size(for: .toast).width, height: m.notch.height)
    }
}
