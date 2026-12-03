import Foundation

/// Turns a two-finger trackpad scroll gesture into at most one page switch.
///
/// Feed it the precise-delta scroll events of one gesture (began → changed… → ended).
/// Deltas are in *finger* direction: negative dx means the fingers moved left, whatever
/// the user's natural-scrolling setting (the caller un-inverts). Momentum events must
/// not be fed. A gesture that starts out mostly vertical is ignored to its end.
public struct SwipeRecognizer: Sendable {
    public enum Phase: Sendable { case began, changed, ended }
    public enum Direction: Equatable, Sendable { case left, right }

    /// Horizontal travel (points) that triggers a switch.
    public var threshold: Double = 40
    /// Horizontal travel must exceed vertical by this factor.
    public var dominance: Double = 1.5
    /// Vertical travel (points) that, if it comes first, locks the gesture as a scroll.
    public var verticalLock: Double = 12

    private var dx: Double = 0
    private var dy: Double = 0
    private var done = false
    private var active = false

    public init() {}

    /// Returns a direction at most once per gesture.
    public mutating func handle(phase: Phase, dx deltaX: Double, dy deltaY: Double) -> Direction? {
        switch phase {
        case .began:
            dx = deltaX; dy = deltaY; done = false; active = true
        case .changed:
            if !active { dx = 0; dy = 0; done = false; active = true }   // missed .began
            dx += deltaX; dy += deltaY
        case .ended:
            active = false
            return nil
        }
        guard !done else { return nil }
        let ax = abs(dx), ay = abs(dy)
        if ay >= verticalLock, ay > ax {
            done = true   // a vertical scroll; leave it alone
            return nil
        }
        guard ax >= threshold, ax > dominance * ay else { return nil }
        done = true
        return dx < 0 ? .left : .right
    }
}
