import Foundation
import IOKit
import IOKit.hid
import os

private let log = Logger(subsystem: "io.github.devin-m5706.nook", category: "tap")

/// Detects a double tap on the MacBook's body with the Apple Silicon accelerometer.
///
/// The accelerometer is an `AppleSPUHIDDriver` HID service (vendor usage page 0xFF00,
/// usage 3). It idles with `ReportInterval = 0` and sends nothing until that registry
/// property is set; on the Mac this was written against (macOS 26.6) an ordinary user
/// process may set it, on others the write may be refused, which reads as
/// `.needsAdmin`. Nothing here ever asks for a password, runs sudo or installs a helper.
///
/// Only the accelerometer device is opened (never the keyboard/trackpad that the same
/// usage match can return), so no Input Monitoring prompt is triggered.
///
/// Experimental. Call `stop()` before releasing the detector.
@MainActor
public final class TapDetector {
    public enum Availability: Equatable, Sendable {
        case unknown
        case available
        /// The sensor exists but can't be read without root.
        case needsAdmin
        /// No accelerometer found on this Mac.
        case unsupported
    }

    public private(set) var availability: Availability = .unknown {
        didSet { if availability != oldValue { onAvailabilityChange?(availability) } }
    }
    /// Fires on the main actor on a double tap on the MacBook's body.
    public var onDoubleTap: (() -> Void)?
    /// Fires on the main actor when `availability` changes. `start()` returns `.unknown`
    /// while it waits for the first report; this reports the verdict (≤ ~1.5 s later).
    public var onAvailabilityChange: ((Availability) -> Void)?

    /// Tap sensitivity: 1 is the default, > 1 registers lighter taps (more false
    /// positives), < 1 needs firmer taps. Safe to change while running.
    public var sensitivity: Double = 1 {
        didSet { applyConfiguration() }
    }

    /// Thresholds and timings before `sensitivity` scales them: the defaults, or the
    /// result of `TapCalibration`. Safe to change while running.
    public var baseConfiguration = DoubleTapRecognizer.Configuration() {
        didSet { applyConfiguration() }
    }

    /// Every accelerometer sample, on the main actor (~200/s). For calibration only:
    /// leave nil otherwise.
    public var onSample: ((AccelerationSample) -> Void)?

    private func applyConfiguration() {
        recognizer.configuration = baseConfiguration.withSensitivity(sensitivity)
    }

    /// Requested sensor period in microseconds. Measured: 5000 → ~200 reports/s.
    /// Enough to catch a knock's onset; 1000 gives ~800/s for no benefit.
    private static let reportInterval = 5000
    private static let firstReportTimeout: TimeInterval = 1.5
    private static let stallTimeout: TimeInterval = 2.0

    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private var service: io_service_t = 0
    private var originalInterval: Int?
    private var buffer: UnsafeMutablePointer<UInt8>?
    private var bufferSize = 0
    private var recognizer = DoubleTapRecognizer()
    private var lastReport: TimeInterval = 0
    private var probeTimer: Timer?
    private var watchdog: Timer?
    private var ticksToSeconds: Double = 1e-9

    public init() {
        var tb = mach_timebase_info_data_t()
        if mach_timebase_info(&tb) == KERN_SUCCESS, tb.denom != 0 {
            ticksToSeconds = Double(tb.numer) / Double(tb.denom) / 1e9
        }
    }

    public var isRunning: Bool { device != nil }

