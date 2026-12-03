import NookCore
import SwiftUI

/// The expanded Timer page. TODO(ui agent): segmented kind picker, big clock, ring,
/// controls, presets, pomodoro dots, laps, "Time's up" state.
struct TimerPageView: View {
    let model: IslandModel

    var body: some View {
        Text(TimerFormat.clock(model.timer.engine.remaining(at: model.timer.now) ?? 0))
            .font(.system(size: 30, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
