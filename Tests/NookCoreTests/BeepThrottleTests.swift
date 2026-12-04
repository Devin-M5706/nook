import Foundation
import Testing
@testable import NookCore

private let t0 = Date(timeIntervalSince1970: 1000)
private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

/// Asks `throttle` at each offset (seconds after t0) in turn; returns which calls fired.
private func fires(_ throttle: inout BeepThrottle, _ offsets: [TimeInterval]) -> [Bool] {
    offsets.map { throttle.shouldFire(at: at($0)) }
}

@Suite struct BeepThrottleTests {
    @Test func firstCallFiresAndRecords() {
        var throttle = BeepThrottle()
        let fired = throttle.shouldFire(at: t0)
        #expect(fired)
        #expect(throttle.lastFired == t0)
    }

    @Test func secondCallWithinTheIntervalIsBlocked() {
        var throttle = BeepThrottle(interval: 2)
        let fired = fires(&throttle, [0, 0, 1.99])
        #expect(fired == [true, false, false])
        #expect(throttle.lastFired == t0)
    }

    @Test func callAtExactlyTheIntervalFires() {
        var throttle = BeepThrottle(interval: 2)
        let fired = fires(&throttle, [0, 2])
        #expect(fired == [true, true])
        #expect(throttle.lastFired == at(2))
    }

    @Test func clockGoingBackwardsFiresAndRecords() {
        var throttle = BeepThrottle(interval: 2)
        let fired = fires(&throttle, [100, 50])
        #expect(fired == [true, true])
        #expect(throttle.lastFired == at(50))
        let afterReset = fires(&throttle, [51])
        #expect(afterReset == [false])
    }

    @Test func customIntervalIsHonoured() {
        var throttle = BeepThrottle(interval: 10)
        let fired = fires(&throttle, [0, 9.9, 10])
        #expect(fired == [true, false, true])
    }

    @Test func blockedCallDoesNotExtendTheWindow() {
        var throttle = BeepThrottle(interval: 2)
        let fired = fires(&throttle, [0, 1.5, 2.0])
        #expect(fired == [true, false, true])
        #expect(throttle.lastFired == at(2))
    }
}
