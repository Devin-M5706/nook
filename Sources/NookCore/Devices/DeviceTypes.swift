import Foundation

public enum DeviceKind: String, Equatable, Sendable {
    case airpods, airpodsPro, airpodsMax, beats, headphones, speaker, other

    /// SF Symbol name for this kind of device.
    public var symbolName: String {
        switch self {
        case .airpods: return "airpods"
        case .airpodsPro: return "airpodspro"
        case .airpodsMax: return "airpodsmax"
        case .beats: return "beats.headphones"
        case .headphones: return "headphones"
        case .speaker: return "hifispeaker"
        case .other: return "wave.3.right"
        }
    }

    public var isAirPods: Bool { self == .airpods || self == .airpodsPro || self == .airpodsMax }
}

/// Battery percentages, 0...100. AirPods report left/right/case; most other
/// headphones report `single`. Unknown values are nil, never 0.
public struct Battery: Equatable, Sendable {
    public var left: Int?
    public var right: Int?
    public var caseLevel: Int?
    public var single: Int?

    public init(left: Int? = nil, right: Int? = nil, caseLevel: Int? = nil, single: Int? = nil) {
        self.left = left
        self.right = right
        self.caseLevel = caseLevel
        self.single = single
    }

    public var isEmpty: Bool { left == nil && right == nil && caseLevel == nil && single == nil }

    /// The lowest earbud/headphone level: what to show when there's room for one number.
    public var headline: Int? {
        let buds = [left, right].compactMap { $0 }
        if let m = buds.min() { return m }
        return single
    }
}

public struct AudioDevice: Equatable, Sendable, Identifiable {
    /// Bluetooth address, e.g. "a1-b2-c3-d4-e5-f6". Stable identity.
    public var address: String
    public var name: String
    public var kind: DeviceKind
    public var battery: Battery?

    public var id: String { address }

    public init(address: String, name: String, kind: DeviceKind, battery: Battery? = nil) {
        self.address = address
        self.name = name
        self.kind = kind
        self.battery = battery
    }

    /// Classify by name. Apple doesn't expose the model through public API, and the
    /// default names ("Devin's AirPods Pro") are what people actually keep.
    public static func kind(forName name: String) -> DeviceKind {
        let n = name.lowercased()
        if n.contains("airpods max") { return .airpodsMax }
        if n.contains("airpods pro") { return .airpodsPro }
        if n.contains("airpods") { return .airpods }
        if n.contains("beats") || n.contains("powerbeats") { return .beats }
        return .other
    }
}

public enum DeviceEvent: Equatable, Sendable {
    case connected(AudioDevice)
    case disconnected(AudioDevice)

    public var device: AudioDevice {
        switch self {
        case .connected(let d), .disconnected(let d): return d
        }
    }

    public var isConnect: Bool {
        if case .connected = self { return true }
        return false
    }
}
