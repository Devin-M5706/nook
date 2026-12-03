import AppKit
import Foundation
import os

// Approach: NSAppleScript against Spotify.app (Apple Events, no Web API) for reads and
// commands, plus DistributedNotificationCenter "com.spotify.client.PlaybackStateChanged"
// for push updates. Never launch Spotify from start(); check NSRunningApplication first.
//
// Update flow:
//   - Push: PlaybackStateChanged (Spotify) and NSWorkspace launch/terminate trigger a
//     re-read. The notification is only a trigger; the read script is the source of truth
//     (the notification has no artwork URL).
//   - Resync: while playing, one repeating 5s timer re-reads to catch seeks made in
//     Spotify's own UI. Paused, stopped or not running: no timers at all.
//   - Commands apply an optimistic change to `snapshot` at once, send the script, then
//     re-read. Reads that started before a newer command are discarded so a stale read
//     can't flash the old state back. Volume and seek are coalesced to <= 1 send / 80ms.
//   - All scripts run on one serial background queue (AppleScriptRunner).

@MainActor
public final class SpotifyController: MediaPlayer {
    public nonisolated static let bundleIdentifier = "com.spotify.client"
    public nonisolated static let playbackStateChanged = Notification.Name("com.spotify.client.PlaybackStateChanged")

    public private(set) var snapshot: PlayerSnapshot = .notRunning
    public var onChange: ((PlayerSnapshot) -> Void)?
    /// True after Spotify refused an Apple Event with -1743 (Automation denied in
    /// System Settings > Privacy & Security > Automation). Cleared by the next successful read.
    public private(set) var automationDenied = false

    /// Seconds between resyncs while playing.
    public var resyncInterval: TimeInterval = 5

    private let log = TraceLog(category: "spotify")
    private let runner = AppleScriptRunner()
    private var started = false
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var resyncTimer: Timer?

    private var readInFlight = false
    private var readAgain = false
    /// Bumped by every optimistic update; reads begun under an older value are dropped.
    private var commandGeneration = 0

    private lazy var volumeSender = Coalescer<Int>(interval: 0.08) { [weak self] v in
        self?.send(SpotifyScript.setVolume(v), cache: false, command: "setVolume")
    }
    private lazy var seekSender = Coalescer<TimeInterval>(interval: 0.08) { [weak self] s in
        self?.send(SpotifyScript.seek(to: s), cache: false, command: "seek")
    }

    public init() {}

    /// Pure parser for the read script's output; see `SpotifyScript.parse`.
    public nonisolated static func parse(_ output: String, capturedAt: Date) -> PlayerSnapshot? {
        SpotifyScript.parse(output, capturedAt: capturedAt)
    }

