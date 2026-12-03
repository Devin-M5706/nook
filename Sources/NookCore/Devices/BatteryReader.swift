import Foundation

// STUB — owned by the Devices agent. Keep the public API below; fill in the bodies.

public enum BatteryReader {
    /// Best-effort battery for one device. Off the main thread; nil if unknown.
    public static func battery(forAddress address: String) async -> Battery? { nil }

    /// Parse `system_profiler SPBluetoothDataType -json` output into battery levels keyed
    /// by normalised address (lowercase, '-' separated). Pure, unit-tested on fixtures.
    public static func parseSystemProfiler(_ json: Data) -> [String: Battery] { [:] }
}
