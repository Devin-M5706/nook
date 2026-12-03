import Foundation
import Testing
@testable import NookCore

private let US = "\u{1F}"
private let t0 = Date(timeIntervalSince1970: 1_000)

private func output(state: String = "playing", name: String = "Song", artist: String = "Artist",
                    album: String = "Album", id: String = "spotify:track:abc",
                    artwork: String = "https://i.scdn.co/image/ab67616d0000b273",
                    durationMs: String = "123400", positionMs: String = "62989",
                    volume: String = "56", shuffling: String = "false", repeating: String = "true") -> String {
    ["NOOK1", state, name, artist, album, id, artwork, durationMs, positionMs, volume, shuffling, repeating]
        .joined(separator: US) + "\n"
}

@Suite struct SpotifyParserTests {
    @Test func parsesRealOutputShape() throws {
        // Shape captured live from Spotify (read-only) during development.
        let s = try #require(SpotifyController.parse(output(
            state: "paused", name: "Sample's Song Title", artist: "Sample Artist",
            album: "Sample Album [demo]", id: "spotify:track:0000000000000000000000",
            artwork: "https://i.scdn.co/image/ab67616d0000b2730000000000000000000000000"), capturedAt: t0))
        #expect(s.isRunning)
        #expect(s.state == .paused)
        #expect(s.track?.title == "Sample's Song Title")
        #expect(s.track?.artist == "Sample Artist")
        #expect(s.track?.album == "Sample Album [demo]")
        #expect(s.track?.id == "spotify:track:0000000000000000000000")
        #expect(s.track?.artworkURL?.absoluteString == "https://i.scdn.co/image/ab67616d0000b2730000000000000000000000000")
        #expect(s.track?.duration == 123.4)
        #expect(abs(s.position - 62.989) < 0.0001)
        #expect(s.capturedAt == t0)
        #expect(s.volume == 56)
        #expect(s.shuffling == false)
        #expect(s.repeating == true)
    }

    @Test func titlesWithCommasQuotesAndUnicode() throws {
        let title = "Hello, \"World\" — 'quoted', 東京 🎧"
        let s = try #require(SpotifyController.parse(output(name: title, artist: "Sigur Rós, Björk", album: "a|b;c"), capturedAt: t0))
        #expect(s.track?.title == title)
        #expect(s.track?.artist == "Sigur Rós, Björk")
        #expect(s.track?.album == "a|b;c")
    }

    @Test func titleWithTrailingSpaceIsKept() throws {
        let s = try #require(SpotifyController.parse(output(name: "Intro  "), capturedAt: t0))
        #expect(s.track?.title == "Intro  ")
    }

    @Test func emptyAlbumAndMissingArtwork() throws {
        let s = try #require(SpotifyController.parse(output(album: "", artwork: ""), capturedAt: t0))
        #expect(s.track?.album == "")
        #expect(s.track?.artworkURL == nil)
        let m = try #require(SpotifyController.parse(output(artwork: "missing value"), capturedAt: t0))
        #expect(m.track?.artworkURL == nil)
    }

    @Test func nonHTTPArtworkIsIgnored() throws {
        let s = try #require(SpotifyController.parse(output(artwork: "file:///etc/passwd"), capturedAt: t0))
        #expect(s.track?.artworkURL == nil)
    }

    @Test func stoppedWithNoTrack() throws {
        let s = try #require(SpotifyController.parse(output(state: "stopped", name: "", artist: "", album: "",
                                                            id: "", artwork: "", durationMs: "0",
                                                            positionMs: "0", volume: "100"), capturedAt: t0))
        #expect(s.isRunning)
        #expect(s.state == .stopped)
        #expect(s.track == nil)
        #expect(s.position == 0)
        #expect(s.volume == 100)
        #expect(!s.isPlaying)
    }

    @Test func notRunningSentinel() {
        #expect(SpotifyController.parse("NOOK1\u{1F}notrunning\n", capturedAt: t0) == .notRunning)
    }

    @Test func malformedOutputIsNil() {
        #expect(SpotifyController.parse("", capturedAt: t0) == nil)
        #expect(SpotifyController.parse("playing, Song, Artist", capturedAt: t0) == nil)
        #expect(SpotifyController.parse(output().replacingOccurrences(of: "NOOK1", with: "NOPE"), capturedAt: t0) == nil)
        #expect(SpotifyController.parse(output(state: "buffering"), capturedAt: t0) == nil)
        // Too few / too many fields.
        #expect(SpotifyController.parse(["NOOK1", "playing", "x"].joined(separator: US), capturedAt: t0) == nil)
        #expect(SpotifyController.parse(output(name: "a\u{1F}b"), capturedAt: t0) == nil)
    }

    @Test func rawStateCodes() {
        #expect(SpotifyController.parse(output(state: "kPSP"), capturedAt: t0)?.state == .playing)
        #expect(SpotifyController.parse(output(state: "kPSp"), capturedAt: t0)?.state == .paused)
        #expect(SpotifyController.parse(output(state: "kPSS"), capturedAt: t0)?.state == .stopped)
    }

    @Test func numbersAreClampedAndLocaleTolerant() throws {
        let s = try #require(SpotifyController.parse(output(positionMs: "1500,5", volume: "140"), capturedAt: t0))
        #expect(abs(s.position - 1.5005) < 0.0001)
        #expect(s.volume == 100)
        let neg = try #require(SpotifyController.parse(output(positionMs: "-20", volume: "-3"), capturedAt: t0))
        #expect(neg.position == 0)
        #expect(neg.volume == 0)
        let junk = try #require(SpotifyController.parse(output(durationMs: "", positionMs: "x"), capturedAt: t0))
        #expect(junk.track?.duration == 0)
        #expect(junk.position == 0)
    }

    @Test func handlesCRLF() throws {
        let s = try #require(SpotifyController.parse(output().replacingOccurrences(of: "\n", with: "\r\n"), capturedAt: t0))
        #expect(s.repeating == true)
    }

    @Test func livePositionAdvancesFromParsedSnapshot() throws {
        let s = try #require(SpotifyController.parse(output(positionMs: "10000"), capturedAt: t0))
        #expect(abs(s.livePosition(at: t0.addingTimeInterval(5)) - 15) < 0.0001)
    }
}

