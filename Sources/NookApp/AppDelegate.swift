import AppKit
import NookCore

// Owned by the orchestrator (integration). Agents: don't edit this file.

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: IslandModel!
    private var panel: NotchPanel!
    private var spotify: SpotifyController!
    private var bluetooth: BluetoothMonitor!
    private var output: OutputDeviceMonitor!
    private var settings: SettingsStore!
    private var statusItem: StatusItemController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        if isAnotherInstanceRunning() {
            NSApp.terminate(nil)
            return
        }

        settings = SettingsStore()
        spotify = SpotifyController()
        bluetooth = BluetoothMonitor()
        output = OutputDeviceMonitor()

        model = IslandModel(metrics: IslandMetrics(screen: NotchPanel.preferredScreen()))
        applySettings()
        settings.onChange = { [weak self] in self?.applySettings() }

        panel = NotchPanel(model: model)
        panel.show()
        panel.hoverDelay = settings.hoverDelay
        statusItem = StatusItemController(settings: settings)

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
        bluetooth.start()
        model.apply(devices: bluetooth.connected)

        output.onChange = { [weak self] name in self?.model.apply(outputDeviceName: name) }
        output.start()
        model.apply(outputDeviceName: output.currentName)
    }

    func applicationWillTerminate(_ notification: Notification) {
        spotify?.stop()
        bluetooth?.stop()
        output?.stop()
        panel?.hide()
    }

    private func applySettings() {
        model.hidePausedAfter = settings.hidePausedAfter
        model.showDeviceToasts = settings.showDeviceToasts
        model.toastDuration = settings.toastSeconds
        panel?.hoverDelay = settings.hoverDelay
    }

    private func isAnotherInstanceRunning() -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains { $0.processIdentifier != me }
    }
}
