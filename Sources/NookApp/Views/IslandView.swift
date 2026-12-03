import NookCore
import SwiftUI

/// The whole island. NotchPanel hosts this at exactly `IslandMetrics.panelSize`; the
/// island is drawn top-centred and everything else is transparent.
///
/// Animation model:
/// - The silhouette is one `IslandShape` whose width/height/radii are animatable, so a
///   mode change (which the model wraps in `IslandAnimation.morph`) is a single spring.
/// - Each mode's content is a separate branch with a blur/scale/fade transition that
///   comes in on `IslandAnimation.content` (slightly after the shape) and leaves fast.
/// - The artwork uses `matchedGeometryEffect`, so it flies between its compact ear and
///   its expanded spot instead of fading.
/// - Content is masked by the same animated shape, so nothing spills during a morph.
struct IslandView: View {
    let model: IslandModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var namespace

    var body: some View {
        let m = model.metrics
        let mode = model.mode
        let size = m.size(for: mode)
        let shape = IslandShape(width: size.width, height: size.height,
                                bottomRadius: m.bottomRadius(for: mode), flare: m.flare(for: mode))

        ZStack(alignment: .top) {
            shape.fill(.black)
            content(mode: mode)
                .frame(width: size.width, height: size.height, alignment: .top)
        }
        .mask(shape)
        .frame(width: IslandMetrics.panelSize.width, height: IslandMetrics.panelSize.height,
               alignment: .top)
        .transaction { t in
            // Reduce Motion: the model still asks for a spring; swap it for a plain ease
            // so the shape changes size without overshoot.
            if reduceMotion, t.animation != nil { t.animation = .easeInOut(duration: 0.22) }
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func content(mode: IslandMode) -> some View {
        let transition = AnyTransition.islandContent(reduceMotion: reduceMotion)
        switch mode {
        case .idle:
            Color.clear
        case .compact:
            // Keyed by which page it shows: switching slides one out and the other in
            // across the pill (music lives on the left, Claude on the right).
            if model.state.compactPage == .timer {
                TimerCompactView(model: model)
                    .id("compact-timer")
                    .transition(.islandPage(edge: PageDots.edge(for: .timer), reduceMotion: reduceMotion))
            } else if model.state.compactPage == .claude {
                ClaudeCompactView(model: model)
                    .id("compact-claude")
                    .transition(.islandPage(edge: PageDots.edge(for: .claude), reduceMotion: reduceMotion))
            } else {
                CompactView(model: model, namespace: namespace)
                    .id("compact-music")
                    .transition(.islandPage(edge: PageDots.edge(for: .music), reduceMotion: reduceMotion))
            }
        case .toast:
            if let alert = model.state.timerAlert {
                TimerToastView(model: model, alert: alert)
                    .id("timer-alert-\(alert.firedAt.timeIntervalSinceReferenceDate)")
                    .transition(transition)
            } else if let toast = model.state.toast {
                ToastView(model: model, event: toast)
                    // A new event (different device or direction) re-runs the entrance.
                    .id(toastIdentity(toast))
                    .transition(transition)
            } else if let done = model.state.claudeToast {
                ClaudeToastView(model: model, session: done)
                    .id("claude-done-\(done.pid)-\(done.updatedAt.timeIntervalSinceReferenceDate)")
                    .transition(transition)
            }
        case .expanded:
            ExpandedView(model: model, namespace: namespace)
                .transition(transition)
        }
    }

    private func toastIdentity(_ e: DeviceEvent) -> String {
        (e.isConnect ? "on-" : "off-") + e.device.address
    }
}
