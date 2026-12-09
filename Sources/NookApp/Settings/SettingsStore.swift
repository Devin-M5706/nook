import Foundation
import NookCore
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
        static let pomodoroFocusMinutes = "pomodoroFocusMinutes"
        static let pomodoroShortBreakMinutes = "pomodoroShortBreakMinutes"
        static let pomodoroLongBreakMinutes = "pomodoroLongBreakMinutes"
        static let pomodoroLongBreakEvery = "pomodoroLongBreakEvery"
        static let pomodoroAutoStart = "pomodoroAutoStart"
        static let timerSound = "timerSound"
        static let timerRingSeconds = "timerRingSeconds"
        static let claudeFinishedSound = "claudeFinishedSound"
        static let autoCheckUpdates = "autoCheckUpdates"
        static let assistantProvider = "assistantProvider"
        static let assistantTalkHotkeyEnabled = "assistantTalkHotkeyEnabled"
        static let assistantSpeakAnswers = "assistantSpeakAnswers"
        static let assistantGeminiModel = "assistantGeminiModel"
        static let assistantGrokModel = "assistantGrokModel"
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
    /// Pomodoro lengths, in minutes.
    var pomodoroFocusMinutes: Int { didSet { save(pomodoroFocusMinutes, Key.pomodoroFocusMinutes) } }
    var pomodoroShortBreakMinutes: Int { didSet { save(pomodoroShortBreakMinutes, Key.pomodoroShortBreakMinutes) } }
    var pomodoroLongBreakMinutes: Int { didSet { save(pomodoroLongBreakMinutes, Key.pomodoroLongBreakMinutes) } }
    /// A long break replaces the short one after this many focus sessions.
    var pomodoroLongBreakEvery: Int { didSet { save(pomodoroLongBreakEvery, Key.pomodoroLongBreakEvery) } }
    /// When a pomodoro phase ends, start the next one by itself.
    var pomodoroAutoStart: Bool { didSet { save(pomodoroAutoStart, Key.pomodoroAutoStart) } }
    /// System sound the timer rings with; "" = silent.
    var timerSound: String { didSet { save(timerSound, Key.timerSound) } }
    /// Seconds the timer keeps ringing unless dismissed.
    var timerRingSeconds: Int { didSet { save(timerRingSeconds, Key.timerRingSeconds) } }
    /// System sound played when a Claude Code session finishes; "" = silent.
    var claudeFinishedSound: String { didSet { save(claudeFinishedSound, Key.claudeFinishedSound) } }
    /// Check GitHub for a newer Nook at launch and once a day (not in the App Store build).
    var autoCheckUpdates: Bool { didSet { save(autoCheckUpdates, Key.autoCheckUpdates) } }
    /// Which assistant answers (`AssistantProvider` raw value). Secrets never live here:
    /// they're in the keychain.
    var assistantProvider: String { didSet { save(assistantProvider, Key.assistantProvider) } }
    /// Hold Control-Option-Command-Space to talk to the assistant.
    var assistantTalkHotkeyEnabled: Bool {
        didSet { save(assistantTalkHotkeyEnabled, Key.assistantTalkHotkeyEnabled) }
    }
    /// Read answers aloud.
    var assistantSpeakAnswers: Bool { didSet { save(assistantSpeakAnswers, Key.assistantSpeakAnswers) } }
    /// Model ids; "" = the client's default.
    var assistantGeminiModel: String { didSet { save(assistantGeminiModel, Key.assistantGeminiModel) } }
    var assistantGrokModel: String { didSet { save(assistantGrokModel, Key.assistantGrokModel) } }
    /// Set by AppDelegate; Settings shows its accounts (sign-in, API key).
    @ObservationIgnored var assistant: AssistantModel?
    /// Set by AppDelegate when the talk shortcut can't work (Spotlight owns ⌘Space).
    var assistantHotkeyProblem: String?
    /// Settings window opened (AppDelegate re-checks the talk shortcut).
    @ObservationIgnored var onSettingsOpened: (() -> Void)?
    #if !APP_STORE
    /// Set by AppDelegate; Settings shows its status and buttons.
    @ObservationIgnored var updater: UpdateController?
    #endif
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
            Key.pomodoroFocusMinutes: 25,
            Key.pomodoroShortBreakMinutes: 5,
            Key.pomodoroLongBreakMinutes: 15,
            Key.pomodoroLongBreakEvery: 4,
            Key.pomodoroAutoStart: false,
            Key.timerSound: "Glass",
            Key.timerRingSeconds: 10,
            Key.claudeFinishedSound: "Tink",
            Key.autoCheckUpdates: true,
            Key.assistantProvider: AssistantProvider.gemini.rawValue,
            Key.assistantTalkHotkeyEnabled: true,
            Key.assistantSpeakAnswers: true,
            Key.assistantGeminiModel: "",
            Key.assistantGrokModel: "",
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
        pomodoroFocusMinutes = defaults.integer(forKey: Key.pomodoroFocusMinutes)
        pomodoroShortBreakMinutes = defaults.integer(forKey: Key.pomodoroShortBreakMinutes)
        pomodoroLongBreakMinutes = defaults.integer(forKey: Key.pomodoroLongBreakMinutes)
        pomodoroLongBreakEvery = defaults.integer(forKey: Key.pomodoroLongBreakEvery)
        pomodoroAutoStart = defaults.bool(forKey: Key.pomodoroAutoStart)
        timerSound = defaults.string(forKey: Key.timerSound) ?? "Glass"
        timerRingSeconds = defaults.integer(forKey: Key.timerRingSeconds)
        claudeFinishedSound = defaults.string(forKey: Key.claudeFinishedSound) ?? "Tink"
        autoCheckUpdates = defaults.bool(forKey: Key.autoCheckUpdates)
        assistantProvider = defaults.string(forKey: Key.assistantProvider) ?? AssistantProvider.gemini.rawValue
        assistantTalkHotkeyEnabled = defaults.bool(forKey: Key.assistantTalkHotkeyEnabled)
        assistantSpeakAnswers = defaults.bool(forKey: Key.assistantSpeakAnswers)
        assistantGeminiModel = defaults.string(forKey: Key.assistantGeminiModel) ?? ""
        assistantGrokModel = defaults.string(forKey: Key.assistantGrokModel) ?? ""
    }

    /// The saved provider, falling back to Gemini for an unknown value.
    var assistantProviderValue: AssistantProvider {
        AssistantProvider(rawValue: assistantProvider) ?? .gemini
    }

    var hidePausedAfter: TimeInterval? {
        hidePausedMinutes < 0 ? nil : TimeInterval(hidePausedMinutes * 60)
    }

    /// The pomodoro settings as the engine wants them (lengths clamped to at least a minute).
    var pomodoroConfig: PomodoroConfig {
        PomodoroConfig(focus: TimeInterval(max(1, pomodoroFocusMinutes) * 60),
                       shortBreak: TimeInterval(max(1, pomodoroShortBreakMinutes) * 60),
                       longBreak: TimeInterval(max(1, pomodoroLongBreakMinutes) * 60),
                       longBreakEvery: max(1, pomodoroLongBreakEvery),
                       autoStartNext: pomodoroAutoStart)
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
