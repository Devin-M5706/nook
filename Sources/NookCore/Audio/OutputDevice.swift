import AudioToolbox
import CoreAudio
import Foundation

/// Watches the system default output device via CoreAudio
/// (`kAudioHardwarePropertyDefaultOutputDevice`) and exposes system volume.
@MainActor
public final class OutputDeviceMonitor {
    /// Fires on the main actor when the default output device changes.
    public var onChange: ((String?) -> Void)?
    /// Name of the current default output device ("Alex's AirPods Pro", "MacBook Pro Speakers").
    public private(set) var currentName: String?

    private var listener: AudioObjectPropertyListenerBlock?
    private let log = TraceLog(category: "audio")

    public init() {}

    public func start() {
        guard listener == nil else { return }
        currentName = Self.defaultOutputName()
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            // Delivered on the main queue (see AddPropertyListenerBlock below).
            MainActor.assumeIsolated { self?.refresh() }
        }
        var addr = Self.defaultOutputAddress
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, block)
        if status == noErr { listener = block }
    }

    public func stop() {
        guard let block = listener else { return }
        var addr = Self.defaultOutputAddress
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, block)
        listener = nil
    }

    private func refresh() {
        let name = Self.defaultOutputName()
        guard name != currentName else { return }
        currentName = name
        // The device's name can be personal ("Alex's AirPods"): log only what kind it is.
        log.info("default output changed", ["output.airpods": .bool(Self.isAirPods(name: name)),
                                              "output.present": .bool(name != nil)])
        Trace.event("audio.output_changed")
        onChange?(name)
    }

    /// True when an output device name looks like AirPods (any model).
    nonisolated public static func isAirPods(name: String?) -> Bool {
        guard let name else { return false }
        return AudioDevice.kind(forName: name).isAirPods
    }

    // MARK: - Device lookup

    nonisolated private static var defaultOutputAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
    }

    /// The current default output device ID, nil if none.
    nonisolated public static func defaultOutputDeviceID() -> AudioDeviceID? {
        var addr = defaultOutputAddress
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        guard status == noErr, id != kAudioObjectUnknown else { return nil }
        return id
    }

    /// Name of the current default output device, nil if none.
    nonisolated public static func defaultOutputName() -> String? {
        guard let id = defaultOutputDeviceID() else { return nil }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &name)
        guard status == noErr, let cf = name?.takeRetainedValue() else { return nil }
        let s = cf as String
        return s.isEmpty ? nil : s
    }

    // MARK: - Volume

    nonisolated private static func mainVolumeAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
    }

    nonisolated private static func channelVolumeAddress(_ channel: UInt32) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: channel)
    }

    nonisolated private static func isSettable(_ id: AudioDeviceID, _ addr: AudioObjectPropertyAddress) -> Bool {
        var a = addr
        guard AudioObjectHasProperty(id, &a) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(id, &a, &settable) == noErr && settable.boolValue
    }

    nonisolated private static func readFloat(_ id: AudioDeviceID, _ addr: AudioObjectPropertyAddress) -> Float? {
        var a = addr
        guard AudioObjectHasProperty(id, &a) else { return nil }
        var v = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr else { return nil }
        return v
    }

    nonisolated private static func writeFloat(_ id: AudioDeviceID, _ addr: AudioObjectPropertyAddress, _ value: Float) -> Bool {
        var a = addr
        var v = Float32(value)
        return AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr
    }

    /// Channels 1 and 2 that have a settable volume scalar (fallback when there's no
    /// virtual main volume).
    nonisolated private static func settableChannels(_ id: AudioDeviceID) -> [UInt32] {
        [1, 2].filter { isSettable(id, channelVolumeAddress($0)) }
    }

    /// System output volume 0...1, nil if the device has no settable volume.
    nonisolated public static func systemVolume() -> Float? {
        guard let id = defaultOutputDeviceID() else { return nil }
        let main = mainVolumeAddress()
        if isSettable(id, main), let v = readFloat(id, main) { return clamp(v) }
        let values = settableChannels(id).compactMap { readFloat(id, channelVolumeAddress($0)) }
        guard !values.isEmpty else { return nil }
        return clamp(values.reduce(0, +) / Float(values.count))
    }

    nonisolated public static func setSystemVolume(_ value: Float) {
        guard let id = defaultOutputDeviceID() else { return }
        let v = clamp(value)
        let main = mainVolumeAddress()
        if isSettable(id, main), writeFloat(id, main, v) { return }
        for ch in settableChannels(id) { _ = writeFloat(id, channelVolumeAddress(ch), v) }
    }

    nonisolated static func clamp(_ v: Float) -> Float {
        guard v.isFinite else { return 0 }
        return min(max(v, 0), 1)
    }
}
