import Foundation
import Testing
@testable import NookCore

/// A level laptop (z = -1 g) with deterministic sensor noise and decaying knocks.
private func stream(duration: Double, knockAt: [Double], peak: Double, ring: Double,
                    noise: Double = 0.0015, rate: Double = 200) -> [AccelerationSample] {
    var out: [AccelerationSample] = []
    var seed: UInt64 = 42
    func rnd() -> Double {   // LCG in -1...1
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(Int64(bitPattern: seed >> 11) % 2000) / 1000 - 1
    }
    let n = Int(duration * rate)
    for i in 0..<n {
        let t = Double(i) / rate
        var x = noise * rnd(), y = noise * rnd()
        for k in knockAt where t >= k && t < k + ring * 3 {
            let dt = t - k
            // Damped oscillation: rings for roughly `ring` seconds.
            let v = peak * exp(-dt / (ring / 2.5)) * cos(2 * .pi * 60 * dt)
            x += v; y += 0.5 * v
        }
        out.append(AccelerationSample(time: t, x: x, y: y, z: -1 + noise * rnd()))
    }
    return out
}

/// Count double taps a configuration recognises in a stream.
private func detections(_ samples: [AccelerationSample], _ c: DoubleTapRecognizer.Configuration) -> Int {
    var r = DoubleTapRecognizer(configuration: c)
    return samples.reduce(0) { $0 + (r.process($1) ? 1 : 0) }
}

@Suite struct TapCalibrationTests {
    // Pairs 0.25 s apart, a second and a half between pairs.
    let pairs: [Double] = [1.0, 1.25, 2.8, 3.05, 4.6, 4.85, 6.4, 6.65]

    @Test func softRingingKnocksAreMissedByDefaultsButCaughtAfterCalibration() throws {
        let recording = stream(duration: 8, knockAt: pairs, peak: 0.03, ring: 0.12)
        #expect(detections(recording, .init()) == 0)

        let result = try TapCalibration.analyze(recording).get()
        #expect(result.knocks == 8)
        #expect(result.configuration.impulseThreshold < 0.03)
        #expect(result.configuration.ringTime >= 0.08)

        // A fresh session with the same kind of knocks now registers each pair.
        let later = stream(duration: 8, knockAt: pairs.map { $0 + 0.3 }, peak: 0.03, ring: 0.12)
        #expect(detections(later, result.configuration) == 4)
    }

    @Test func calibratedConfigStillIgnoresRestingNoise() throws {
        let recording = stream(duration: 8, knockAt: pairs, peak: 0.03, ring: 0.12)
        let config = try TapCalibration.analyze(recording).get().configuration
        let quiet = stream(duration: 10, knockAt: [], peak: 0, ring: 0.1)
        #expect(detections(quiet, config) == 0)
        #expect(config.impulseThreshold > 4 * 0.0015 * 0.5)
    }

    @Test func tooFewKnocksAndNoDataFail() {
        let two = stream(duration: 8, knockAt: [2.0, 2.25], peak: 0.05, ring: 0.06)
        #expect(TapCalibration.analyze(two) == .failure(.tooFewKnocks(2)))
        #expect(TapCalibration.analyze([]) == .failure(.noData))
    }

    @Test func configurationRoundTripsThroughJSON() throws {
        var c = DoubleTapRecognizer.Configuration()
        c.impulseThreshold = 0.021
        let data = try JSONEncoder().encode(c)
        #expect(try JSONDecoder().decode(DoubleTapRecognizer.Configuration.self, from: data) == c)
    }
}
