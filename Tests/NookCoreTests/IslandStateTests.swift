import Foundation
import Testing
@testable import NookCore

private let track = Track(id: "spotify:track:1", title: "Song", artist: "Artist", album: "Album",
                          artworkURL: nil, duration: 200)

private func snap(_ state: PlaybackState, running: Bool = true, track: Track? = track,
                  position: TimeInterval = 10, at: Date = Date(timeIntervalSince1970: 0)) -> PlayerSnapshot {
    PlayerSnapshot(isRunning: running, state: state, track: track, position: position,
                   capturedAt: at, volume: 50, shuffling: false, repeating: false)
}

@Suite struct IslandStateTests {
    @Test func priorityIsHoverThenToastThenMusic() {
        let device = AudioDevice(address: "aa", name: "AirPods", kind: .airpods)
        var s = IslandState()
        #expect(s.mode == .idle)
        s.musicVisible = true
        #expect(s.mode == .compact)
        s.toast = .connected(device)
        #expect(s.mode == .toast)
        s.hovering = true
        #expect(s.mode == .expanded)
    }

    @Test func playingIsAlwaysVisible() {
        #expect(IslandState.musicVisible(snapshot: snap(.playing), pausedSince: nil,
                                         now: Date(), hideAfter: 1))
    }

    @Test func notRunningOrNoTrackIsHidden() {
        #expect(!IslandState.musicVisible(snapshot: snap(.playing, running: false),
                                          pausedSince: nil, now: Date(), hideAfter: nil))
        #expect(!IslandState.musicVisible(snapshot: snap(.playing, track: nil),
                                          pausedSince: nil, now: Date(), hideAfter: nil))
    }

    @Test func pausedHidesAfterDelay() {
        let t0 = Date(timeIntervalSince1970: 1000)
        #expect(IslandState.musicVisible(snapshot: snap(.paused), pausedSince: t0,
                                         now: t0.addingTimeInterval(59), hideAfter: 60))
        #expect(!IslandState.musicVisible(snapshot: snap(.paused), pausedSince: t0,
                                          now: t0.addingTimeInterval(60), hideAfter: 60))
        #expect(IslandState.musicVisible(snapshot: snap(.paused), pausedSince: t0,
                                         now: t0.addingTimeInterval(99999), hideAfter: nil))
    }

    @Test func livePositionAdvancesOnlyWhilePlayingAndClamps() {
        let t0 = Date(timeIntervalSince1970: 0)
        #expect(snap(.playing, at: t0).livePosition(at: t0.addingTimeInterval(5)) == 15)
        #expect(snap(.paused, at: t0).livePosition(at: t0.addingTimeInterval(5)) == 10)
        #expect(snap(.playing, at: t0).livePosition(at: t0.addingTimeInterval(1000)) == 200)
    }

    @Test func deviceKindFromName() {
        #expect(AudioDevice.kind(forName: "Alex’s AirPods Pro") == .airpodsPro)
        #expect(AudioDevice.kind(forName: "Alex’s AirPods #2") == .airpods)
        #expect(AudioDevice.kind(forName: "AirPods Max") == .airpodsMax)
        #expect(AudioDevice.kind(forName: "Powerbeats Pro") == .beats)
        #expect(AudioDevice.kind(forName: "Keyboard") == .other)
    }

    @Test func batteryHeadlineIsLowestBud() {
        #expect(Battery(left: 80, right: 60, caseLevel: 10).headline == 60)
        #expect(Battery(single: 40).headline == 40)
        #expect(Battery().headline == nil)
    }
}

@Suite struct CompactPageTests {
    @Test func selectedClaudePageStaysEvenWhenIdleAndMusicPlays() {
        var s = IslandState(musicVisible: true, page: .claude)
        s.claudeAvailable = true
        #expect(s.compactPage == .claude)
        #expect(s.mode == .compact)
    }