    /// Whether Spotify is running right now. Checked before every script so a
    /// `tell application "Spotify"` can never launch it.
    public static var isSpotifyRunning: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .contains { !$0.isTerminated }
    }

    // MARK: Lifecycle

    public func start() {
        guard !started else { return }
        started = true

        let dnc = DistributedNotificationCenter.default()
        let t1 = dnc.addObserver(forName: Self.playbackStateChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIfAllowed() }
        }
        observers.append((dnc, t1))

        let ws = NSWorkspace.shared.notificationCenter
        let t2 = ws.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let isSpotify = Self.isSpotify(note)
            MainActor.assumeIsolated {
                guard isSpotify, let self else { return }
                // Spotify's scripting isn't ready the instant it launches.
                self.log.debug("Spotify launched")
                self.after(1.5) { $0.refreshIfAllowed() }
            }
        }
        observers.append((ws, t2))
        let t3 = ws.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let isSpotify = Self.isSpotify(note)
            MainActor.assumeIsolated {
                guard isSpotify, let self else { return }
                self.log.debug("Spotify terminated")
                self.volumeSender.cancel()
                self.seekSender.cancel()
                self.setSnapshot(.notRunning)
            }
        }
        observers.append((ws, t3))

        if Self.isSpotifyRunning { refresh() } else { setSnapshot(.notRunning) }
    }

    public func stop() {
        started = false
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        resyncTimer?.invalidate()
        resyncTimer = nil
        volumeSender.cancel()
        seekSender.cancel()
    }

    // MARK: Reading

    /// Re-read everything from Spotify now. Sets `.notRunning` (and sends nothing) if it
    /// isn't running.
    public func refresh() {
        guard Self.isSpotifyRunning else {
            setSnapshot(.notRunning)
            return
        }
        if readInFlight {
            readAgain = true
            return
        }
        readInFlight = true
        let generation = commandGeneration
        let span = Trace.span("spotify.read")
        runner.run(SpotifyScript.readSource, cache: true) { [weak self] result in
            span.end(error: Self.describe(result))
            guard let self else { return }
            self.readInFlight = false
            self.handleRead(result, generation: generation)
            if self.readAgain {
                self.readAgain = false
                self.refresh()
            }
        }
    }

    /// Automatic triggers (notifications, timer) don't retry once Automation is denied:
    /// that only spams the log. User actions still try once.
    private func refreshIfAllowed() {
        guard started else { return }
        if automationDenied {
            if !Self.isSpotifyRunning { setSnapshot(.notRunning) }
            return
        }
        refresh()
    }

    private func handleRead(_ result: Result<String, AppleScriptRunner.Failure>, generation: Int) {
        switch result {
        case .success(let output):
            if automationDenied { log.info("Automation access to Spotify granted") }
            automationDenied = false
            guard let parsed = Self.parse(output, capturedAt: Date()) else {
                log.error("Unparseable Spotify read (\(output.count) chars)", ["chars": .int(output.count)])
                return
            }
            // A command was issued (or a slider value is waiting) since this read began:
            // its confirming read will follow, so don't flash the old state back.
            guard generation == commandGeneration, !volumeSender.hasPending, !seekSender.hasPending else { return }
            setSnapshot(parsed)
        case .failure(let failure):
            handle(failure)
            if !Self.isSpotifyRunning { setSnapshot(.notRunning) }
        }
    }

    private func handle(_ failure: AppleScriptRunner.Failure) {
        switch failure {
        case .notPermitted:
            if !automationDenied {
                log.error("Automation access to Spotify denied (-1743). Enable it in System Settings > Privacy & Security > Automation.")
            }
            automationDenied = true
        case .compile(let code, let message):
            log.error("AppleScript compile failed (\(code)): \(message)", ["applescript.code": .int(code)])
        case .execute(let code, let message):
            log.notice("AppleScript failed (\(code)): \(message)", ["applescript.code": .int(code)])
        }
    }

    private func setSnapshot(_ new: PlayerSnapshot) {
        if Self.isMeaningfulChange(from: snapshot, to: new) {
            snapshot = new
            updateResyncTimer()
            onChange?(new)
        } else {
            updateResyncTimer()
        }
    }

    /// A resync that only confirms the playhead is where we predicted isn't a change;
    /// skipping it keeps SwiftUI from re-rendering every 5s.
    public nonisolated static func isMeaningfulChange(from old: PlayerSnapshot, to new: PlayerSnapshot) -> Bool {
        var a = old, b = new
        a.position = 0; a.capturedAt = .distantPast
        b.position = 0; b.capturedAt = .distantPast
        if a != b { return true }
        if old.track == nil { return false }
        let predicted = old.livePosition(at: new.capturedAt)
        return abs(predicted - new.position) > 0.75
    }

    private func updateResyncTimer() {
        if started && snapshot.isPlaying {
            guard resyncTimer == nil else { return }
            let timer = Timer(timeInterval: resyncInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshIfAllowed() }
            }
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
            resyncTimer = timer
        } else if let timer = resyncTimer {
            timer.invalidate()
            resyncTimer = nil
        }
    }

    // MARK: Commands

    public func playPause() {
        guard Self.isSpotifyRunning else { return }
        optimistic { s, now in
            guard s.track != nil else { return }
            if s.state == .playing {
                s.position = s.livePosition(at: now)
                s.state = .paused
            } else {
                s.state = .playing
            }
            s.capturedAt = now
        }
        send(SpotifyScript.playPause, cache: true, command: "playPause")
    }

    public func next() {
        guard Self.isSpotifyRunning else { return }
        optimistic { s, now in s.position = 0; s.capturedAt = now }
        send(SpotifyScript.nextTrack, cache: true, command: "nextTrack")
        // New metadata can lag the command; one extra read (not a timer loop).
        after(0.6) { $0.refresh() }
    }

    public func previous() {
        guard Self.isSpotifyRunning else { return }
        optimistic { s, now in s.position = 0; s.capturedAt = now }
        send(SpotifyScript.previousTrack, cache: true, command: "previousTrack")
        after(0.6) { $0.refresh() }
    }

    public func seek(to seconds: TimeInterval) {
        guard Self.isSpotifyRunning else { return }
        let target = max(0, seconds.isFinite ? seconds : 0)
        optimistic { s, now in
            s.position = min(target, s.track?.duration ?? target)
            s.capturedAt = now
        }
        seekSender.submit(target)
    }

    public func setVolume(_ volume: Int) {
        guard Self.isSpotifyRunning else { return }
        let v = min(100, max(0, volume))
        optimistic { s, _ in s.volume = v }
        volumeSender.submit(v)
    }

    public func toggleShuffle() {
        guard Self.isSpotifyRunning else { return }
        optimistic { s, _ in s.shuffling.toggle() }
        send(SpotifyScript.toggleShuffle, cache: true, command: "toggleShuffle")
    }

    public func toggleRepeat() {
        guard Self.isSpotifyRunning else { return }
        optimistic { s, _ in s.repeating.toggle() }
        send(SpotifyScript.toggleRepeat, cache: true, command: "toggleRepeat")
    }

    /// The only place Nook may launch Spotify: the user asked for it.
    public func openApp() {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleIdentifier)
            .first(where: { !$0.isTerminated }) {
            app.activate()
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIdentifier) else {
            log.notice("Spotify is not installed")
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        let log = self.log
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            if let error { log.error("Could not open Spotify: \(error.localizedDescription)") }
        }
    }

    // MARK: Helpers

    private func optimistic(_ mutate: (inout PlayerSnapshot, Date) -> Void) {
        commandGeneration += 1
        guard snapshot.isRunning else { return }
        var s = snapshot
        mutate(&s, Date())
        if s != snapshot {
            snapshot = s
            updateResyncTimer()
            onChange?(s)
        }
    }

    private func send(_ source: String, cache: Bool, command: String) {
        guard Self.isSpotifyRunning else { return }
        let span = Trace.span("spotify.command", attributes: ["command": .string(command)])
        runner.run(source, cache: cache) { [weak self] result in
            span.end(error: Self.describe(result))
            guard let self else { return }
            if case .failure(let failure) = result { self.handle(failure) }
            self.refresh()
        }
    }

    /// A span's error text for a failed script, nil on success.
    private nonisolated static func describe(_ result: Result<String, AppleScriptRunner.Failure>) -> String? {
        guard case .failure(let failure) = result else { return nil }
        switch failure {
        case .notPermitted: return "automation not permitted (-1743)"
        case .compile(let code, _): return "compile failed (\(code))"
        case .execute(let code, _): return "execute failed (\(code))"
        }
    }

    /// One-shot delayed action, ignored after stop().
    private func after(_ seconds: TimeInterval, _ action: @escaping @MainActor (SpotifyController) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.started else { return }
                action(self)
            }
        }
    }

    private nonisolated static func isSpotify(_ note: Notification) -> Bool {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        return app?.bundleIdentifier == bundleIdentifier
    }
}
