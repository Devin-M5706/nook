import AppKit
import NookCore
import Observation

/// Owns the Timer page's `TimerEngine`: ticks it once a second while it runs, rings when
/// it finishes, and saves it so a running timer survives a relaunch. Views read `engine`,
/// `now` and `alert`, and call the intent methods; nothing else touches the engine.
@MainActor
@Observable
final class TimerModel {
    private(set) var engine: TimerEngine
    /// Advanced on every tick so views showing the time redraw.
    private(set) var now: Date = Date()
    /// Ringing (or rung and not yet dismissed).
    private(set) var alert: TimerAlert?

    // MARK: Settings (mirrored from SettingsStore)
    /// System sound name (NSSound(named:)), nil = silent.
    var soundName: String? = "Glass"
    /// How long the alarm keeps ringing unless dismissed.
    var ringSeconds: TimeInterval = 10

    /// Running, paused part-way, or ringing.
    var isActive: Bool { engine.hasStarted || alert != nil }

    // MARK: Hooks (set by IslandModel)
    @ObservationIgnored var onActiveChange: ((Bool) -> Void)?
    @ObservationIgnored var onAlert: ((TimerAlert?) -> Void)?

    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var ringTask: Task<Void, Never>?
    @ObservationIgnored private var sound: NSSound?
    /// Open from start until pause, finish or reset.
    @ObservationIgnored private var sessionSpan: Span?
    @ObservationIgnored private var lastActive = false
    @ObservationIgnored private let log = TraceLog(category: "timer")

    static let engineKey = "timerEngine"

