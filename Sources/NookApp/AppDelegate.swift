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

    func applicationDidFinishLaunching(_ notification: Notification) {
        spotify = SpotifyController()
        bluetooth = BluetoothMonitor()
        output = OutputDeviceMonitor()
        let screen = NotchPanel.preferredScreen()
        model = IslandModel(metrics: IslandMetrics(screen: screen))
        panel = NotchPanel(model: model)
        panel.show()

        model.attach(player: spotify)
        spotify.start()

        bluetooth.onEvent = { [weak self] event in
            guard let self else { return }
            self.model.apply(devices: self.bluetooth.connected)
            self.model.handle(deviceEvent: event)
        }
        bluetooth.start()
        model.apply(devices: bluetooth.connected)

        output.onChange = { [weak self] name in self?.model.apply(outputDeviceName: name) }
        output.start()
        model.apply(outputDeviceName: output.currentName)
    }

    func applicationWillTerminate(_ notification: Notification) {
        spotify.stop()
        bluetooth.stop()
        output.stop()
    }
}
