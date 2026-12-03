import Foundation
import Observation
import ServiceManagement
import os

/// User preferences, persisted in UserDefaults and pushed into the model.
@MainActor
@Observable
final class SettingsStore {
    enum Key {
        static let hidePausedMinutes = "hidePausedMinutes"
        static let showDeviceToasts = "showDeviceToasts"
        static let toastSeconds = "toastSeconds"
        static let hoverDelay = "hoverDelay"
        static let claudeFinishedToasts = "claudeFinishedToasts"
        static let tapToSwitch = "tapToSwitch"
        static let hotkeyEnabled = "hotkeyEnabled"
        static let tapSensitivity = "tapSensitivity"
        static let tapCalibration = "tapCalibration"
    }

    /// Minutes a paused track keeps its pill. 0 = hide immediately, -1 = never hide.
    var hidePausedMinutes: Int { didSet { save(hidePausedMinutes, Key.hidePausedMinutes) } }
    var showDeviceToasts: Bool { didSet { save(showDeviceToasts, Key.showDeviceToasts) } }
    var toastSeconds: Double { didSet { save(toastSeconds, Key.toastSeconds) } }
    /// Seconds the cursor rests on the notch before it expands.
    var hoverDelay: Double { didSet { save(hoverDelay, Key.hoverDelay) } }
    /// Pop the island when a Claude Code session finishes and waits for you.
    var claudeFinishedToasts: Bool { didSet { save(claudeFinishedToasts, Key.claudeFinishedToasts) } }
    /// Double-tap the MacBook to switch pages (only if the sensor is readable).
    var tapToSwitch: Bool { didSet { save(tapToSwitch, Key.tapToSwitch) } }
    /// Control-Option-Space switches pages.
    var hotkeyEnabled: Bool { didSet { save(hotkeyEnabled, Key.hotkeyEnabled) } }
    /// 1 = default; higher registers lighter knocks.
    var tapSensitivity: Double { didSet { save(tapSensitivity, Key.tapSensitivity) } }
    /// Encoded `DoubleTapRecognizer.Configuration` from "Calibrate knocks"; nil = defaults.
    var tapCalibration: Data? {
        didSet {
            if let tapCalibration { defaults.set(tapCalibration, forKey: Key.tapCalibration) }
            else { defaults.removeObject(forKey: Key.tapCalibration) }
            onChange?()
        }
    }
    /// Opens the calibration window (set by AppDelegate).
    @ObservationIgnored var onCalibrate: (() -> Void)?
    /// App Store build: ask for access to the Claude folder.
    @ObservationIgnored var onChooseClaudeFolder: (() -> Void)?
    /// App Store build: the Claude folder has been granted.
    var claudeFolderGranted = false

    /// Set by AppDelegate after probing the motion sensor; shown in Settings.
    var tapStatus: String?

    /// Mirrors SMAppService; only works from a bundled .app.
    private(set) var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled
    private(set) var launchAtLoginError: String?

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let log = Logger(subsystem: "io.github.devin-m5706.nook", category: "settings")

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.hidePausedMinutes: 10,
            Key.showDeviceToasts: true,
            Key.toastSeconds: 3.5,
            Key.hoverDelay: 0.1,
            Key.claudeFinishedToasts: true,
            Key.tapToSwitch: true,
            Key.hotkeyEnabled: true,
            Key.tapSensitivity: 1.0,
        ])
        hidePausedMinutes = defaults.integer(forKey: Key.hidePausedMinutes)
        showDeviceToasts = defaults.bool(forKey: Key.showDeviceToasts)
        toastSeconds = defaults.double(forKey: Key.toastSeconds)
        hoverDelay = defaults.double(forKey: Key.hoverDelay)
        claudeFinishedToasts = defaults.bool(forKey: Key.claudeFinishedToasts)
        tapToSwitch = defaults.bool(forKey: Key.tapToSwitch)
        hotkeyEnabled = defaults.bool(forKey: Key.hotkeyEnabled)
        tapSensitivity = defaults.double(forKey: Key.tapSensitivity)
        tapCalibration = defaults.data(forKey: Key.tapCalibration)
    }

    var hidePausedAfter: TimeInterval? {
        hidePausedMinutes < 0 ? nil : TimeInterval(hidePausedMinutes * 60)
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLoginError = nil
        } catch {
            log.error("launch at login: \(error.localizedDescription, privacy: .public)")
            launchAtLoginError = "Couldn't change this. Move Nook to /Applications and try again."
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        onChange?()
    }
}
