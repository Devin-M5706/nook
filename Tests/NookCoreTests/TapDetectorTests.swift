import Foundation
import Testing
@testable import NookCore

/// Synthetic accelerometer streams at the rate the real sensor runs at (~200 Hz).
private struct Stream {
    static let rate = 200.0
    var duration: TimeInterval = 3
    /// Deterministic sensor noise, ~0.002 g (measured idle noise is ≤ 0.005 g).
    var noise = 0.002
    /// Knocks: (time, amplitude in g, axis 0=x 1=y 2=z).
    var knocks: [(TimeInterval, Double, Int)] = []
    /// Extra per-sample motion added on top (shaking, tilting).
    var motion: ((TimeInterval) -> (Double, Double, Double))?

    func samples() -> [AccelerationSample] {
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func rnd() -> Double {   // LCG in [-1, 1]
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53) * 2 - 1
        }
        let n = Int(duration * Self.rate)
        return (0..<n).map { i in
            let t = 100 + Double(i) / Self.rate
            var v = [rnd() * noise, rnd() * noise, -1 + rnd() * noise]
            for (at, amp, axis) in knocks where t >= at {
                // A knock: a sharp spike that rings out within ~40 ms.
                let k = (t - at) * Self.rate
                if k < 20 { v[axis] += amp * exp(-k / 2) * cos(k * 2.1) }
            }
            if let motion {
                let m = motion(t - 100)
                v[0] += m.0; v[1] += m.1; v[2] += m.2
            }
            return AccelerationSample(time: t, x: v[0], y: v[1], z: v[2])
        }
    }
}

private func events(_ stream: Stream, _ config: DoubleTapRecognizer.Configuration = .init()) -> Int {
    var r = DoubleTapRecognizer(configuration: config)
    return stream.samples().reduce(0) { $0 + (r.process($1) ? 1 : 0) }
}

private func taps(_ times: [TimeInterval], amp: Double = 0.3, axis: Int = 2) -> [(TimeInterval, Double, Int)] {
    times.map { (100 + $0, amp, axis) }
}

@Suite struct TapDetectorTests {
    @Test func cleanDoubleTapIsOneEvent() {
        #expect(events(Stream(knocks: taps([1.0, 1.2]))) == 1)
    }

    @Test func doubleTapAtTheGapLimits() {
        #expect(events(Stream(knocks: taps([1.0, 1.1]))) == 1)
        #expect(events(Stream(knocks: taps([1.0, 1.38]))) == 1)
    }

    @Test func singleTapIsNothing() {
        #expect(events(Stream(knocks: taps([1.0]))) == 0)
    }

    @Test func tripleTapIsNotADoubleTap() {
        // It used to fire on the first two knocks before the third landed.
        #expect(events(Stream(knocks: taps([1.0, 1.2, 1.4]))) == 0)
        #expect(events(Stream(knocks: taps([1.0, 1.18, 1.36]))) == 0)
        #expect(events(Stream(knocks: taps([1.0, 1.35, 1.7]))) == 0)
    }

    @Test func longRingingKnocksStillPair() {
        // A hard knock rings through zero many times; that must not count as extra
        // knocks (it used to re-arm on each zero crossing and discard the pair).
        var s = Stream(knocks: [])
        s.motion = { t in
            var v = 0.0
            for k in [1.0, 1.2] where t >= k && t < k + 0.5 {
                v += 0.18 * exp(-(t - k) / 0.07) * cos(2 * .pi * 60 * (t - k))
            }
            return (v, 0.5 * v, 0)
        }
        #expect(events(s) == 1)
    }

    @Test func twoTapsTooFarApartAreNothing() {
        #expect(events(Stream(knocks: taps([1.0, 1.6]))) == 0)
    }

    @Test func twoSeparateDoubleTapsAreTwoEvents() {
        #expect(events(Stream(duration: 4, knocks: taps([0.8, 1.0, 2.5, 2.7]))) == 2)
    }

    @Test func knockOnTheSideCounts() {
        // Gravity is on z; a sideways knock barely changes |a| but is a clear residual.
        #expect(events(Stream(knocks: taps([1.0, 1.2], amp: 0.2, axis: 0))) == 1)
    }

    @Test func lightTapsBelowThresholdAreIgnoredUnlessSensitive() {
        let light = Stream(knocks: taps([1.0, 1.2], amp: 0.035))
        #expect(events(light) == 0)
        #expect(events(light, DoubleTapRecognizer.Configuration().withSensitivity(2)) == 1)
    }

    @Test func continuousShakingIsNothing() {
        let shaking = Stream(duration: 5, motion: { t in
            (0.3 * sin(2 * .pi * 4 * t), 0.1 * sin(2 * .pi * 3 * t), 0)
        })
        #expect(events(shaking) == 0)
    }

    @Test func shakingWithTapsInsideIsNothing() {
        // Carrying the laptop: knocks happen, but never out of stillness.
        var s = Stream(duration: 5, knocks: taps([1.0, 1.2, 2.5, 2.7, 3.6, 3.8]))
        s.motion = { t in (0.15 * sin(2 * .pi * 2.5 * t), 0, 0.05 * sin(2 * .pi * 7 * t)) }
        #expect(events(s) == 0)
    }

    @Test func typingIsNothing() {
        // Fast typing: a keystroke every 80–150 ms for 5 s. Most land below the tap
        // threshold but above the quiet threshold; every fourth is hard enough to
        // look like a tap on its own.
        var seed: UInt64 = 42
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
        var knocks: [(TimeInterval, Double, Int)] = []
        var t = 1.0
        var i = 0
        while t < 6 {
            knocks.append((100 + t, i % 4 == 0 ? 0.12 : 0.04, 2))
            t += 0.08 + 0.07 * next()
            i += 1
        }
        #expect(events(Stream(duration: 7, knocks: knocks)) == 0)
    }

    @Test func slowTiltIsNothing() {
        // The lid moving / laptop being picked up and set down at an angle.
        let tilt = Stream(duration: 4, motion: { t in
            let angle = min(max(t - 1, 0), 1) * 0.5   // 0.5 rad over one second
            return (sin(angle), 0, 1 - cos(angle))
        })
        #expect(events(tilt) == 0)
    }

    @Test func aGapInTheStreamResets() {
        var r = DoubleTapRecognizer()
        let samples = Stream(knocks: taps([1.0])).samples()
        let first = samples.prefix(Int(1.05 * Stream.rate))
        for s in first { _ = r.process(s) }
        // Sensor paused for 2 s; the next knock must not pair with the one before.
        let later = Stream(knocks: taps([1.0])).samples().map {
            AccelerationSample(time: $0.time + 2, x: $0.x, y: $0.y, z: $0.z)
        }
        #expect(later.reduce(0) { $0 + (r.process($1) ? 1 : 0) } == 0)
    }

    @Test func parsesARealReport() {
        // Captured from this Mac's AppleSPUHIDDevice, lying flat on a desk.
        let bytes: [UInt8] = [0x78, 0x3e, 0x00, 0x00, 0x00, 0x00, 0xa1, 0xfc, 0xff, 0xff, 0x4d, 0xfd,
                              0xff, 0xff, 0x48, 0x00, 0xff, 0xff, 0x00, 0x21, 0x1d, 0x00]
        let a = AccelerometerReport.parse(bytes)
        #expect(a != nil)
        #expect(abs(a!.x - -0.01317) < 0.0001)
        #expect(abs(a!.y - -0.01054) < 0.0001)
        #expect(abs(a!.z - -0.99890) < 0.0001)
        #expect(AccelerometerReport.parse(Array(bytes.prefix(17))) == nil)
    }
}
