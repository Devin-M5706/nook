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

    /// - Parameter defaults: where the running timer is saved; nil = don't persist
    ///   (snapshots, tests).
    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        self.engine = TimerEngine()
        // TODO(app agent): restore from defaults; ring once if it ended while closed.
    }

    // MARK: Intents

    func select(_ kind: TimerKind) { /* TODO(app agent) */ }
    func toggle() { /* TODO(app agent): start or pause */ }
    func start() { /* TODO(app agent) */ }
    func pause() { /* TODO(app agent) */ }
    func reset() { /* TODO(app agent) */ }
    func add(seconds: TimeInterval) { /* TODO(app agent) */ }
    func setCountdown(minutes: Int) { /* TODO(app agent) */ }
    func lap() { /* TODO(app agent) */ }
    func skipPhase() { /* TODO(app agent) */ }
    func setConfig(_ config: PomodoroConfig) { /* TODO(app agent) */ }
    /// Stop ringing and clear the alert.
    func dismissAlert() { /* TODO(app agent) */ }
    /// Pomodoro "Start break" / "Start focus" from the alert: dismiss and start.
    func startNextPhase() { /* TODO(app agent) */ }

    /// For offline snapshot rendering only.
    func setPreview(engine: TimerEngine, now: Date, alert: TimerAlert? = nil) {
        self.engine = engine
        self.now = now
        self.alert = alert
    }
}
