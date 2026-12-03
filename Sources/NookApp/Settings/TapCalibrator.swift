import Foundation
import NookCore
import Observation

/// Drives the "Calibrate knocks" window: records a few seconds of the user's double
/// knocks, tunes the recognizer from them (`TapCalibration`), then lets them test it.
@MainActor
@Observable
final class TapCalibrator {
    enum Phase: Equatable {
        case ready
        case recording
        case success(String)
        case failure(String)
    }

    private(set) var phase: Phase = .ready
    /// 0...1 through the recording.
    private(set) var progress: Double = 0
    /// 0...1 live meter of how hard the Mac is being knocked.
    private(set) var level: Double = 0
    private(set) var knocksHeard = 0
    /// Double knocks recognised while testing; `lastHit` drives the flash.
    private(set) var hits = 0
    private(set) var lastHit: Date?

    let duration: TimeInterval = 8

    var isRecording: Bool { phase == .recording }
    var isTesting: Bool {
        if case .success = phase { return true }
        return false
    }

    @ObservationIgnored private let tap: TapDetector
    @ObservationIgnored private let onCalibrated: (DoubleTapRecognizer.Configuration?) -> Void
    @ObservationIgnored private var samples: [AccelerationSample] = []
    @ObservationIgnored private var started: Date?
    @ObservationIgnored private var timer: Timer?
    // Meter: the same per-axis high-pass the recognizer uses.
    @ObservationIgnored private var baseline: (x: Double, y: Double, z: Double)?
    @ObservationIgnored private var lastTime: TimeInterval = 0
    @ObservationIgnored private var lastLoud: TimeInterval = 0

    init(tap: TapDetector, onCalibrated: @escaping (DoubleTapRecognizer.Configuration?) -> Void) {
        self.tap = tap
        self.onCalibrated = onCalibrated
    }

    func start() {
        guard tap.isRunning else {
            phase = .failure("The motion sensor isn't running. Turn on \"Double-tap the MacBook to switch\" in Settings first.")
            return
        }
        samples.removeAll(keepingCapacity: true)
        baseline = nil
        knocksHeard = 0
        progress = 0
        level = 0
        hits = 0
        phase = .recording
        started = Date()
        tap.onSample = { [weak self] s in self?.ingest(s) }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        tap.onSample = nil
        if phase == .recording { phase = .ready }
    }

    /// Forget the calibration and go back to the built-in thresholds.
    func resetToDefault() {
        cancel()
        onCalibrated(nil)
        phase = .ready
    }

    /// Called by AppDelegate instead of switching pages while this window is testing.
    func registerHit() {
        hits += 1
        lastHit = Date()
    }

    // MARK: Private

    private func tick() {
        guard let started else { return }
        progress = min(1, Date().timeIntervalSince(started) / duration)
        level *= 0.85
        if progress >= 1 { finish() }
    }

    private func ingest(_ s: AccelerationSample) {
        samples.append(s)
        guard var b = baseline else {
            baseline = (s.x, s.y, s.z)
            lastTime = s.time
            return
        }
        let dt = max(0, s.time - lastTime)
        lastTime = s.time
        let a = dt / (0.4 + dt)
        b.x += a * (s.x - b.x); b.y += a * (s.y - b.y); b.z += a * (s.z - b.z)
        baseline = b
        let r = ((s.x - b.x) * (s.x - b.x) + (s.y - b.y) * (s.y - b.y) + (s.z - b.z) * (s.z - b.z)).squareRoot()
        // Square-root scale so soft knocks still move the meter visibly.
        level = max(level, min(1, (r / 0.12).squareRoot()))
        if r > 0.01 {
            if s.time - lastLoud > 0.12 { knocksHeard += 1 }
            lastLoud = s.time
        }
    }

    private func finish() {
        timer?.invalidate()
        timer = nil
        tap.onSample = nil
        switch TapCalibration.analyze(samples) {
        case .success(let result):
            onCalibrated(result.configuration)
            phase = .success("Heard \(result.knocks) knocks. Now try a double knock: the circle lights up each time it's recognised.")
        case .failure(.noData):
            phase = .failure("The sensor didn't send any data. Quit and reopen Nook, then try again.")
        case .failure(.tooFewKnocks(let n)):
            phase = .failure("Heard \(n) \(n == 1 ? "knock" : "knocks"); need at least \(TapCalibration.minimumKnocks). Knock a little firmer, and pause between pairs.")
        }
        level = 0
    }
}
