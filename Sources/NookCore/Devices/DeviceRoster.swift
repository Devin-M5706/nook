import Foundation

/// Pure bookkeeping behind `BluetoothMonitor`: which audio devices are connected,
/// connect dedupe, and battery merging. No IOBluetooth, so it is unit-tested directly.
struct DeviceRoster: Equatable {
    /// A repeat connect for the same address within this window is ignored entirely.
    static let dedupeWindow: TimeInterval = 2

    private(set) var devices: [AudioDevice] = []
    private var lastConnect: [String: Date] = [:]

    /// Records a connect. Returns true if it is a new connection that should fire an event.
    /// False for an address that is already connected (IOBluetooth fires twice for AirPods)
    /// or that connected within `dedupeWindow` (a connect/disconnect/connect flap).
    mutating func connect(_ device: AudioDevice, at now: Date) -> Bool {
        let key = device.address
        let recent = lastConnect[key].map { now.timeIntervalSince($0) < Self.dedupeWindow } ?? false
        lastConnect[key] = now
        if let i = devices.firstIndex(where: { $0.address == key }) {
            // Keep a known battery if the repeat carries none; accept a renamed device.
            var merged = device
            if merged.battery == nil { merged.battery = devices[i].battery }
            devices[i] = merged
            return false
        }
        devices.append(device)
        return !recent
    }

    /// Seeds a device without counting it as a fresh connect (launch-time state).
    mutating func seed(_ device: AudioDevice) {
        guard !devices.contains(where: { $0.address == device.address }) else { return }
        devices.append(device)
    }

    /// Removes a device. Returns it (with its last battery) if it was connected.
    mutating func disconnect(address: String) -> AudioDevice? {
        guard let i = devices.firstIndex(where: { $0.address == address }) else { return nil }
        return devices.remove(at: i)
    }

    /// Sets the battery for a connected device. Returns true if anything changed.
    /// An empty or nil reading never wipes a known value: a missed read is not "unknown now".
    @discardableResult
    mutating func updateBattery(address: String, _ battery: Battery?) -> Bool {
        guard let battery, !battery.isEmpty,
              let i = devices.firstIndex(where: { $0.address == address }),
              devices[i].battery != battery
        else { return false }
        devices[i].battery = battery
        return true
    }

    mutating func removeAll() {
        devices.removeAll()
        lastConnect.removeAll()
    }

    func contains(_ address: String) -> Bool { devices.contains { $0.address == address } }
}

/// Which Bluetooth devices count as audio, and what kind they are.
public enum DeviceClassifier {
    /// Bluetooth Class of Device major class for Audio/Video.
    public static let majorAudio: UInt32 = 0x04

    /// Kind for an audio device, or nil if it isn't one (keyboards, mice, phones...).
    /// AirPods/Beats win by name even with no class info (IOBluetooth reports major 0 for
    /// some paired AirPods). Otherwise the minor class splits headphones from speakers.
    public static func kind(name: String?, major: UInt32, minor: UInt32) -> DeviceKind? {
        let byName = AudioDevice.kind(forName: name ?? "")
        if byName != .other { return byName }
        guard major == majorAudio else { return nil }
        switch minor {
        case 0x01, 0x02, 0x06: return .headphones  // headset, hands-free, headphones
        case 0x05, 0x07, 0x0A: return .speaker     // loudspeaker, portable audio, HiFi
        default: return .other                     // car audio, microphone, VCR...
        }
    }
}
