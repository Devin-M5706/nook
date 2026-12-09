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
    /// "Session finished" toast. Shares the `.toast` mode with device toasts; the most
    /// recent one wins (the model clears the other when it sets one).
    public var claudeToast: ClaudeSession?
    /// Which page the expanded island shows, and which live activity compact prefers.
    public var page: IslandPage
    /// At least one Claude Code session is working right now.
    public var claudeActive: Bool
    /// Opened by a tap or hotkey rather than the cursor: stays open for a moment even
    /// though the cursor isn't over it.
    public var peeking: Bool = false
    /// Claude Code is installed (its page always has something to show: the critter
    /// and token counts), so selecting the Claude page keeps a compact pill up.
    public var claudeAvailable: Bool = false
    /// A timer is running, paused part-way, or ringing: the Timer page has a live
    /// activity to show in the compact pill.
    public var timerActive: Bool = false
    /// Which section the Claude page shows: Claude Code usage, or the assistant answering
    /// with Gemini or Grok. Kept while on other pages, so returning finds it as it was.
    public var claudeSection: ClaudePageSection = .claude
    /// The assistant is listening, thinking or answering: the Claude page has a live
    /// activity (the assistant pill) whichever section it shows.
    public var assistantActive: Bool = false
    /// A timer finished and is ringing. Shown as a toast (mode `.toast`) until dismissed.
    public var timerAlert: TimerAlert?
    /// "Nook v0.4.57 is out": the version string of a newly found update. A toast.
    public var updateToast: String?

    public init(musicVisible: Bool = false, hovering: Bool = false, toast: DeviceEvent? = nil,
                claudeToast: ClaudeSession? = nil, page: IslandPage = .music, claudeActive: Bool = false) {
        self.musicVisible = musicVisible
        self.hovering = hovering
        self.toast = toast
        self.claudeToast = claudeToast
        self.page = page
        self.claudeActive = claudeActive
    }

    public var mode: IslandMode {
        if hovering { return .expanded }
        if toast != nil || claudeToast != nil || timerAlert != nil || updateToast != nil { return .toast }
        if compactPage != nil { return .compact }
        return .idle
    }

    /// What the compact pill shows. The selected page stays put until it's switched
    /// again: Claude whenever Claude Code is installed or the assistant is busy, music
    /// whenever there's a track to show, the timer whenever one is active. Only if the
    /// selected page has nothing at all does another show (without changing the selection),
    /// in this order: music, then an active timer, then a busy assistant (on the Claude
    /// page), then a working Claude session. nil means nothing to show.
    public var compactPage: IslandPage? {
        switch page {
        case .claude where claudeAvailable || assistantActive: return .claude
        case .music where musicVisible: return .music
        case .timer where timerActive: return .timer
        default: break
        }
        if musicVisible { return .music }
        if timerActive { return .timer }
        if assistantActive || claudeActive { return .claude }
        return nil
    }

    /// The expanded island shows the assistant: the Claude page on Gemini or Grok.
    public var showsAssistant: Bool { page == .claude && claudeSection.isAssistant }

    /// The compact pill is the assistant's ("Listening…") rather than Claude Code's: a
    /// busy assistant takes over the Claude page's pill.
    public var compactShowsAssistant: Bool { compactPage == .claude && assistantActive }

    /// The island's size knobs right now. Expanded, the assistant sections are taller;
    /// compact, the assistant pill is wider. Everything else is the original island.
    public var layout: IslandLayout {
        IslandLayout(
            expandedContentHeight: (showsAssistant ? IslandLayout.assistant : .standard).expandedContentHeight,
            compactEarExtra: (compactShowsAssistant ? IslandLayout.assistant : .standard).compactEarExtra)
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
