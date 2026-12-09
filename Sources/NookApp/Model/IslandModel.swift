import AppKit
import NookCore
import Observation
import SwiftUI

/// The single observable source of truth the SwiftUI views read. Views never talk to
/// Spotify or Bluetooth directly; they read this and call its intent methods.
@MainActor
@Observable
final class IslandModel {
    // MARK: Player
    private(set) var snapshot: PlayerSnapshot = .notRunning
    private(set) var artwork: NSImage?
    /// Accent sampled from the artwork; white when unknown.
    private(set) var accent: Color = .white

    // MARK: Devices
    private(set) var connectedDevices: [AudioDevice] = []
    private(set) var outputDeviceName: String?

    // MARK: Claude
    private(set) var claude: ClaudeSnapshot = .empty

    // MARK: Timer
    let timer: TimerModel

    // MARK: Assistant
    let assistant: AssistantModel

    #if !APP_STORE
    // MARK: Updates
    /// Drives the expanded island's update pill. Views observe the controller directly.
    @ObservationIgnored var updater: UpdateController?
    #endif

    /// The island's right-click menu is up: stay open while the cursor is on the menu.
    @ObservationIgnored var contextMenuOpen = false

    // MARK: Island
    private(set) var state = IslandState() {
        didSet { if state.mode != oldValue.mode { traceModeChange(from: oldValue.mode) } }
    }
    var page: IslandPage { state.page }
    /// The last page switch went forward (next, swipe left, a dot to the right). Pages
    /// slide in from the trailing edge going forward and from the leading edge going back.
    private(set) var pageForward = true
    /// The last Claude-page section switch went forward (Claude → Gemini → Grok).
    private(set) var sectionForward = true
    var mode: IslandMode { state.mode }
    var claudeSection: ClaudePageSection { state.claudeSection }
    var metrics: IslandMetrics

    // MARK: Settings (mirrored from UserDefaults by SettingsStore)
    var hidePausedAfter: TimeInterval? = 10 * 60
    var showDeviceToasts = true
    var toastDuration: TimeInterval = 3.5
    var showClaudeFinishedToasts = true
    /// System sound played when a Claude session finishes; nil = silent.
    var claudeFinishedSound: String? = "Tink"

    @ObservationIgnored private var player: (any MediaPlayer)?
    @ObservationIgnored private let artworkLoader = ArtworkLoader()
    @ObservationIgnored private var pausedSince: Date?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var peekTask: Task<Void, Never>?
    @ObservationIgnored private var pauseTimer: Task<Void, Never>?
    @ObservationIgnored private var artworkURL: URL?
    /// Open while the island shows anything but idle, so traces show how long each
    /// expanded / toast / compact stretch lasted.
    @ObservationIgnored private var modeSpan: Span?
    @ObservationIgnored private let log = TraceLog(category: "island")
    @ObservationIgnored private var claudeBeepThrottle = BeepThrottle()
    /// Held so the finished-session beep isn't deallocated mid-play.
    @ObservationIgnored private var claudeFinishedPlayer: NSSound?

    init(metrics: IslandMetrics, timer: TimerModel? = nil, assistant: AssistantModel? = nil) {
        self.metrics = metrics
        self.timer = timer ?? TimerModel()
        self.assistant = assistant ?? AssistantModel()
        state.assistantActive = self.assistant.isActive
        self.assistant.onActiveChange = { [weak self] active in
            guard let self, self.state.assistantActive != active else { return }
            withAnimation(IslandAnimation.morph) { self.state.assistantActive = active }
        }
        // A finished answer or a permission notice stays readable for a moment even if
        // the cursor isn't on the island (it was opened by the talk hotkey).
        self.assistant.onSettled = { [weak self] in
            guard let self, self.state.showsAssistant else { return }
            self.holdOpen(for: Self.assistantLinger)
        }
        state.timerActive = self.timer.isActive
        self.timer.onActiveChange = { [weak self] active in
            guard let self, self.state.timerActive != active else { return }
            withAnimation(IslandAnimation.morph) { self.state.timerActive = active }
        }
        // A ringing timer is a toast that stays up until the timer says it's done
        // (ring period over, dismissed, or hovered), not for `toastDuration`.
        self.timer.onAlert = { [weak self] alert in
            guard let self else { return }
            if let alert {
                self.toastTask?.cancel()
                withAnimation(IslandAnimation.morph) {
                    self.state.toast = nil
                    self.state.claudeToast = nil
                    self.state.timerAlert = alert
                }
            } else if self.state.timerAlert != nil {
                withAnimation(IslandAnimation.morph) { self.state.timerAlert = nil }
            }
        }
    }

