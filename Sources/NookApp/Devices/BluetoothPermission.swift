import CoreBluetooth
import Foundation

/// Starts the Bluetooth monitor without ever blocking launch on the permission prompt.
///
/// IOBluetooth's `pairedDevices()` blocks the calling thread until the user answers
/// macOS's Bluetooth prompt. Called from `applicationDidFinishLaunching` on a Mac where
/// the answer isn't recorded yet (a first install, and with ad-hoc signing possibly
/// every update), it froze Nook before the island was ever drawn. So: if permission is
/// already granted, start now; if it hasn't been asked, ask through CoreBluetooth, which
/// prompts asynchronously, and start once it's granted; if it's denied, don't start.
@MainActor
final class BluetoothPermission: NSObject, CBCentralManagerDelegate {
    private var manager: CBCentralManager?
    private var onGranted: (() -> Void)?

    func whenAllowed(_ start: @escaping () -> Void) {
        switch CBManager.authorization {
        case .allowedAlways:
            start()
        case .notDetermined:
            onGranted = start
            // Creating the manager shows the prompt; the delegate hears the outcome.
            manager = CBCentralManager(delegate: self, queue: .main)
        default:
            // Denied or restricted: no AirPods toasts, everything else works.
            break
        }
    }

    nonisolated func centralManagerDidUpdateState(_: CBCentralManager) {
        MainActor.assumeIsolated {
            guard CBManager.authorization != .notDetermined else { return }
            if CBManager.authorization == .allowedAlways { onGranted?() }
            onGranted = nil
            manager = nil
        }
    }
}
