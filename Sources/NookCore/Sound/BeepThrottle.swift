import Foundation

/// Lets a sound through at most once per `interval`, so several Claude sessions
/// finishing together give one beep, not a pile-up.
public struct BeepThrottle: Sendable {
    public var interval: TimeInterval
    /// When a beep was last let through.
    public private(set) var lastFired: Date?

    public init(interval: TimeInterval = 2) {
        self.interval = interval
    }

    /// true (and records `now`) if a beep may play now. A blocked call records nothing,
    /// so it never extends the quiet window. A clock that went backwards lets it through.
    public mutating func shouldFire(at now: Date) -> Bool {
        if let lastFired, now >= lastFired, now.timeIntervalSince(lastFired) < interval {
            return false
        }
        lastFired = now
        return true
    }
}
