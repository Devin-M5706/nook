import Foundation

/// One accelerometer reading, in g, stamped with a monotonic time in seconds.
public struct AccelerationSample: Equatable, Sendable {
    public var time: TimeInterval
    public var x: Double
    public var y: Double
    public var z: Double

    public init(time: TimeInterval, x: Double, y: Double, z: Double) {
        self.time = time
        self.x = x
        self.y = y
        self.z = z
    }
}

/// Recognises a deliberate double tap on the MacBook's body from a stream of
/// accelerometer samples. Pure value type: no clocks, no I/O, so it is tested on
/// synthetic streams.
///
/// Per sample (constant work, no allocation):
/// 1. High-pass each axis by subtracting a slow moving average, then take the norm of
///    the residual. Per axis rather than the magnitude, because gravity dominates the
///    magnitude: a 0.1 g knock on the side of a level laptop changes |a| by only
///    0.005 g, but changes the residual by the full 0.1 g.
/// 2. An *impulse* is the residual crossing `impulseThreshold`. The samples right
///    after an onset are the same knock ringing out (`ringTime`) and are ignored.
/// 3. A double tap is two impulses `minGap...maxGap` apart that form an isolated pair:
///    quiet (below `quietThreshold`) for `preQuiet` before the first, quiet between
///    them once the first has rung out, and quiet for `postQuiet` after the second
///    rings out. That is what rejects typing, carrying the laptop and the lid moving:
///    those are sustained activity, never an isolated pair.
/// 4. After an event, `refractory` swallows everything (so a triple tap is one event).
public struct DoubleTapRecognizer: Sendable {
    public struct Configuration: Equatable, Sendable {
        /// Residual (g) that counts as a tap impulse.
        public var impulseThreshold: Double = 0.06
        /// Residual (g) below which the laptop counts as still.
        public var quietThreshold: Double = 0.025
        /// Time constant of the moving average that tracks gravity and posture.
        public var baselineTimeConstant: TimeInterval = 0.4
        /// How long one knock rings after its onset; ignored, not counted as activity.
        public var ringTime: TimeInterval = 0.06
        public var minGap: TimeInterval = 0.08
        public var maxGap: TimeInterval = 0.40
        public var preQuiet: TimeInterval = 0.25
        public var postQuiet: TimeInterval = 0.10
        public var refractory: TimeInterval = 0.70
        /// A gap in the stream longer than this (sensor paused, system slept) resets.
        public var maxSampleGap: TimeInterval = 0.5

        public init() {}

        /// Scales both thresholds: > 1 is more sensitive (lighter taps register).
        public func withSensitivity(_ s: Double) -> Configuration {
            var c = self
            let k = 1 / max(0.1, s)
            c.impulseThreshold *= k
            c.quietThreshold *= k
            return c
        }
    }

    private enum Phase: Sendable {
        case idle
        case first(TimeInterval)
        case second(TimeInterval)
        case refractory(until: TimeInterval)
    }

    public var configuration: Configuration

    private var phase: Phase = .idle
    private var baseline: (x: Double, y: Double, z: Double) = (0, 0, 0)
    private var lastTime: TimeInterval?
    /// Last time the residual exceeded `quietThreshold`.
    private var lastLoud: TimeInterval = 0

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// Forget all history (e.g. after the sensor restarts).
    public mutating func reset() {
        phase = .idle
        lastTime = nil
    }

    /// Feeds one sample. Returns true exactly when a double tap is recognised.
    public mutating func process(_ s: AccelerationSample) -> Bool {
        let c = configuration
        guard let previous = lastTime, s.time > previous, s.time - previous <= c.maxSampleGap else {
            // First sample, clock went backwards, or a gap: start over, and require a
            // full quiet period before anything counts.
            baseline = (s.x, s.y, s.z)
            lastTime = s.time
            lastLoud = s.time
            phase = .idle
            return false
        }
        let dt = s.time - previous
        lastTime = s.time

        let a = dt / (c.baselineTimeConstant + dt)
        baseline.x += a * (s.x - baseline.x)
        baseline.y += a * (s.y - baseline.y)
        baseline.z += a * (s.z - baseline.z)
        let rx = s.x - baseline.x, ry = s.y - baseline.y, rz = s.z - baseline.z
        let r2 = rx * rx + ry * ry + rz * rz
        let loud = r2 > c.quietThreshold * c.quietThreshold
        let impulse = r2 > c.impulseThreshold * c.impulseThreshold
        let t = s.time
        var fired = false

        switch phase {
        case .idle:
            if impulse, t - lastLoud >= c.preQuiet {
                phase = .first(t)
            }
        case .first(let t1):
            let since = t - t1
            if since < c.ringTime {
                break
            } else if impulse {
                phase = (since >= c.minGap && since <= c.maxGap) ? .second(t) : .idle
            } else if loud || since > c.maxGap {
                phase = .idle
            }
        case .second(let t2):
            let since = t - t2
            if since < c.ringTime {
                break
            } else if loud {
                phase = .idle   // more activity right after: typing, not a double tap
            } else if since >= c.ringTime + c.postQuiet {
                fired = true
                phase = .refractory(until: t2 + c.refractory)
            }
        case .refractory(let until):
            if t >= until { phase = .idle }
        }

        if loud { lastLoud = t }
        return fired
    }
}

// Synthesised here: Codable synthesis only works in the type's own file.
extension DoubleTapRecognizer.Configuration: Codable {}

/// Decodes the Apple Silicon SPU accelerometer's HID input report.
///
/// Verified on a MacBook (macOS 26.6, product 0x8104, usage page 0xFF00 / usage 3):
/// 22-byte reports, little-endian Int32 x, y, z at offsets 6, 10, 14, in units of
/// 1/65536 g (a laptop lying flat reads z ≈ -1.0).
public enum AccelerometerReport {
    public static let minimumLength = 18

    /// nil if the report is too short to hold the three axes.
    public static func parse(_ bytes: UnsafeRawBufferPointer) -> (x: Double, y: Double, z: Double)? {
        guard bytes.count >= minimumLength else { return nil }
        @inline(__always) func axis(_ o: Int) -> Double {
            let v = UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8
                | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24
            return Double(Int32(bitPattern: v)) / 65536
        }
        return (axis(6), axis(10), axis(14))
    }

    public static func parse(_ bytes: [UInt8]) -> (x: Double, y: Double, z: Double)? {
        bytes.withUnsafeBytes { parse($0) }
    }
}
