import AppKit
import SwiftUI
import NookCore


@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: IslandModel!
    private var panel: NotchPanel!
    private var spotify: SpotifyController!
    private var bluetooth: BluetoothMonitor!
    private let bluetoothPermission = BluetoothPermission()
    private var output: OutputDeviceMonitor!
    private var claude: ClaudeMonitor!
    private var tap: TapDetector!
    private var hotKey: HotKey?
    /// Hold to talk to the assistant (⌘Space, when Spotlight doesn't own it).
    private var talkHotKey: HotKey?
    private var assistant: AssistantModel!
    private var calibrator: TapCalibrator?
    private var calibrationWindow: NSWindow?
    private var settings: SettingsStore!
    private var statusItem: StatusItemController!
    #if !APP_STORE
    private var updater: UpdateController!
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        if isAnotherInstanceRunning() {
            NSApp.terminate(nil)
            return
        }

        settings = SettingsStore()
        spotify = SpotifyController()
        bluetooth = BluetoothMonitor()
        output = OutputDeviceMonitor()
        #if APP_STORE
        claude = ClaudeMonitor(root: ClaudeFolderAccess.resolve()
                               ?? ClaudeFolderAccess.realHome.appendingPathComponent(".claude", isDirectory: true))
        #else
        claude = ClaudeMonitor()
        #endif
        tap = TapDetector()

        // Nothing here touches the keychain or asks for a permission: the assistant reads
        // credentials when its page or Settings shows them, and asks for the microphone
        // the first time talk is pressed.
        let secrets = KeychainStore(service: KeychainStore.defaultService)
        assistant = AssistantModel(store: secrets,
                                   signIn: GoogleSignIn(config: .fromBundle(), store: secrets),
                                   speech: true)
        assistant.setProvider(settings.assistantProviderValue)
        model = IslandModel(metrics: IslandMetrics(screen: NotchPanel.preferredScreen()),
                            timer: TimerModel(defaults: .standard), assistant: assistant)
        applySettings()
        settings.onChange = { [weak self] in self?.applySettings() }

        panel = NotchPanel(model: model)
        panel.show()
        panel.hoverDelay = settings.hoverDelay
        statusItem = StatusItemController(settings: settings)
        // The status item can be hidden behind the notch; right-click the island instead.
        panel.contextMenu = { [weak self] in self?.statusItem.makeMenu() }
        settings.assistant = assistant
        assistant.onProviderChange = { [weak self] p in self?.settings.assistantProvider = p.rawValue }
        assistant.onOpenSettings = { [weak self] in self?.statusItem.openSettings() }
        settings.onSettingsOpened = { [weak self] in
            guard let self else { return }
            self.applyTalkShortcut()
            #if !APP_STORE
            self.updater?.checkIfDue()
            #endif
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyTalkShortcut() }
        }
        #if !APP_STORE
        updater = UpdateController(
            currentVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        updater.autoCheck = settings.autoCheckUpdates
        updater.onUpdateFound = { [weak self] release in
            self?.model.handle(updateAvailable: release.version.description)
        }
        settings.updater = updater
        statusItem.updater = updater
        model.updater = updater
        updater.start()
        // A laptop that sleeps between uses can go days without the schedule firing; check
        // on wake, after a moment for Wi-Fi to rejoin (a failed automatic check is silent
        // and waits a whole interval).
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(20))
                self?.updater?.checkIfDue()
            }
        }
        #endif

        model.attach(player: spotify)
        spotify.start()

        bluetooth.onEvent = { [weak self] event in
            guard let self else { return }
            self.model.apply(devices: self.bluetooth.connected)
            self.model.handle(deviceEvent: event)
        }
        // Battery usually lands a few seconds after the connect event: refresh the
        // device list and, if a toast for that device is still up, its battery ring.
        bluetooth.onDevicesChanged = { [weak self] devices in
            guard let self else { return }
            self.model.apply(devices: devices)
            for d in devices { self.model.updateToastDevice(d) }
        }
        // Never call into IOBluetooth before permission is settled: it blocks launch
        // until the user answers the prompt (see BluetoothPermission).
        bluetoothPermission.whenAllowed { [weak self] in
            guard let self else { return }
            self.bluetooth.start()
            self.model.apply(devices: self.bluetooth.connected)
        }

        output.onChange = { [weak self] name in self?.model.apply(outputDeviceName: name) }
        output.start()
        model.apply(outputDeviceName: output.currentName)

        claude.onChange = { [weak self] snap in self?.model.apply(claude: snap) }
        claude.onSessionFinished = { [weak self] session in self?.model.handle(claudeFinished: session) }
        claude.start()

        // Page switching: double-tap the MacBook, ⌃⌥Space, swipe (in HoverTracker), dots.
        tap.onDoubleTap = { [weak self] in
            guard let self else { return }
            // While the calibration window is up, knocks are tests, not page switches.
            if let c = self.calibrator, self.calibrationWindow?.isVisible == true {
                if c.isTesting { c.registerHit() }
                return
            }
            // Typing and trackpad clicks shake the chassis too: ignore a "knock" that
            // lands right after one. (Reading these timestamps needs no permission.)
            if Self.recentInput(within: DoubleTapRecognizer.inputSuppression) { return }
            self.switchPageVisibly()
        }
        settings.onCalibrate = { [weak self] in self?.openCalibration() }
        #if APP_STORE
        settings.claudeFolderGranted = ClaudeFolderAccess.isGranted
        settings.onChooseClaudeFolder = { [weak self] in
            guard let self, let url = ClaudeFolderAccess.choose() else { return }
            self.settings.claudeFolderGranted = true
            self.claude.restart(root: url)
        }
        #endif
        tap.onAvailabilityChange = { [weak self] avail in self?.showTapStatus(avail) }
        applyInputSettings()
    }

    /// Seconds since the last key press or click is under `seconds`.
    private static func recentInput(within seconds: Double) -> Bool {
        let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown]
        return types.contains {
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) < seconds
        }
    }

    /// Knock or hotkey: switch page. The compact pill slides over to the other page and
    /// stays there until the next switch; the island doesn't open.
    private func switchPageVisibly() {
        model.nextPage()
    }

    private func openCalibration() {
        if calibrator == nil {
            calibrator = TapCalibrator(tap: tap) { [weak self] config in
                self?.settings.tapCalibration = config.flatMap { try? JSONEncoder().encode($0) }
            }
        }
        if calibrationWindow == nil, let calibrator {
            let window = NSWindow(contentViewController: NSHostingController(rootView: TapCalibrationView(calibrator: calibrator)))
            window.title = "Calibrate Knocks"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            calibrationWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        calibrationWindow?.makeKeyAndOrderFront(nil)
    }

    private func applyInputSettings() {
        tap.baseConfiguration = settings.tapCalibration
            .flatMap { try? JSONDecoder().decode(DoubleTapRecognizer.Configuration.self, from: $0) }
            ?? DoubleTapRecognizer.Configuration()
        tap.sensitivity = settings.tapSensitivity
        #if APP_STORE
        let tapWanted = false   // no motion sensor access in the App Store build
        #else
        let tapWanted = settings.tapToSwitch
        #endif
        if tapWanted {
            if !tap.isRunning { showTapStatus(tap.start()) }
        } else {
            tap.stop()
            settings.tapStatus = nil
        }
        if settings.hotkeyEnabled {
            if hotKey == nil {
                // nil if another app already owns ⌃⌥Space; the toggle then just does nothing.
                hotKey = HotKey { [weak self] in self?.switchPageVisibly() }
            }
        } else {
            hotKey?.unregister()
            hotKey = nil
        }
        applyTalkShortcut()
    }

    /// Register ⌘Space for talking unless it's off or Spotlight owns it. Called at launch,
    /// on settings changes, when Nook becomes active and when Settings opens, so turning
    /// Spotlight's shortcut off takes effect without a relaunch.
    private func applyTalkShortcut() {
        var problem: String?
        if !settings.assistantTalkHotkeyEnabled {
            talkHotKey?.unregister()
            talkHotKey = nil
        } else if TalkShortcut.spotlightConflicts {
            // Registering would fail or never fire while Spotlight has it.
            talkHotKey?.unregister()
            talkHotKey = nil
            problem = TalkShortcut.spotlightMessage
        } else {
            if talkHotKey == nil {
                talkHotKey = HotKey(keyCode: HotKey.talkKeyCode, modifiers: HotKey.talkModifiers,
                                    onPress: { [weak self] in self?.talkPressed() },
                                    onRelease: { [weak self] in self?.talkReleased() })
            }
            if talkHotKey == nil { problem = TalkShortcut.spotlightMessage }
        }
        if settings.assistantHotkeyProblem != problem { settings.assistantHotkeyProblem = problem }
        if assistant.talkShortcutProblem != problem { assistant.talkShortcutProblem = problem }
        if assistant.talkShortcutEnabled != settings.assistantTalkHotkeyEnabled {
            assistant.talkShortcutEnabled = settings.assistantTalkHotkeyEnabled
        }
    }

    /// Talk key down: open the island on the Claude page's last-used assistant section
    /// (Gemini or Grok) and listen. A press while
    /// already listening stops (Carbon can miss a release when a modifier is let go first).
    private func talkPressed() {
        if assistant.isListening {
            assistant.endTalking()
            return
        }
        model.showAssistant()
        assistant.beginTalking()
    }

    private func talkReleased() {
        assistant.endTalking()
    }

    private func showTapStatus(_ avail: TapDetector.Availability) {
        switch avail {
        case .available: settings.tapStatus = "Working. Knock twice, quickly, beside the trackpad."
        case .needsAdmin: settings.tapStatus = "Tap isn't available on this Mac without admin rights."
        case .unsupported: settings.tapStatus = "This Mac has no readable motion sensor."
        case .unknown: settings.tapStatus = "Checking the motion sensor…"
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        spotify?.stop()
        bluetooth?.stop()
        output?.stop()
        claude?.stop()
        tap?.stop()
        hotKey?.unregister()
        talkHotKey?.unregister()
        assistant?.shutdown()
        panel?.hide()
    }

    private func applySettings() {
        model.hidePausedAfter = settings.hidePausedAfter
        model.showDeviceToasts = settings.showDeviceToasts
        model.toastDuration = settings.toastSeconds
        model.showClaudeFinishedToasts = settings.claudeFinishedToasts
        model.claudeFinishedSound = settings.claudeFinishedSound.isEmpty ? nil : settings.claudeFinishedSound
        #if !APP_STORE
        updater?.autoCheck = settings.autoCheckUpdates
        #endif
        model.timer.setConfig(settings.pomodoroConfig)
        model.timer.soundName = settings.timerSound.isEmpty ? nil : settings.timerSound
        model.timer.ringSeconds = TimeInterval(settings.timerRingSeconds)
        assistant.setProvider(settings.assistantProviderValue)
        model.providerChanged(to: settings.assistantProviderValue)
        assistant.speakAnswers = settings.assistantSpeakAnswers
        assistant.geminiModel = settings.assistantGeminiModel
        assistant.grokModel = settings.assistantGrokModel
        panel?.hoverDelay = settings.hoverDelay
        if tap != nil, panel != nil { applyInputSettings() }
    }

    private func isAnotherInstanceRunning() -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains { $0.processIdentifier != me }
    }
}
