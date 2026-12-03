import Foundation

/// Playback state as the player reports it.
public enum PlaybackState: String, Equatable, Sendable {
    case playing, paused, stopped
}

/// One track. `duration` is in seconds.
public struct Track: Equatable, Sendable {
    public var id: String
    public var title: String
    public var artist: String
    public var album: String
    public var artworkURL: URL?
    public var duration: TimeInterval

    public init(id: String, title: String, artist: String, album: String,
                artworkURL: URL?, duration: TimeInterval) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.artworkURL = artworkURL
        self.duration = duration
    }
}

/// Everything the island needs to draw the player, captured at one instant.
///
/// `position` is the playhead at `capturedAt`. Views compute the live position as
/// `livePosition(at: now)` so the controller never has to tick every second.
public struct PlayerSnapshot: Equatable, Sendable {
    public var isRunning: Bool
    public var state: PlaybackState
    public var track: Track?
    public var position: TimeInterval
    public var capturedAt: Date
    /// 0...100, the player's own volume.
    public var volume: Int
    public var shuffling: Bool
    public var repeating: Bool

    public init(isRunning: Bool, state: PlaybackState, track: Track?, position: TimeInterval,
                capturedAt: Date, volume: Int, shuffling: Bool, repeating: Bool) {
        self.isRunning = isRunning
        self.state = state
        self.track = track
        self.position = position
        self.capturedAt = capturedAt
        self.volume = volume
        self.shuffling = shuffling
        self.repeating = repeating
    }

    public static let notRunning = PlayerSnapshot(
        isRunning: false, state: .stopped, track: nil, position: 0,
        capturedAt: .distantPast, volume: 0, shuffling: false, repeating: false)

    public var isPlaying: Bool { isRunning && state == .playing }

    /// Playhead at `date`, clamped to the track length.
    public func livePosition(at date: Date) -> TimeInterval {
        guard let track else { return 0 }
        var p = position
        if isPlaying { p += max(0, date.timeIntervalSince(capturedAt)) }
        return min(max(0, p), max(track.duration, 0))
    }
}

/// A controllable music player. Spotify is the only implementation in v1; Apple Music
/// can be added as a second conformer without touching the UI.
@MainActor
public protocol MediaPlayer: AnyObject {
    var snapshot: PlayerSnapshot { get }
    /// Called on the main actor whenever `snapshot` changes.
    var onChange: ((PlayerSnapshot) -> Void)? { get set }

    /// Begin observing. Must NOT launch the player app if it isn't running.
    func start()
    func stop()

    func playPause()
    func next()
    func previous()
    func seek(to seconds: TimeInterval)
    /// 0...100
    func setVolume(_ volume: Int)
    func toggleShuffle()
    func toggleRepeat()
    /// Bring the player app to the front (launching it is fine here: the user asked).
    func openApp()
}
