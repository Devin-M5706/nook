import Foundation

// STUB — owned by the Devices agent. Keep the public API below; fill in the bodies.
//
// Approach: CoreAudio kAudioHardwarePropertyDefaultOutputDevice listener.

@MainActor
public final class OutputDeviceMonitor {
    /// Fires on the main actor when the default output device changes.
    public var onChange: ((String?) -> Void)?
    /// Name of the current default output device ("Devin's AirPods Pro", "MacBook Pro Speakers").
    public private(set) var currentName: String?

    public init() {}

    public func start() {}
    public func stop() {}

    /// System output volume 0...1, nil if the device has no settable volume.
    public static func systemVolume() -> Float? { nil }
    public static func setSystemVolume(_ value: Float) {}
}
