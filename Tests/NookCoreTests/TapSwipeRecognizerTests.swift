import Foundation
import Testing
@testable import NookCore

private func run(_ deltas: [(Double, Double)], _ r: inout SwipeRecognizer) -> [SwipeRecognizer.Direction] {
    var out: [SwipeRecognizer.Direction] = []
    for (i, d) in deltas.enumerated() {
        if let dir = r.handle(phase: i == 0 ? .began : .changed, dx: d.0, dy: d.1) { out.append(dir) }
    }
    _ = r.handle(phase: .ended, dx: 0, dy: 0)
    return out
}

private func run(_ deltas: [(Double, Double)]) -> [SwipeRecognizer.Direction] {
    var r = SwipeRecognizer()
    return run(deltas, &r)
}

@Suite struct TapSwipeRecognizerTests {
    @Test func leftSwipeFiresOnce() {
        #expect(run(Array(repeating: (-8, 0.5), count: 20)) == [.left])
    }

    @Test func rightSwipeFiresOnce() {
        #expect(run(Array(repeating: (6, -1), count: 20)) == [.right])
    }

    @Test func shortSwipeDoesNothing() {
        #expect(run(Array(repeating: (-5, 0), count: 7)) == [])   // 35 pt < 40
    }

    @Test func verticalScrollIsIgnored() {
        #expect(run(Array(repeating: (1, 10), count: 30)) == [])
    }

    @Test func verticalStartLocksTheGesture() {
        // Starts as a scroll, then drifts sideways: still a scroll.
        let deltas = Array(repeating: (0.0, 5.0), count: 4) + Array(repeating: (-10.0, 0.0), count: 10)
        #expect(run(deltas) == [])
    }

    @Test func diagonalNeedsHorizontalDominance() {
        #expect(run(Array(repeating: (-5, 4), count: 20)) == [])
    }

    @Test func eachGestureCanFire() {
        var r = SwipeRecognizer()
        #expect(run(Array(repeating: (-10, 0), count: 10), &r) == [.left])
        #expect(run(Array(repeating: (10, 0), count: 10), &r) == [.right])
    }

    @Test func missedBeganStillWorks() {
        var r = SwipeRecognizer()
        var out: [SwipeRecognizer.Direction] = []
        for _ in 0..<10 { if let d = r.handle(phase: .changed, dx: -10, dy: 0) { out.append(d) } }
        #expect(out == [.left])
    }
}
