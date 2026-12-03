import NookCore
import SwiftUI

/// The island's silhouette, drawn top-centred inside whatever rect it is given.
///
/// The body is exactly `width` x `height` (the same numbers the panel hit-tests with).
/// Two small concave "flares" sit outside the body at the top edge, so the island looks
/// like it melts into the bezel the way the hardware notch does. The bottom corners are
/// continuous (squircle-like) rather than circular arcs.
///
/// Every dimension is animatable, so a mode change is one interpolated path driven by a
/// single spring instead of a frame animation plus a corner animation fighting each other.
struct IslandShape: Shape {
    var width: CGFloat
    var height: CGFloat
    var bottomRadius: CGFloat
    var flare: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(AnimatablePair(width, height), AnimatablePair(bottomRadius, flare)) }
        set {
            width = newValue.first.first
            height = newValue.first.second
            bottomRadius = newValue.second.first
            flare = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let w = max(width, 0)
        let h = max(height, 0)
        let f = max(0, min(flare, h / 2, w / 4))
        let r = max(0, min(bottomRadius, h - f, w / 2))

        let left = rect.midX - w / 2
        let right = rect.midX + w / 2
        let top = rect.minY
        let bottom = top + h

        // Continuous corners: start the curve a little further out than a circular arc
        // would and pull the handles in, which removes the visible "kink" where a
        // straight edge meets a quarter circle.
        let reach = min(r * 1.28, h - f, w / 2)
        let k: CGFloat = 0.64

        var p = Path()
        p.move(to: CGPoint(x: left - f, y: top))
        // Top-left flare: concave, from the screen edge down into the body's side.
        p.addQuadCurve(to: CGPoint(x: left, y: top + f), control: CGPoint(x: left, y: top))
        p.addLine(to: CGPoint(x: left, y: bottom - reach))
        p.addCurve(to: CGPoint(x: left + reach, y: bottom),
                   control1: CGPoint(x: left, y: bottom - reach * (1 - k)),
                   control2: CGPoint(x: left + reach * (1 - k), y: bottom))
        p.addLine(to: CGPoint(x: right - reach, y: bottom))
        p.addCurve(to: CGPoint(x: right, y: bottom - reach),
                   control1: CGPoint(x: right - reach * (1 - k), y: bottom),
                   control2: CGPoint(x: right, y: bottom - reach * (1 - k)))
        p.addLine(to: CGPoint(x: right, y: top + f))
        p.addQuadCurve(to: CGPoint(x: right + f, y: top), control: CGPoint(x: right, y: top))
        p.closeSubpath()
        return p
    }
}

extension IslandMetrics {
    /// Size of the concave flare where the island meets the bezel, per mode.
    func flare(for mode: IslandMode) -> CGFloat {
        switch mode {
        case .idle: return 6
        case .compact, .toast: return 8
        case .expanded: return 12
        }
    }
}
