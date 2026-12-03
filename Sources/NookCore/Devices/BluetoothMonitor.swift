import Foundation
import IOBluetooth
import os

// IOBluetooth connect notifications + per-device disconnect notifications, filtered to
// audio devices (headphones/speakers by device class, or AirPods/Beats by name).

private let log = TraceLog(category: "bluetooth")

@MainActor
public final class BluetoothMonitor {
    /// Fires on the main actor for audio-device connects and disconnects only.
    public var onEvent: ((DeviceEvent) -> Void)?
    /// Fires on the main actor whenever `connected` changes: connects, disconnects, and
    /// battery levels that arrive after the connect.
    public var onDevicesChanged: (([AudioDevice]) -> Void)?
    /// Audio devices connected right now, battery filled in where known.
    public private(set) var connected: [AudioDevice] = []

    /// Battery re-reads after a connect: levels are often not ready immediately.
    public static let batteryRetryDelays: [TimeInterval] = [2, 6]
    /// Periodic battery refresh while any audio device is connected.
    public static let batteryRefreshInterval: TimeInterval = 120

    private var roster = DeviceRoster() { didSet { publishIfChanged() } }
    private let observer = NotificationObserver()
    private var connectNote: IOBluetoothUserNotification?
    private var disconnectNotes: [String: IOBluetoothUserNotification] = [:]
    private var retryTasks: [String: Task<Void, Never>] = [:]
    private var refreshTask: Task<Void, Never>?
    private var running = false

    public init() {}

