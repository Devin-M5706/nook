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

    @Test func busyAssistantOnClaudePageShowsItsPill() {
        var s = IslandState(musicVisible: true, page: .claude, claudeActive: true)
        s.claudeAvailable = true
        s.timerActive = true
        #expect(s.compactPage == .claude)
        #expect(!s.compactShowsAssistant)
        s.assistantActive = true
        #expect(s.compactPage == .claude)
        #expect(s.compactShowsAssistant)
        #expect(s.mode == .compact)
    }

    @Test func busyAssistantKeepsClaudePageCompactEvenWithoutClaudeCode() {
        var s = IslandState(musicVisible: true, page: .claude)
        s.claudeAvailable = false
        #expect(s.compactPage == .music)
        s.assistantActive = true
        #expect(s.compactPage == .claude)
        #expect(s.compactShowsAssistant)
    }

    @Test func idleAssistantWithoutClaudeCodeFallsBackToMusicThenTimer() {
        var s = IslandState(musicVisible: true, page: .claude)
        s.claudeSection = .grok
        #expect(s.compactPage == .music)
        s.musicVisible = false
        s.timerActive = true
        #expect(s.compactPage == .timer)
        #expect(s.page == .claude)
        s.timerActive = false
        #expect(s.compactPage == nil)
        #expect(s.mode == .idle)
    }

    @Test func busyAssistantShowsOnClaudePillWhenSelectedPageIsEmpty() {
        var s = IslandState(musicVisible: false, page: .timer)
        s.assistantActive = true
        #expect(s.compactPage == .claude)
        #expect(s.compactShowsAssistant)
        s.musicVisible = true
        #expect(s.compactPage == .music)
        #expect(!s.compactShowsAssistant)
    }

    @Test func workingClaudeWithIdleAssistantShowsClaudePill() {
        let s = IslandState(musicVisible: false, page: .timer, claudeActive: true)
        #expect(s.compactPage == .claude)
        #expect(!s.compactShowsAssistant)
    }

    @Test func threePagesThatWrap() {
        #expect(IslandPage.allCases == [.music, .claude, .timer])
        #expect(IslandPage.timer.next == .music)
        #expect(IslandPage.music.previous == .timer)
        #expect(IslandPage.music.next == .claude)
    }
}

@Suite struct ClaudePageSectionTests {
    @Test func sectionsInPickerOrder() {
        #expect(ClaudePageSection.allCases == [.claude, .gemini, .grok])
    }

    @Test func assistantSectionsMapToProvidersAndBack() {
        #expect(ClaudePageSection.claude.provider == nil)
        #expect(!ClaudePageSection.claude.isAssistant)
        for provider in AssistantProvider.allCases {
            let section = ClaudePageSection(provider: provider)
            #expect(section.provider == provider)
            #expect(section.isAssistant)
            #expect(section.displayName == provider.displayName)
        }
        #expect(ClaudePageSection(provider: .gemini) == .gemini)
        #expect(ClaudePageSection(provider: .grok) == .grok)
        #expect(ClaudePageSection.claude.displayName == "Claude")
    }

    @Test func freshStateStartsOnTheClaudeSection() {
        #expect(IslandState().claudeSection == .claude)
    }

    @Test func onlyClaudePageAssistantSectionsAreTaller() {
        var s = IslandState(page: .claude)
        s.hovering = true
        #expect(s.layout == .standard)
        #expect(s.layout.expandedContentHeight == 150)
        for section in [ClaudePageSection.gemini, .grok] {
            s.claudeSection = section
            #expect(s.showsAssistant)
            #expect(s.layout.expandedContentHeight == IslandLayout.assistant.expandedContentHeight)
            #expect(s.layout.expandedContentHeight > 150)
        }
        // The section is kept on other pages, but they keep the original height.
        for page in [IslandPage.music, .timer] {
            s.page = page
            #expect(!s.showsAssistant)
            #expect(s.layout.expandedContentHeight == 150)
        }
    }

    @Test func onlyTheBusyAssistantPillIsWider() {
        var s = IslandState(musicVisible: true, page: .claude)
        s.claudeAvailable = true
        s.claudeSection = .gemini
        #expect(s.layout.compactEarExtra == 0)
        s.assistantActive = true
        #expect(s.layout.compactEarExtra == IslandLayout.assistant.compactEarExtra)
        #expect(s.layout.compactEarExtra > 0)
        s.page = .music
        #expect(s.layout.compactEarExtra == 0)
    }
}
