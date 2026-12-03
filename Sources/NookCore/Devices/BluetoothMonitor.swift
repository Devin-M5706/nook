import Foundation

// STUB — owned by the Devices agent. Keep the public API below; fill in the bodies.
//
// Approach: IOBluetooth connect notifications + per-device disconnect notifications,
// filtered to audio devices (headphones/speakers by device class, or AirPods by name).

@MainActor
public final class BluetoothMonitor {
    /// Fires on the main actor for audio-device connects and disconnects only.
    public var onEvent: ((DeviceEvent) -> Void)?
    /// Audio devices connected right now, battery filled in where known.
    public private(set) var connected: [AudioDevice] = []

    public init() {}

    /// Starts observing. Devices already connected at start populate `connected`
    /// but do NOT fire `onEvent` (no toast storm at launch).
    public func start() {}
    public func stop() {}
}