    @Test func selectedMusicPageStaysWhileClaudeWorks() {
        var s = IslandState(musicVisible: true, page: .music, claudeActive: true)
        s.claudeAvailable = true
        #expect(s.compactPage == .music)
    }

    @Test func emptySelectedPageFallsBackWithoutChangingSelection() {
        var s = IslandState(musicVisible: false, page: .music, claudeActive: true)
        s.claudeAvailable = true
        #expect(s.compactPage == .claude)
        #expect(s.page == .music)
        var noClaude = IslandState(musicVisible: true, page: .claude)
        noClaude.claudeAvailable = false
        #expect(noClaude.compactPage == .music)
    }

    @Test func nothingToShowIsIdle() {
        let s = IslandState(page: .music)
        #expect(s.compactPage == nil)
        #expect(s.mode == .idle)
    }

    @Test func selectedActiveTimerWins() {
        var s = IslandState(musicVisible: true, page: .timer, claudeActive: true)
        s.claudeAvailable = true
        s.timerActive = true
        #expect(s.compactPage == .timer)
        #expect(s.mode == .compact)
    }

    @Test func inactiveTimerPageFallsBackToMusicThenClaude() {
        var s = IslandState(musicVisible: true, page: .timer, claudeActive: true)
        s.claudeAvailable = true
        #expect(s.compactPage == .music)
        s.musicVisible = false
        #expect(s.compactPage == .claude)
        #expect(s.page == .timer)
        s.claudeActive = false
        #expect(s.compactPage == nil)
    }

    @Test func emptyMusicPageFallsBackToActiveTimerBeforeClaude() {
        var s = IslandState(musicVisible: false, page: .music, claudeActive: true)
        s.timerActive = true
        #expect(s.compactPage == .timer)
        #expect(s.page == .music)
    }

    @Test func timerAlertIsAToastUnlessHovering() {
        var s = IslandState(page: .timer)
        s.timerAlert = TimerAlert(kind: .countdown, firedAt: Date(timeIntervalSince1970: 1000))
        #expect(s.mode == .toast)
        s.hovering = true
        #expect(s.mode == .expanded)
    }

    @Test func selectedActiveAssistantWins() {
        var s = IslandState(musicVisible: true, page: .assistant, claudeActive: true)
        s.claudeAvailable = true
        s.timerActive = true
        s.assistantActive = true
        #expect(s.compactPage == .assistant)
        #expect(s.mode == .compact)
    }

    @Test func idleAssistantPageFallsBackToMusicThenTimer() {
        var s = IslandState(musicVisible: true, page: .assistant)
        #expect(s.compactPage == .music)
        s.musicVisible = false
        s.timerActive = true
        #expect(s.compactPage == .timer)
        #expect(s.page == .assistant)
        s.timerActive = false
        #expect(s.compactPage == nil)
        #expect(s.mode == .idle)
    }

    @Test func activeAssistantShowsBeforeClaudeWhenSelectedPageIsEmpty() {
        var s = IslandState(musicVisible: false, page: .timer, claudeActive: true)
        s.assistantActive = true
        #expect(s.compactPage == .assistant)
        s.musicVisible = true
        #expect(s.compactPage == .music)
    }

    @Test func assistantPageIsLastAndWraps() {
        #expect(IslandPage.allCases.last == .assistant)
        #expect(IslandPage.timer.next == .assistant)
        #expect(IslandPage.assistant.next == .music)
        #expect(IslandPage.music.previous == .assistant)
    }

    @Test func onlyTheAssistantPageIsTaller() {
        for page in IslandPage.allCases where page != .assistant {
            #expect(page.expandedContentHeight == 150)
        }
        #expect(IslandPage.assistant.expandedContentHeight > IslandPage.music.expandedContentHeight)
    }

    @Test func onlyTheAssistantPillIsWider() {
        for page in IslandPage.allCases where page != .assistant {
            #expect(page.compactEarExtra == 0)
        }
        #expect(IslandPage.assistant.compactEarExtra > 0)
    }
}
