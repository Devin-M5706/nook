import Foundation

/// What the island is showing. Ordered by priority: a hover beats a toast,
/// a toast beats the music pill, and the music pill beats nothing.
public enum IslandMode: Equatable, Sendable {
    /// Same size as the hardware notch: invisible black-on-black.
    case idle
    /// The "live activity" pill: artwork left of the notch, equaliser right.
    case compact
    /// A device connected or disconnected: icon left, battery right.
    case toast
    /// Hovered: the full player.
    case expanded
}

public struct IslandState: Equatable, Sendable {
    public var musicVisible: Bool
    public var hovering: Bool
    public var toast: DeviceEvent?

    public init(musicVisible: Bool = false, hovering: Bool = false, toast: DeviceEvent? = nil) {
        self.musicVisible = musicVisible
        self.hovering = hovering
        self.toast = toast
    }

    public var mode: IslandMode {
        if hovering { return .expanded }
        if toast != nil { return .toast }
        if musicVisible { return .compact }
        return .idle
    }

    /// Whether the music pill should be showing.
    ///
    /// - Parameters:
    ///   - pausedSince: when playback last stopped being `.playing`, nil if playing.
    ///   - hideAfter: how long a paused track keeps its pill; nil means forever.
    public static func musicVisible(snapshot: PlayerSnapshot, pausedSince: Date?,
                                    now: Date, hideAfter: TimeInterval?) -> Bool {
        guard snapshot.isRunning, snapshot.track != nil else { return false }
        if snapshot.state == .playing { return true }
        guard let hideAfter else { return true }
        guard let pausedSince else { return true }
        return now.timeIntervalSince(pausedSince) < hideAfter
    }
}
