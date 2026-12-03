import Foundation

// STUB — owned by the Input agent. Keep the public API below; fill in the bodies.

@MainActor
public final class TapDetector {
    public enum Availability: Equatable, Sendable {
        case unknown
        case available
        /// The sensor exists but can't be read without root.
        case needsAdmin
        /// No accelerometer found on this Mac.
        case unsupported
    }

    public private(set) var availability: Availability = .unknown
    /// Fires on the main actor on a double tap on the MacBook's body.
    public var onDoubleTap: (() -> Void)?

    public init() {}

    /// Opens the sensor and starts detecting. Returns the resulting availability.
    /// Never prompts for a password or escalates.
    @discardableResult
    public func start() -> Availability { availability }
    public func stop() {}
}