    /// Opens the sensor and starts detecting. Returns the availability known so far:
    /// `.unsupported` or `.needsAdmin` immediately when that is certain, otherwise
    /// `.unknown` until the first report arrives (then `.available`) or the timeout
    /// passes with none (then `.needsAdmin`); watch `onAvailabilityChange`.
    /// Never prompts for a password or escalates.
    @discardableResult
    public func start() -> Availability {
        #if APP_STORE
        // App Store build: the motion sensor is an undocumented device the sandbox
        // won't open, so tap-to-switch doesn't exist there.
        return .unsupported
        #else
        guard device == nil else { return availability }

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDPrimaryUsagePageKey: 0xFF00,
            kIOHIDPrimaryUsageKey: 3,
        ] as CFDictionary)
        let candidates = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
        // The same usage pair is also the primary usage of the internal keyboard /
        // trackpad transport (AppleHIDTransportHIDDevice). Keep only the SPU device.
        guard let device = candidates.first(where: { d in
            Self.intProperty(d, kIOHIDPrimaryUsagePageKey) == 0xFF00
                && Self.intProperty(d, kIOHIDPrimaryUsageKey) == 3
                && IOObjectConformsTo(IOHIDDeviceGetService(d), "AppleSPUHIDDevice") != 0
        }) else {
            log.info("no accelerometer device")
            availability = .unsupported
            return availability
        }
        // ReportInterval lives on the AppleSPUHIDDriver child of the device.
        let service = Self.driverService(under: IOHIDDeviceGetService(device))

        // Turn the sensor on.
        if service != 0 {
            originalInterval = IORegistryEntryCreateCFProperty(service, "ReportInterval" as CFString,
                                                              kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? Int
            let kr = Self.setInterval(service, Self.reportInterval)
            log.info("set ReportInterval: \(Self.hex(kr), privacy: .public)")
            if Self.isPermissionError(kr) {
                IOObjectRelease(service)
                availability = .needsAdmin
                return availability
            }
        }

        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let openResult = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        log.info("IOHIDDeviceOpen: \(Self.hex(openResult), privacy: .public)")
        guard openResult == kIOReturnSuccess else {
            IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            restoreInterval(service)
            if service != 0 { IOObjectRelease(service) }
            availability = Self.isPermissionError(openResult) ? .needsAdmin : .unsupported
            return availability
        }

        let size = max(64, Self.intProperty(device, kIOHIDMaxInputReportSizeKey) ?? 64)
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        self.manager = manager
        self.device = device
        self.service = service
        self.buffer = buffer
        self.bufferSize = size
        recognizer.reset()
        lastReport = 0

        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportWithTimeStampCallback(device, buffer, size, { ctx, result, _, _, _, report, length, timestamp in
            guard result == kIOReturnSuccess, let ctx else { return }
            let me = Unmanaged<TapDetector>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated {
                me.handle(report: UnsafeRawBufferPointer(start: report, count: length), timestamp: timestamp)
            }
        }, context)

        availability = .unknown
        let probe = Timer(timeInterval: Self.firstReportTimeout, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isRunning, self.lastReport == 0 else { return }
                log.info("no reports within \(Self.firstReportTimeout)s")
                self.stop()
                self.availability = .needsAdmin
            }
        }
        RunLoop.main.add(probe, forMode: .common)
        probeTimer = probe
        return availability
        #endif
    }

    public func stop() {
        probeTimer?.invalidate()
        probeTimer = nil
        watchdog?.invalidate()
        watchdog = nil
        if let device {
            IOHIDDeviceRegisterInputReportWithTimeStampCallback(device, buffer!, bufferSize, nil, nil)
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
            IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        }
        if service != 0 {
            restoreInterval(service)
            IOObjectRelease(service)
            service = 0
        }
        buffer?.deallocate()
        buffer = nil
        device = nil
        manager = nil
    }

    // MARK: Private

    private func handle(report: UnsafeRawBufferPointer, timestamp: UInt64) {
        guard let a = AccelerometerReport.parse(report) else { return }
        let t = Double(timestamp) * ticksToSeconds
        if lastReport == 0 { firstReport() }
        lastReport = t
        let sample = AccelerationSample(time: t, x: a.x, y: a.y, z: a.z)
        onSample?(sample)
        if recognizer.process(sample) {
            log.info("double tap")
            onDoubleTap?()
        }
    }

    private func firstReport() {
        probeTimer?.invalidate()
        probeTimer = nil
        availability = .available
        // Sleep/wake can switch the sensor back off: if reports stall, turn it on again.
        let watchdog = Timer(timeInterval: Self.stallTimeout, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkStall() }
        }
        watchdog.tolerance = 0.5
        RunLoop.main.add(watchdog, forMode: .common)
        self.watchdog = watchdog
    }

    private func checkStall() {
        guard service != 0 else { return }
        let now = Double(mach_absolute_time()) * ticksToSeconds
        if now - lastReport > Self.stallTimeout {
            let kr = Self.setInterval(service, Self.reportInterval)
            log.info("reports stalled; re-enabling: \(Self.hex(kr), privacy: .public)")
            recognizer.reset()
        }
    }

    /// Put the sensor back the way we found it, unless someone else has since changed it.
    private func restoreInterval(_ service: io_service_t) {
        guard service != 0, let original = originalInterval, original != Self.reportInterval else { return }
        let current = IORegistryEntryCreateCFProperty(service, "ReportInterval" as CFString,
                                                     kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Int
        if current == Self.reportInterval { _ = Self.setInterval(service, original) }
        originalInterval = nil
    }

    /// The first AppleSPUHIDDriver below `deviceService` (device → IOHIDInterface →
    /// driver), retained; 0 if none.
    private static func driverService(under deviceService: io_service_t) -> io_service_t {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(deviceService, kIOServicePlane,
                                            IOOptionBits(kIORegistryIterateRecursively),
                                            &iterator) == KERN_SUCCESS else {
            return 0
        }
        defer { IOObjectRelease(iterator) }
        while case let child = IOIteratorNext(iterator), child != 0 {
            if IOObjectConformsTo(child, "AppleSPUHIDDriver") != 0 { return child }
            IOObjectRelease(child)
        }
        return 0
    }

    private static func setInterval(_ service: io_service_t, _ value: Int) -> kern_return_t {
        IORegistryEntrySetCFProperty(service, "ReportInterval" as CFString, value as CFNumber)
    }

    private static func intProperty(_ device: IOHIDDevice, _ key: String) -> Int? {
        IOHIDDeviceGetProperty(device, key as CFString) as? Int
    }

    static func isPermissionError(_ r: IOReturn) -> Bool {
        r == kIOReturnNotPermitted || r == kIOReturnNotPrivileged || r == kIOReturnExclusiveAccess
    }

    private static func hex(_ r: IOReturn) -> String {
        String(format: "0x%08x", UInt32(bitPattern: r))
    }
}