@Suite struct SpotifyScriptTests {
    @Test func everyCommandIsGuardedSoItCannotLaunchSpotify() {
        let scripts = [SpotifyScript.readSource, SpotifyScript.playPause, SpotifyScript.nextTrack,
                       SpotifyScript.previousTrack, SpotifyScript.toggleShuffle, SpotifyScript.toggleRepeat,
                       SpotifyScript.seek(to: 12.5), SpotifyScript.setVolume(40)]
        for s in scripts {
            #expect(s.hasPrefix("if application \"Spotify\" is running then"))
            #expect(s.contains("with timeout of"))
        }
    }

    @Test func seekUsesDotDecimalAndClamps() {
        #expect(SpotifyScript.seek(to: 12.5).contains("set player position to 12.500"))
        #expect(SpotifyScript.seek(to: -4).contains("set player position to 0.000"))
        #expect(SpotifyScript.seek(to: .nan).contains("set player position to 0.000"))
    }

    @Test func volumeIsClamped() {
        #expect(SpotifyScript.setVolume(140).contains("set sound volume to 100"))
        #expect(SpotifyScript.setVolume(-1).contains("set sound volume to 0"))
    }
}

@Suite struct SpotifyChangeDetectionTests {
    private let track = Track(id: "a", title: "T", artist: "A", album: "B", artworkURL: nil, duration: 200)

    private func snap(_ state: PlaybackState, position: TimeInterval, at: Date, volume: Int = 50) -> PlayerSnapshot {
        PlayerSnapshot(isRunning: true, state: state, track: track, position: position,
                       capturedAt: at, volume: volume, shuffling: false, repeating: false)
    }

    @Test func resyncMatchingPredictionIsNotAChange() {
        let old = snap(.playing, position: 10, at: t0)
        let new = snap(.playing, position: 15.2, at: t0.addingTimeInterval(5))
        #expect(!SpotifyController.isMeaningfulChange(from: old, to: new))
    }

    @Test func seekInSpotifyUIIsAChange() {
        let old = snap(.playing, position: 10, at: t0)
        let new = snap(.playing, position: 90, at: t0.addingTimeInterval(5))
        #expect(SpotifyController.isMeaningfulChange(from: old, to: new))
    }

    @Test func otherFieldsAreAChange() {
        let old = snap(.playing, position: 10, at: t0)
        #expect(SpotifyController.isMeaningfulChange(from: old, to: snap(.paused, position: 10, at: t0)))
        #expect(SpotifyController.isMeaningfulChange(from: old, to: snap(.playing, position: 10, at: t0, volume: 51)))
        #expect(SpotifyController.isMeaningfulChange(from: .notRunning, to: old))
        #expect(!SpotifyController.isMeaningfulChange(from: .notRunning, to: .notRunning))
    }
}