    /// - Parameter defaults: where the running timer is saved; nil = don't persist
    ///   (snapshots, tests).
    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        if let data = defaults?.data(forKey: Self.engineKey),
           let saved = try? JSONDecoder().decode(TimerEngine.self, from: data) {
            self.engine = saved
        } else {
            self.engine = TimerEngine()
        }
        lastActive = isActive
        // A timer that was running keeps running. If its end passed while Nook was
        // closed, the first tick reports `.finished` and it rings once.
        if engine.isRunning {
            syncSpan()
            scheduleTicking()
        }
    }

    // MARK: Intents

    func select(_ kind: TimerKind) {
        clearAlert()
        endSpan(finished: false)
        engine.select(kind)
        stamp()
        changed()
    }

    func toggle() {
        if engine.isRunning { pause() } else { start() }
    }

    func start() {
        clearAlert()
        engine.start(now: stamp())
        changed()
    }

    func pause() {
        endSpan(finished: false)
        engine.pause(now: stamp())
        changed()
    }

    func reset() {
        clearAlert()
        endSpan(finished: false)
        engine.reset()
        stamp()
        changed()
    }

    func add(seconds: TimeInterval) {
        engine.add(seconds: seconds, now: stamp())
        changed()
    }

    func setCountdown(minutes: Int) {
        clearAlert()
        endSpan(finished: false)
        if engine.kind != .countdown { engine.select(.countdown) }
        engine.setDuration(TimeInterval(minutes) * 60)
        stamp()
        changed()
    }

    func lap() {
        engine.lap(now: stamp())
        changed()
    }

    func skipPhase() {
        clearAlert()
        endSpan(finished: false)
        engine.skipPhase(now: stamp())
        changed()
    }

    func setConfig(_ config: PomodoroConfig) {
        guard engine.config != config else { return }
        engine.config = config
        // Not started: show the new length right away. Mid-run: applies from the next phase.
        if !engine.hasStarted { engine.reset() }
        changed()
    }

    /// Stop ringing and clear the alert.
    func dismissAlert() {
        silence()
        alert = nil
        onAlert?(nil)
        // A finished countdown sits at 0:00 and still counts as started; put it back to
        // its full length so the compact pill goes away instead of showing 0:00 forever.
        if engine.kind == .countdown, !engine.isRunning, engine.remaining(at: stamp()) == 0 {
            engine.reset()
            save()
        }
        notifyActive()
    }

    /// Silence the alarm and close the toast, but keep `alert` so the Timer page still
    /// shows "Time's up" until it's dismissed. Called when the user hovers the island.
    func stopRinging() {
        silence()
        if alert != nil { onAlert?(nil) }
    }

    /// Pomodoro "Start break" / "Start focus" from the alert: dismiss and start.
    func startNextPhase() {
        dismissAlert()
        start()
    }

    /// For offline snapshot rendering only.
    func setPreview(engine: TimerEngine, now: Date, alert: TimerAlert? = nil) {
        self.engine = engine
        self.now = now
        self.alert = alert
    }

    // MARK: Ticking

    @discardableResult
    private func stamp() -> Date {
        let date = Date()
        now = date
        return date
    }

    /// After any change to the engine: save, (re)schedule ticking, trace, report activity.
    private func changed() {
        save()
        syncSpan()
        scheduleTicking()
        notifyActive()
    }

    private func scheduleTicking() {
        tickTask?.cancel()
        tickTask = nil
        guard engine.isRunning else { return }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                let delay = self?.delayToNextSecond() ?? 1
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self else { return }
                self.tick()
            }
        }
    }

    /// Sleep until the next whole second of elapsed time, so the display changes on the beat.
    private func delayToNextSecond() -> TimeInterval {
        let elapsed = engine.elapsed(at: Date())
        let delay = 1 - (elapsed - elapsed.rounded(.down)) + 0.01
        return max(0.05, min(1.01, delay))
    }

    private func tick() {
        let date = stamp()
        guard let event = engine.tick(now: date) else { return }
        switch event {
        case let .finished(kind, phase, next):
            endSpan(finished: true)
            log.info("timer finished", ["timer.kind": .string(kind.rawValue),
                                        "timer.phase": .string(phase?.rawValue ?? "none")])
            ring(TimerAlert(kind: kind, ended: phase, next: next,
                            nextLength: next.map { engine.config.length(of: $0) }, firedAt: date))
            // Cancels this tick loop; starts a fresh one if the next phase auto-started.
            changed()
        }
    }

    // MARK: Ringing

    private func ring(_ new: TimerAlert) {
        silence()
        alert = new
        onAlert?(new)
        let name = (soundName?.isEmpty ?? true) ? nil : soundName
        let end = Date().addingTimeInterval(max(0, ringSeconds))
        ringTask = Task { [weak self] in
            while !Task.isCancelled && Date() < end {
                if let name { self?.play(name) }
                try? await Task.sleep(for: .seconds(min(2, max(0, end.timeIntervalSinceNow))))
            }
            guard !Task.isCancelled, let self else { return }
            self.ringTask = nil
            self.sound?.stop()
            self.sound = nil
            // Ring period over: the toast closes, the page keeps "Time's up".
            if self.alert != nil { self.onAlert?(nil) }
        }
    }

    private func play(_ name: String) {
        sound?.stop()
        sound = NSSound(named: NSSound.Name(name))?.copy() as? NSSound
        sound?.play()
    }

    private func silence() {
        ringTask?.cancel()
        ringTask = nil
        sound?.stop()
        sound = nil
    }

    /// A new run, mode or length replaces a lingering "Time's up".
    private func clearAlert() {
        guard alert != nil || ringTask != nil else { return }
        silence()
        alert = nil
        onAlert?(nil)
    }

    // MARK: State

    private func notifyActive() {
        let active = isActive
        guard active != lastActive else { return }
        lastActive = active
        onActiveChange?(active)
    }

    private func save() {
        guard let defaults, let data = try? JSONEncoder().encode(engine) else { return }
        defaults.set(data, forKey: Self.engineKey)
    }

    // MARK: Tracing

    private func syncSpan() {
        if engine.isRunning, sessionSpan == nil {
            var attributes: [String: TraceValue] = ["kind": .string(engine.kind.rawValue)]
            if engine.kind == .pomodoro { attributes["phase"] = .string(engine.phase.rawValue) }
            if engine.kind != .stopwatch { attributes["planned_seconds"] = .int(Int(engine.duration)) }
            sessionSpan = Trace.span("timer.session", attributes: attributes)
        } else if !engine.isRunning {
            endSpan(finished: false)
        }
    }

    private func endSpan(finished: Bool) {
        guard let span = sessionSpan else { return }
        sessionSpan = nil
        span.end(["actual_seconds": .int(Int(Date().timeIntervalSince(span.start).rounded())),
                  "finished": .bool(finished)])
    }
}