    // MARK: Wiring (called by AppDelegate)

    func attach(player: any MediaPlayer) {
        self.player = player
        player.onChange = { [weak self] snap in self?.apply(snapshot: snap) }
        apply(snapshot: player.snapshot)
    }

    func apply(snapshot new: PlayerSnapshot) {
        let wasPlaying = snapshot.isPlaying
        snapshot = new
        if new.isPlaying {
            pausedSince = nil
        } else if wasPlaying || pausedSince == nil {
            pausedSince = Date()
        }
        refreshMusicVisibility()
        schedulePauseHide()
        loadArtworkIfNeeded(new.track?.artworkURL)
    }

    func apply(devices: [AudioDevice]) {
        connectedDevices = devices
    }

    func apply(outputDeviceName name: String?) {
        outputDeviceName = name
    }

    func handle(deviceEvent event: DeviceEvent) {
        guard showDeviceToasts else { return }
        showToast {
            $0.claudeToast = nil
            $0.toast = event
        } isCurrent: { $0.toast == event } clear: { $0.toast = nil }
    }

    func apply(claude new: ClaudeSnapshot) {
        claude = new
        if state.claudeActive != new.isActive || state.claudeAvailable != new.available {
            withAnimation(IslandAnimation.morph) {
                state.claudeActive = new.isActive
                state.claudeAvailable = new.available
            }
        }
    }

    /// A Claude Code session finished its turn and is waiting for you.
    func handle(claudeFinished session: ClaudeSession) {
        playClaudeFinishedSound()
        guard showClaudeFinishedToasts else { return }
        showToast {
            $0.toast = nil
            $0.claudeToast = session
        } isCurrent: { $0.claudeToast == session } clear: { $0.claudeToast = nil }
    }

    /// Beeps for a finished session, unless sound is off, a timer alert is ringing (the
    /// two would clash), or another session beeped moments ago.
    private func playClaudeFinishedSound() {
        guard let name = claudeFinishedSound, state.timerAlert == nil,
              claudeBeepThrottle.shouldFire(at: Date()) else { return }
        claudeFinishedPlayer = SoundPlayer.play(name)
    }

    /// A newer Nook was found: a short toast (the menu and Settings keep offering it).
    func handle(updateAvailable version: String) {
        showToast {
            $0.toast = nil
            $0.claudeToast = nil
            $0.updateToast = version
        } isCurrent: { $0.updateToast == version } clear: { $0.updateToast = nil }
    }

    // MARK: Pages

    /// - Parameter forward: the direction of travel; nil compares page order.
    func setPage(_ page: IslandPage, forward: Bool? = nil) {
        guard state.page != page else { return }
        let leavingAssistant = state.showsAssistant
        let all = IslandPage.allCases
        pageForward = forward ?? (all.firstIndex(of: page)! > all.firstIndex(of: state.page)!)
        withAnimation(IslandAnimation.morph) { state.page = page }
        // Leaving the assistant abandons its turn: nobody is looking at the answer.
        // (After the switch, so the assistant settling doesn't hold the island open.)
        if leavingAssistant { assistant.cancel() }
    }

    func nextPage() { setPage(state.page.next, forward: true) }

