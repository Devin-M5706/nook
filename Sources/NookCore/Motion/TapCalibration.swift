import Foundation

/// Tunes `DoubleTapRecognizer.Configuration` to one person's knocks on one Mac.
///
/// The user records a few seconds of double knocks. From that stream we measure the
/// resting noise floor, how hard each knock lands, how long it rings, and the gap
/// between the two knocks of a pair, then set the thresholds and timings from those
/// numbers instead of guesses. Pure: tested on synthetic streams.
public enum TapCalibration {
    public struct Result: Equatable, Sendable {
        public var configuration: DoubleTapRecognizer.Configuration
        /// Knocks heard in the recording.
        public var knocks: Int
        /// Resting residual (g), roughly the 60th percentile.
        public var noise: Double
        /// Typical knock peak (g).
        public var typicalPeak: Double
    }

    public enum Failure: Error, Equatable {
        /// Fewer than ~200 samples: the sensor wasn't sending.
        case noData
        /// Heard this many knocks; need at least `minimumKnocks`.
        case tooFewKnocks(Int)
    }

    public static let minimumKnocks = 4

    /// One knock found in the recording.
    struct Knock: Equatable {
        var onset: TimeInterval
        var peak: Double
        /// Onset until it settles back near the noise floor.
        var ring: TimeInterval
    }

    public static func analyze(_ samples: [AccelerationSample],
                               base: DoubleTapRecognizer.Configuration = .init()) -> Swift.Result<Result, Failure> {
        guard samples.count >= 200 else { return .failure(.noData) }
        let residuals = highPass(samples, timeConstant: base.baselineTimeConstant)
        // Skip the first half second while the baseline settles.
        let settled = residuals.drop { $0.t - residuals[0].t < 0.5 }
        guard settled.count >= 100 else { return .failure(.noData) }

        let noise = percentile(settled.map(\.r), 0.6)
        let knocks = findKnocks(Array(settled), noise: noise)
        guard knocks.count >= minimumKnocks else { return .failure(.tooFewKnocks(knocks.count)) }

        let peaks = knocks.map(\.peak).sorted()
        let typical = percentile(peaks, 0.5)
        var c = base
        // Catch the softest knocks with headroom, but stay well above resting noise.
        c.impulseThreshold = clamp(0.5 * percentile(peaks, 0.2), lo: max(4 * noise, 0.004), hi: 0.25)
        c.quietThreshold = clamp(max(2.5 * noise, 0.3 * c.impulseThreshold),
                                 lo: 0.002, hi: 0.7 * c.impulseThreshold)
        c.ringTime = clamp(percentile(knocks.map(\.ring), 0.9) + 0.02, lo: 0.04, hi: 0.3)

        // Gaps between the two knocks of a pair (anything under a second apart).
        let gaps = zip(knocks, knocks.dropFirst()).map { $1.onset - $0.onset }.filter { $0 < 1.0 }
        if let longest = gaps.max(), let shortest = gaps.min() {
            c.maxGap = clamp(longest * 1.4, lo: 0.4, hi: 0.9)
            c.minGap = clamp(shortest * 0.6, lo: 0.05, hi: 0.2)
        }
        // The second knock is only looked for once the first has rung out.
        if c.ringTime > c.minGap { c.ringTime = c.minGap * 0.9 }
        c.preQuiet = 0.2
        return .success(Result(configuration: c, knocks: knocks.count, noise: noise, typicalPeak: typical))
    }

    // MARK: Internals

    /// Same per-axis high-pass the recognizer uses: residual norm at each sample.
    static func highPass(_ samples: [AccelerationSample], timeConstant: TimeInterval) -> [(t: TimeInterval, r: Double)] {
        guard let first = samples.first else { return [] }
        var bx = first.x, by = first.y, bz = first.z, last = first.time
        var out: [(t: TimeInterval, r: Double)] = []
        out.reserveCapacity(samples.count)
        for s in samples {
            let dt = max(0, s.time - last)
            last = s.time
            let a = dt / (timeConstant + dt)
            bx += a * (s.x - bx); by += a * (s.y - by); bz += a * (s.z - bz)
            let rx = s.x - bx, ry = s.y - by, rz = s.z - bz
            out.append((s.time, (rx * rx + ry * ry + rz * rz).squareRoot()))
        }
        return out
    }

    /// Events that rise well above the noise and settle again.
    static func findKnocks(_ series: [(t: TimeInterval, r: Double)], noise: Double) -> [Knock] {
        let rise = max(6 * noise, 0.006)
        let settle = max(2 * noise, 0.4 * rise)
        let settleHold: TimeInterval = 0.03
        var knocks: [Knock] = []
        var current: Knock?
        var quietSince: TimeInterval?

        for (t, r) in series {
            if var k = current {
                k.peak = max(k.peak, r)
                if r < settle {
                    if quietSince == nil { quietSince = t }
                    if let q = quietSince, t - q >= settleHold {
                        k.ring = q - k.onset
                        knocks.append(k)
                        current = nil
                        quietSince = nil
                        continue
                    }
                } else {
                    quietSince = nil
                }
                current = k
            } else if r > rise {
                current = Knock(onset: t, peak: r, ring: 0)
                quietSince = nil
            }
        }
        // A knock still ringing when the recording stopped doesn't count.
        return knocks
    }

    static func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let i = Int((Double(sorted.count - 1) * p).rounded())
        return sorted[min(max(i, 0), sorted.count - 1)]
    }

    static func clamp(_ v: Double, lo: Double, hi: Double) -> Double { min(max(v, lo), max(lo, hi)) }
}
