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

    // MARK: Island
    private(set) var state = IslandState()
    var mode: IslandMode { state.mode }
    var metrics: IslandMetrics

    // MARK: Settings (mirrored from UserDefaults by SettingsStore)
    var hidePausedAfter: TimeInterval? = 10 * 60
    var showDeviceToasts = true
    var toastDuration: TimeInterval = 3.5

    @ObservationIgnored private var player: (any MediaPlayer)?
    @ObservationIgnored private let artworkLoader = ArtworkLoader()
    @ObservationIgnored private var pausedSince: Date?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var pauseTimer: Task<Void, Never>?
    @ObservationIgnored private var artworkURL: URL?

    init(metrics: IslandMetrics) {
        self.metrics = metrics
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
        withAnimation(IslandAnimation.morph) { state.toast = event }
        toastTask?.cancel()
        let duration = toastDuration
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self else { return }
            if self.state.toast == event {
                withAnimation(IslandAnimation.morph) { self.state.toast = nil }
            }
        }
    }

    /// Update the toast's device in place (battery usually arrives a moment after connect).
    func updateToastDevice(_ device: AudioDevice) {
        guard let toast = state.toast, toast.device.address == device.address else { return }
        state.toast = toast.isConnect ? .connected(device) : .disconnected(device)
    }

    func setHovering(_ hovering: Bool) {
        guard state.hovering != hovering else { return }
        withAnimation(IslandAnimation.morph) { state.hovering = hovering }
    }

    func setMetrics(_ m: IslandMetrics) {
        guard m != metrics else { return }
        metrics = m
    }

    /// For offline snapshot rendering only (no Spotify involved).
    func setPreview(artwork: NSImage?, accent: Color, hovering: Bool = false, toast: DeviceEvent? = nil) {
        self.artwork = artwork
        self.accent = accent
        state.hovering = hovering
        state.toast = toast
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
