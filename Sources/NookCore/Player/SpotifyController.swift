import Foundation

// STUB — owned by the Spotify agent. Keep the public API below; fill in the bodies.
//
// Approach: NSAppleScript against Spotify.app (Apple Events, no Web API) for reads and
// commands, plus DistributedNotificationCenter "com.spotify.client.PlaybackStateChanged"
// for push updates. Never launch Spotify from start(); check NSRunningApplication first.

@MainActor
public final class SpotifyController: MediaPlayer {
    public private(set) var snapshot: PlayerSnapshot = .notRunning
    public var onChange: ((PlayerSnapshot) -> Void)?

    public init() {}

    public func start() {}
    public func stop() {}

    public func playPause() {}
    public func next() {}
    public func previous() {}
    public func seek(to seconds: TimeInterval) {}
    public func setVolume(_ volume: Int) {}
    public func toggleShuffle() {}
    public func toggleRepeat() {}
    public func openApp() {}
}