    /// Switch the Claude page's section. Picking Gemini or Grok picks the provider (and
    /// remembers it as the last used, via `AssistantModel.onProviderChange`). Like leaving
    /// the Claude page, switching away from an assistant section, or between Gemini and
    /// Grok, abandons a turn in flight. The island's height animates with the switch.
    func setClaudeSection(_ section: ClaudePageSection) {
        guard state.claudeSection != section else { return }
        let all = ClaudePageSection.allCases
        sectionForward = all.firstIndex(of: section)! > all.firstIndex(of: state.claudeSection)!
        withAnimation(IslandAnimation.morph) { state.claudeSection = section }
        if let provider = section.provider {
            assistant.selectProvider(provider)  // cancels if the provider changed
        } else {
            assistant.cancel()
        }
    }

    /// The provider was changed elsewhere (Settings): an assistant section follows it so
    /// the section shown is always the provider that answers. The Claude section stays.
    func providerChanged(to provider: AssistantProvider) {
        guard state.claudeSection.isAssistant, state.claudeSection.provider != provider else { return }
        let section = ClaudePageSection(provider: provider)
        sectionForward = section == .grok
        withAnimation(IslandAnimation.morph) { state.claudeSection = section }
    }

    /// Open the island briefly without a hover (after a tap or hotkey) so the page
    /// switch is visible. If the cursor is already over it, it's a real hover: no-op.
    func peek(for seconds: TimeInterval = 1.6) {
        peekTask?.cancel()
        if state.hovering && !state.peeking { return }
        withAnimation(IslandAnimation.morph) {
            state.peeking = true
            state.hovering = true
        }
        peekTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            // Clearing the flag lets HoverTracker collapse it, unless the cursor has
            // moved onto the island in the meantime.
            self.state.peeking = false
        }
    }
    func previousPage() { setPage(state.page.previous, forward: false) }

    /// How long the island stays open after an assistant turn ends or a notice appears.
    static let assistantLinger: TimeInterval = 5

    /// Talk hotkey: switch to the Claude page's section for the last-used provider
    /// (Gemini or Grok) and open the island without a hover. It stays open while the
    /// assistant is busy (see `keepsOpen`), then lingers briefly.
    func showAssistant() {
        setPage(.claude)
        setClaudeSection(ClaudePageSection(provider: assistant.provider))
        peek(for: 1.6)
    }

    /// Keep an already-open island open for `seconds` even if the cursor isn't over it.
    func holdOpen(for seconds: TimeInterval) {
        guard state.hovering else { return }
        peekTask?.cancel()
        state.peeking = true
        peekTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.state.peeking = false
        }
    }

    /// The expanded island must not collapse when the cursor leaves: the assistant is
    /// listening or answering, or its text field has the keyboard; or its right-click menu
    /// is open.
    var keepsOpen: Bool { contextMenuOpen || (state.showsAssistant && assistant.holdsIslandOpen) }

    private func showToast(_ set: (inout IslandState) -> Void,
                           isCurrent: @escaping (IslandState) -> Bool,
                           clear: @escaping (inout IslandState) -> Void) {
        withAnimation(IslandAnimation.morph) { set(&state) }
        toastTask?.cancel()
        let duration = toastDuration
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self else { return }
            if isCurrent(self.state) {
                withAnimation(IslandAnimation.morph) { clear(&self.state) }
            }
        }
    }

    /// Update the toast's device in place (battery usually arrives a moment after connect).
    func updateToastDevice(_ device: AudioDevice) {
        guard let toast = state.toast, toast.device.address == device.address else { return }
        state.toast = toast.isConnect ? .connected(device) : .disconnected(device)
    }

    func setHovering(_ hovering: Bool) {
        if !hovering { state.peeking = false }
        // Hovering a ringing timer silences it and opens on the Timer page's "Time's up".
        if hovering, state.timerAlert != nil {
            timer.stopRinging()
            setPage(.timer)
        }
        guard state.hovering != hovering else { return }
        withAnimation(IslandAnimation.morph) { state.hovering = hovering }
    }

    func setMetrics(_ m: IslandMetrics) {
        guard m != metrics else { return }
        metrics = m
    }

    /// For offline snapshot rendering only (no Spotify involved).
    func setPreview(artwork: NSImage?, accent: Color, hovering: Bool = false, toast: DeviceEvent? = nil,
                    page: IslandPage = .music, claude: ClaudeSnapshot? = nil, claudeToast: ClaudeSession? = nil,
                    timerActive: Bool = false, timerAlert: TimerAlert? = nil, assistantActive: Bool = false,
                    claudeSection: ClaudePageSection = .claude) {
        self.artwork = artwork
        self.accent = accent
        state.hovering = hovering
        state.toast = toast
        state.page = page
        state.claudeToast = claudeToast
        state.timerActive = timerActive
        state.timerAlert = timerAlert
        state.assistantActive = assistantActive
        state.claudeSection = claudeSection
        if let claude {
            self.claude = claude
            state.claudeActive = claude.isActive
            state.claudeAvailable = claude.available
        }
    }

    // MARK: Intents (called by views)

    func playPause() { player?.playPause() }
    func next() { player?.next() }
    func previous() { player?.previous() }
    func seek(to seconds: TimeInterval) { player?.seek(to: seconds) }
    func setVolume(_ volume: Int) { player?.setVolume(volume) }
    func toggleShuffle() { player?.toggleShuffle() }
    func toggleRepeat() { player?.toggleRepeat() }
    func openSpotify() { player?.openApp() }

    // MARK: Private

    private func refreshMusicVisibility() {
        let visible = IslandState.musicVisible(snapshot: snapshot, pausedSince: pausedSince,
                                               now: Date(), hideAfter: hidePausedAfter)
        if visible != state.musicVisible {
            withAnimation(IslandAnimation.morph) { state.musicVisible = visible }
        }
    }

    private func schedulePauseHide() {
        pauseTimer?.cancel()
        guard let hideAfter = hidePausedAfter, let since = pausedSince, state.musicVisible else { return }
        let remaining = hideAfter - Date().timeIntervalSince(since)
        pauseTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0.1, remaining)))
            guard !Task.isCancelled else { return }
            self?.refreshMusicVisibility()
        }
    }

    private func traceModeChange(from old: IslandMode) {
        modeSpan?.end()
        let mode = state.mode
        log.debug("mode \(old) -> \(mode)", ["island.mode": .string("\(mode)"),
                                               "island.previous_mode": .string("\(old)")])
        switch mode {
        case .idle: modeSpan = nil
        case .compact: modeSpan = Trace.span("island.compact", attributes: ["page": .string("\(state.page)")])
        case .toast: modeSpan = Trace.span("island.toast", attributes: ["claude": .bool(state.claudeToast != nil),
                                                                      "timer": .bool(state.timerAlert != nil)])
        case .expanded: modeSpan = Trace.span("island.expanded", attributes: ["peek": .bool(state.peeking),
                                                                            "page": .string("\(state.page)")])
        }
    }

    private func loadArtworkIfNeeded(_ url: URL?) {
        guard url != artworkURL else { return }
        artworkURL = url
        guard let url else {
            artwork = nil
            accent = .white
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let image = await self.artworkLoader.image(for: url)
            guard self.artworkURL == url else { return }
            withAnimation(.easeInOut(duration: 0.3)) {
                self.artwork = image
                if let image, let c = ArtworkLoader.accentColor(of: image) {
                    self.accent = Color(nsColor: c)
                } else {
                    self.accent = .white
                }
            }
        }
    }
}

/// The animation vocabulary. Dynamic-Island feel: a quick, slightly bouncy spring for
/// the shape morph, and content that fades/blur-scales in after the shape has moved.
enum IslandAnimation {
    static let morph = Animation.spring(response: 0.42, dampingFraction: 0.78)
    static let content = Animation.spring(response: 0.35, dampingFraction: 0.9).delay(0.06)
}