    /// Starts observing. Devices already connected at start populate `connected`
    /// but do NOT fire `onEvent` (no toast storm at launch).
    public func start() {
        guard !running else { return }
        running = true

        observer.onConnect = { [weak self] device in self?.handleConnect(device) }
        observer.onDisconnect = { [weak self] device in self?.handleDisconnect(device) }

        // Seed first, so the connect notification that IOBluetooth replays for
        // already-connected devices on registration lands as a dedupe no-op.
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        for device in paired where device.isConnected() {
            guard let audio = Self.audioDevice(from: device) else { continue }
            roster.seed(audio)
            watchDisconnect(device, address: audio.address)
            scheduleBatteryReads(for: audio.address)
        }

        connectNote = IOBluetoothDevice.register(
            forConnectNotifications: observer,
            selector: #selector(NotificationObserver.deviceConnected(_:device:)))
        updateRefreshTimer()
        log.info("bluetooth monitor started, \(self.connected.count) audio device(s) connected", ["devices": .int(self.connected.count)])
    }

    public func stop() {
        guard running else { return }
        running = false
        connectNote?.unregister()
        connectNote = nil
        for note in disconnectNotes.values { note.unregister() }
        disconnectNotes.removeAll()
        for task in retryTasks.values { task.cancel() }
        retryTasks.removeAll()
        refreshTask?.cancel()
        refreshTask = nil
        observer.onConnect = nil
        observer.onDisconnect = nil
        roster.removeAll()
    }

    // MARK: - Events

    private func handleConnect(_ device: IOBluetoothDevice) {
        guard running, let audio = Self.audioDevice(from: device) else { return }
        let isNew = roster.connect(audio, at: Date())
        if disconnectNotes[audio.address] == nil {
            watchDisconnect(device, address: audio.address)
        }
        guard isNew else { return }
        log.info("audio device connected (\(audio.kind.rawValue))", ["device.kind": .string(audio.kind.rawValue)])
        Trace.event("bluetooth.connected")
        // Try the cheap private-selector read synchronously so the toast can carry a level.
        let quick = Trace.span("bluetooth.battery.quick_read")
        let level = BatteryReader.privateSelectorBattery(device)
        quick.end(["found": .bool(level != nil)])
        if let b = level {
            roster.updateBattery(address: audio.address, b)
        }
        let current = connected.first { $0.address == audio.address } ?? audio
        onEvent?(.connected(current))
        scheduleBatteryReads(for: audio.address)
        updateRefreshTimer()
    }

    private func handleDisconnect(_ device: IOBluetoothDevice) {
        guard running, let raw = device.addressString else { return }
        let address = BatteryReader.normaliseAddress(raw)
        disconnectNotes.removeValue(forKey: address)?.unregister()
        retryTasks.removeValue(forKey: address)?.cancel()
        guard let gone = roster.disconnect(address: address) else { return }
        log.info("audio device disconnected (\(gone.kind.rawValue))", ["device.kind": .string(gone.kind.rawValue)])
        Trace.event("bluetooth.disconnected")
        onEvent?(.disconnected(gone))
        updateRefreshTimer()
    }

    private func watchDisconnect(_ device: IOBluetoothDevice, address: String) {
        disconnectNotes[address]?.unregister()
        disconnectNotes[address] = device.register(
            forDisconnectNotification: observer,
            selector: #selector(NotificationObserver.deviceDisconnected(_:device:)))
    }

    // MARK: - Battery

    /// Reads now, then again at each retry delay (cancelled on disconnect/stop).
    private func scheduleBatteryReads(for address: String) {
        retryTasks[address]?.cancel()
        retryTasks[address] = Task { [weak self] in
            var elapsed: TimeInterval = 0
            for (attempt, delay) in ([0] + Self.batteryRetryDelays).enumerated() {
                if delay > elapsed {
                    try? await Task.sleep(nanoseconds: UInt64((delay - elapsed) * 1_000_000_000))
                    elapsed = delay
                }
                if Task.isCancelled { return }
                guard let self, self.roster.contains(address) else { return }
                let span = Trace.span("bluetooth.battery.read", attributes: ["attempt": .int(attempt)])
                let b = await BatteryReader.battery(forAddress: address)
                span.end(["found": .bool(b != nil)])
                if Task.isCancelled { return }
                self.roster.updateBattery(address: address, b)
            }
            self?.retryTasks[address] = nil
        }
    }

    /// Runs the periodic refresh only while an audio device is connected.
    private func updateRefreshTimer() {
        if roster.devices.isEmpty || !running {
            refreshTask?.cancel()
            refreshTask = nil
            return
        }
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.batteryRefreshInterval * 1_000_000_000))
                if Task.isCancelled { return }
                guard let self else { return }
                await self.refreshAllBatteries()
            }
        }
    }

    /// One pass over every connected device: private selectors first, then a single
    /// system_profiler run for whichever devices those didn't cover.
    private func refreshAllBatteries() async {
        let span = Trace.span("bluetooth.battery.refresh", attributes: ["devices": .int(roster.devices.count)])
        var missing: [String] = []
        defer { span.end(["full_scan": .bool(!missing.isEmpty)]) }
        for d in roster.devices {
            if let device = IOBluetoothDevice(addressString: d.address),
               let b = BatteryReader.privateSelectorBattery(device) {
                roster.updateBattery(address: d.address, b)
            } else {
                missing.append(d.address)
            }
        }
        guard !missing.isEmpty else { return }
        #if APP_STORE
        // No subprocesses in the sandbox: what the private-free path couldn't read stays unknown.
        for address in missing { roster.updateBattery(address: address, nil) }
        #else
        let profiler = Trace.span("bluetooth.battery.full_scan", parent: span)
        let all = await BatteryReader.systemProfilerBatteries()
        profiler.end(["devices": .int(all.count)])
        for address in missing { roster.updateBattery(address: address, all[address]) }
        #endif
    }

    private func publishIfChanged() {
        guard roster.devices != connected else { return }
        connected = roster.devices
        onDevicesChanged?(connected)
    }

    // MARK: - Classification

    private static func audioDevice(from device: IOBluetoothDevice) -> AudioDevice? {
        guard let raw = device.addressString else { return nil }
        let name = device.name ?? device.nameOrAddress ?? ""
        guard let kind = DeviceClassifier.kind(
            name: name,
            major: UInt32(device.deviceClassMajor),
            minor: UInt32(device.deviceClassMinor))
        else { return nil }
        return AudioDevice(address: BatteryReader.normaliseAddress(raw), name: name, kind: kind)
    }
}

/// IOBluetooth delivers notifications by target/selector, so it needs an NSObject.
/// Registered from the main thread, it calls back on the main run loop.
private final class NotificationObserver: NSObject {
    var onConnect: (@MainActor (IOBluetoothDevice) -> Void)?
    var onDisconnect: (@MainActor (IOBluetoothDevice) -> Void)?

    @objc func deviceConnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        deliver(device) { [weak self] d in self?.onConnect?(d) }
    }

    @objc func deviceDisconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        deliver(device) { [weak self] d in self?.onDisconnect?(d) }
    }

    private func deliver(_ device: IOBluetoothDevice, _ body: @escaping @MainActor (IOBluetoothDevice) -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { body(device) }
        } else {
            nonisolated(unsafe) let d = device
            DispatchQueue.main.async { MainActor.assumeIsolated { body(d) } }
        }
    }
}
