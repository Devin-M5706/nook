import Foundation
import IOBluetooth

/// Battery levels for Bluetooth audio devices.
///
/// Two paths, tried in order:
/// 1. Private `IOBluetoothDevice` getters (`batteryPercentLeft` and friends). Checked on
///    macOS 26: they exist and return `unsigned char` (type encoding `C16@0:8`); 0 means
///    "not reported". They are private, so every read is gated by `responds(to:)`.
/// 2. `system_profiler SPBluetoothDataType -json`. Slow (~1s), so it runs off the main
///    thread with a timeout.
public enum BatteryReader {
    /// How long `system_profiler` may run before it's killed.
    nonisolated(unsafe) public static var systemProfilerTimeout: TimeInterval = 10

    /// Best-effort battery for one device. Off the main thread; nil if unknown.
    public static func battery(forAddress address: String) async -> Battery? {
        let key = normaliseAddress(address)
        if let b = await MainActor.run(body: { privateSelectorBattery(forAddress: key) }) {
            return b
        }
        return await systemProfilerBatteries()[key]
    }

    /// Battery for every connected device system_profiler reports: one ~1s subprocess
    /// instead of one per device when several need refreshing.
    public static func systemProfilerBatteries() async -> [String: Battery] {
        #if APP_STORE
        return [:]   // App Store build: no subprocesses (sandbox)
        #else
        guard let data = await runSystemProfiler() else { return [:] }
        return parseSystemProfiler(data)
        #endif
    }

    /// Parse `system_profiler SPBluetoothDataType -json` output into battery levels keyed
    /// by normalised address (lowercase, '-' separated). Pure, unit-tested on fixtures.
    ///
    /// Only the `device_connected` section is read: a disconnected device's last level is
    /// stale. Devices with no usable level are omitted, not mapped to an empty `Battery`.
    public static func parseSystemProfiler(_ json: Data) -> [String: Battery] {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [Any]
        else { return [:] }

        var out: [String: Battery] = [:]
        for case let controller as [String: Any] in controllers {
            guard let connected = controller["device_connected"] as? [Any] else { continue }
            for case let entry as [String: Any] in connected {
                // Each entry is { "<device name>": { "device_address": ..., ... } }.
                for case let props as [String: Any] in entry.values {
                    guard let raw = props["device_address"] as? String else { continue }
                    let address = normaliseAddress(raw)
                    guard isValidAddress(address) else { continue }
                    let b = Battery(
                        left: percent(props["device_batteryLevelLeft"]),
                        right: percent(props["device_batteryLevelRight"]),
                        caseLevel: percent(props["device_batteryLevelCase"]),
                        single: percent(props["device_batteryLevelMain"]) ?? percent(props["device_batteryLevel"])
                    )
                    if !b.isEmpty { out[address] = b }
                }
            }
        }
        return out
    }

    /// "AA:BB:CC:DD:EE:FF" or "aa-bb-..." -> "aa-bb-cc-dd-ee-ff" (IOBluetooth `addressString` form).
    public static func normaliseAddress(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ":", with: "-")
    }

    // MARK: - Helpers (internal for tests)

    static func isValidAddress(_ s: String) -> Bool {
        let parts = s.split(separator: "-", omittingEmptySubsequences: false)
        return parts.count == 6 && parts.allSatisfy { $0.count == 2 && $0.allSatisfy(\.isHexDigit) }
    }

    /// "85%", "85", 85 -> 85. Zero, negative, >100 or junk -> nil (unknown, never 0).
    static func percent(_ v: Any?) -> Int? {
        switch v {
        case let s as String:
            let t = s.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
            return validPercent(Int(t))
        case let num as NSNumber:
            return validPercent(num.intValue)
        default:
            return nil
        }
    }

    static func validPercent(_ n: Int?) -> Int? {
        guard let n, (1...100).contains(n) else { return nil }
        return n
    }

    // MARK: - Private IOBluetooth selectors

    @MainActor
    static func privateSelectorBattery(forAddress address: String) -> Battery? {
        guard let device = IOBluetoothDevice(addressString: address) else { return nil }
        return privateSelectorBattery(device)
    }

    /// Reads the private getters via KVC, which boxes the `unsigned char` as NSNumber.
    /// KVC on a missing key raises an ObjC exception, so `responds(to:)` gates every read.
    @MainActor
    static func privateSelectorBattery(_ device: IOBluetoothDevice) -> Battery? {
        #if APP_STORE
        return nil   // App Store build: private API, compiled out entirely
        #else
        func read(_ name: String) -> Int? {
            guard device.responds(to: Selector(name)) else { return nil }
            return validPercent((device.value(forKey: name) as? NSNumber)?.intValue)
        }
        let b = Battery(
            left: read("batteryPercentLeft"),
            right: read("batteryPercentRight"),
            caseLevel: read("batteryPercentCase"),
            single: read("batteryPercentSingle")
        )
        return b.isEmpty ? nil : b
        #endif
    }

    #if !APP_STORE
    // MARK: - system_profiler

    static func runSystemProfiler() async -> Data? {
        let timeout = systemProfilerTimeout
        return await withCheckedContinuation { (cont: CheckedContinuation<Data?, Never>) in
            DispatchQueue.global(qos: .utility).async {
                cont.resume(returning: runSystemProfilerSync(timeout: timeout))
            }
        }
    }

    private static func runSystemProfilerSync(timeout: TimeInterval) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPBluetoothDataType", "-json"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }

        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        // Drain before waiting: the JSON can exceed the pipe buffer.
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        guard p.terminationReason == .exit, p.terminationStatus == 0, !data.isEmpty else { return nil }
        return data
    }
    #endif
}
