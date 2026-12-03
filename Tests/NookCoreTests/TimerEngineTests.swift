import Foundation
import Testing
@testable import NookCore

private let t0 = Date(timeIntervalSince1970: 1000)
private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

private func pomodoro(autoStart: Bool = false) -> TimerEngine {
    TimerEngine(kind: .pomodoro,
                config: PomodoroConfig(focus: 100, shortBreak: 10, longBreak: 30,
                                       longBreakEvery: 4, autoStartNext: autoStart))
}

@Suite struct TimerEngineCountdownTests {
    @Test func initialDurationFollowsKind() {
        #expect(TimerEngine(kind: .countdown, countdownLength: 90).duration == 90)
        #expect(TimerEngine(kind: .pomodoro, config: PomodoroConfig(focus: 50)).duration == 50)
        #expect(TimerEngine(kind: .stopwatch).duration == 0)
    }

    @Test func finishesExactlyOnceEvenWhenTheClockJumpsFarPastTheEnd() {
        var e = TimerEngine(kind: .countdown, countdownLength: 60)
        e.start(now: t0)
        #expect(e.tick(now: at(59)) == nil)
        #expect(e.tick(now: at(10_000)) == .finished(kind: .countdown, phase: nil, next: nil))
        #expect(!e.isRunning)
        #expect(e.remaining(at: at(20_000)) == 0)
        #expect(e.tick(now: at(10_001)) == nil)
        #expect(e.tick(now: at(99_999)) == nil)
    }

    @Test func startAfterFinishingRestartsFromFull() {
        var e = TimerEngine(kind: .countdown, countdownLength: 60)
        e.start(now: t0)
        _ = e.tick(now: at(60))
        e.start(now: at(100))
        #expect(e.remaining(at: at(110)) == 50)
    }

    @Test func startWhileRunningIsANoOp() {
        var e = TimerEngine(kind: .countdown, countdownLength: 60)
        e.start(now: t0)
        e.start(now: at(30))
        #expect(e.remaining(at: at(30)) == 30)
    }

    @Test func pausePreservesRemainingAndResumeContinues() {
        var e = TimerEngine(kind: .countdown, countdownLength: 60)
        e.start(now: t0)
        e.pause(now: at(20))
        #expect(e.remaining(at: at(500)) == 40)
        #expect(e.tick(now: at(500)) == nil)
        #expect(e.hasStarted)
        e.start(now: at(1000))
        #expect(e.remaining(at: at(1010)) == 30)
        #expect(e.tick(now: at(1039)) == nil)
        #expect(e.tick(now: at(1040)) == .finished(kind: .countdown, phase: nil, next: nil))
    }

    @Test func addExtendsARunningRun() {
        var e = TimerEngine(kind: .countdown, countdownLength: 60)
        e.start(now: t0)
        e.add(seconds: 60, now: at(50))
        #expect(e.remaining(at: at(50)) == 70)
        #expect(e.tick(now: at(61)) == nil)
    }

    @Test func addExtendsAPausedRun() {
        var e = TimerEngine(kind: .countdown, countdownLength: 60)
        e.start(now: t0)
        e.pause(now: at(30))
        e.add(seconds: 30, now: at(999))
        #expect(e.remaining(at: at(5000)) == 60)
        #expect(!e.isRunning)
    }

    @Test func removingTimeNeverEndsTheRun() {
        var e = TimerEngine(kind: .countdown, countdownLength: 60)
        e.start(now: t0)
        e.add(seconds: -600, now: at(50))
        #expect(e.remaining(at: at(50)) == 1)
        #expect(e.tick(now: at(50)) == nil)
        var paused = TimerEngine(kind: .countdown, countdownLength: 60)
        paused.start(now: t0)
        paused.pause(now: at(10))
        paused.add(seconds: -600, now: at(10))
        #expect(paused.remaining(at: at(10)) == 1)
    }

    @Test func setDurationClampsAndResetsAndIsIgnoredOutsideCountdown() {
        var e = TimerEngine(kind: .countdown, countdownLength: 60)
        e.start(now: t0)
        e.setDuration(120)
        #expect(!e.isRunning)
        #expect(e.duration == 120 && e.countdownLength == 120)
        #expect(e.remaining(at: at(50)) == 120)
        e.setDuration(0)
        #expect(e.duration == 1)

        var p = pomodoro()
        p.setDuration(5)
        #expect(p.duration == 100)
        var s = TimerEngine(kind: .stopwatch, countdownLength: 60)
        s.setDuration(5)
        #expect(s.countdownLength == 60)
    }

    @Test func progressAndRemainingClamp() {
        var e = TimerEngine(kind: .countdown, countdownLength: 100)
        #expect(e.progress(at: t0) == 0)
        e.start(now: t0)
        #expect(e.progress(at: at(25)) == 0.25)
        #expect(e.progress(at: at(500)) == 1)
        #expect(e.remaining(at: at(500)) == 0)
        #expect(e.progress(at: at(-50)) == 0)
    }
}

@Suite struct TimerEnginePomodoroTests {
    @Test func fullCycleWithLongBreakEveryFour() {
        var e = pomodoro()
        var seen: [PomodoroPhase] = [e.phase]
        var clock: TimeInterval = 0
        for _ in 0..<8 {
            e.start(now: at(clock))
            let ended = e.phase
            clock += e.duration
            let event = e.tick(now: at(clock))
            #expect(event == .finished(kind: .pomodoro, phase: ended, next: e.phase))
            #expect(!e.isRunning)
            #expect(e.duration == e.config.length(of: e.phase))
            seen.append(e.phase)
            if ended == .longBreak { #expect(e.completedFocus == 0) }
        }
        #expect(seen == [.focus, .shortBreak, .focus, .shortBreak, .focus, .shortBreak,
                         .focus, .longBreak, .focus])
        #expect(e.completedFocus == 0)
    }

    @Test func completedFocusCountsUpToTheLongBreak() {
        var e = pomodoro()
        e.start(now: t0)
        _ = e.tick(now: at(100))
        #expect(e.completedFocus == 1)
        #expect(e.phase == .shortBreak)
    }

    @Test func autoStartNextStartsTheNextPhaseAtTheTicksNow() {
        var e = pomodoro(autoStart: true)
        e.start(now: t0)
        // Late tick: 50 s past the focus end. The break counts from the tick, not the end.
        let event = e.tick(now: at(150))
        #expect(event == .finished(kind: .pomodoro, phase: .focus, next: .shortBreak))
        #expect(e.isRunning)
        #expect(e.elapsed(at: at(150)) == 0)
        #expect(e.remaining(at: at(155)) == 5)
    }

    @Test func lateTickNeverSkipsSeveralPhases() {
        var e = pomodoro(autoStart: true)
        e.start(now: t0)
        #expect(e.tick(now: at(100_000)) == .finished(kind: .pomodoro, phase: .focus, next: .shortBreak))
        #expect(e.phase == .shortBreak)
        #expect(e.tick(now: at(100_000)) == nil)
    }

    @Test func autoStartOffLeavesTheNextPhaseStopped() {
        var e = pomodoro(autoStart: false)
        e.start(now: t0)
        _ = e.tick(now: at(100))
        #expect(!e.isRunning)
        #expect(!e.hasStarted)
        #expect(e.remaining(at: at(9999)) == 10)
    }

    @Test func skipPhaseAdvancesWithoutRinging() {
        var e = pomodoro()
        e.start(now: t0)
        e.skipPhase(now: at(10))
        #expect(e.phase == .shortBreak)
        #expect(e.completedFocus == 1)
        #expect(!e.isRunning)
        #expect(e.tick(now: at(10_000)) == nil)

        var auto = pomodoro(autoStart: true)
        auto.skipPhase(now: at(5))
        #expect(auto.isRunning)
        #expect(auto.remaining(at: at(7)) == 8)
    }

    @Test func resetKeepsPhaseAndCountAndPicksUpConfig() {
        var e = pomodoro()
        e.start(now: t0)
        _ = e.tick(now: at(100))
        e.start(now: at(100))
        e.config.shortBreak = 20
        e.reset()
        #expect(e.phase == .shortBreak)
        #expect(e.completedFocus == 1)
        #expect(!e.isRunning && !e.hasStarted)
        #expect(e.duration == 20)
    }

    @Test func resetCycleReturnsToFirstFocus() {
        var e = pomodoro()
        e.start(now: t0)
        _ = e.tick(now: at(100))
        e.resetCycle()
        #expect(e.phase == .focus)
        #expect(e.completedFocus == 0)
        #expect(e.duration == 100)
        #expect(!e.hasStarted)
    }

    @Test func addWorksForPomodoro() {
        var e = pomodoro()
        e.start(now: t0)
        e.add(seconds: 60, now: at(90))
        #expect(e.tick(now: at(100)) == nil)
        #expect(e.remaining(at: at(100)) == 60)
    }
}

@Suite struct TimerEngineSelectionTests {
    @Test func selectStopsAndResets() {
        var e = pomodoro()
        e.start(now: t0)
        _ = e.tick(now: at(100))
        e.select(.countdown)
        #expect(e.kind == .countdown)
        #expect(!e.isRunning && !e.hasStarted)
        #expect(e.duration == e.countdownLength)

        e.select(.pomodoro)
        #expect(e.phase == .focus)
        #expect(e.completedFocus == 0)
        #expect(e.duration == 100)
    }

    @Test func selectingTheCurrentKindIsANoOp() {
        var e = TimerEngine(kind: .countdown, countdownLength: 60)
        e.start(now: t0)
        let before = e
        e.select(.countdown)
        #expect(e == before)
    }

    @Test func countdownLengthIsRememberedAcrossSelections() {
        var e = TimerEngine(kind: .countdown, countdownLength: 60)
        e.setDuration(45)
        e.select(.stopwatch)
        e.select(.countdown)
        #expect(e.duration == 45)
    }

    @Test func selectingStopwatchClearsLaps() {
        var e = TimerEngine(kind: .stopwatch)
        e.start(now: t0)
        e.lap(now: at(5))
        e.select(.countdown)
        e.select(.stopwatch)
        #expect(e.laps.isEmpty)
        #expect(e.elapsed(at: at(100)) == 0)
    }
}

@Suite struct TimerEngineStopwatchTests {
    @Test func countsUpAndNeverFinishes() {
        var e = TimerEngine(kind: .stopwatch)
        e.start(now: t0)
        #expect(e.elapsed(at: at(12.5)) == 12.5)
        #expect(e.remaining(at: at(12.5)) == nil)
        #expect(e.progress(at: at(12.5)) == nil)
        #expect(e.tick(now: at(1_000_000)) == nil)
        #expect(e.isRunning)
    }

    @Test func lapsRecordElapsedOnlyWhileRunning() {
        var e = TimerEngine(kind: .stopwatch)
        e.lap(now: t0)
        #expect(e.laps.isEmpty)
        e.start(now: t0)
        e.lap(now: at(3))
        e.pause(now: at(5))
        e.lap(now: at(6))
        e.start(now: at(10))
        e.lap(now: at(12))
        #expect(e.laps == [3, 7])
        e.reset()
        #expect(e.laps.isEmpty)
        #expect(e.elapsed(at: at(50)) == 0)
    }

    @Test func lapIsIgnoredOutsideStopwatch() {
        var e = TimerEngine(kind: .countdown, countdownLength: 60)
        e.start(now: t0)
        e.lap(now: at(5))
        #expect(e.laps.isEmpty)
    }
}

@Suite struct TimerEngineCodableTests {
    @Test func runningEngineRoundTripsAndKeepsElapsed() throws {
        var e = pomodoro()
        e.start(now: t0)
        e.pause(now: at(10))
        e.start(now: at(20))
        let data = try JSONEncoder().encode(e)
        let back = try JSONDecoder().decode(TimerEngine.self, from: data)
        #expect(back == e)
        #expect(back.isRunning)
        #expect(back.elapsed(at: at(50)) == 40)
        #expect(back.remaining(at: at(50)) == 60)
    }
}

@Suite struct TimerFormatTests {
    @Test func clockFormats() {
        #expect(TimerFormat.clock(7) == "0:07")
        #expect(TimerFormat.clock(245) == "4:05")
        #expect(TimerFormat.clock(1500) == "25:00")
        #expect(TimerFormat.clock(3599) == "59:59")
        #expect(TimerFormat.clock(3600) == "1:00:00")
        #expect(TimerFormat.clock(3723) == "1:02:03")
        #expect(TimerFormat.clock(36_000) == "10:00:00")
    }

    @Test func rounding() {
        #expect(TimerFormat.clock(0.2, roundingUp: true) == "0:01")
        #expect(TimerFormat.clock(0, roundingUp: true) == "0:00")
        #expect(TimerFormat.clock(59.1, roundingUp: true) == "1:00")
        #expect(TimerFormat.clock(0.9) == "0:00")
        #expect(TimerFormat.clock(59.9) == "0:59")
    }

    @Test func negativeReadsAsZero() {
        #expect(TimerFormat.clock(-5) == "0:00")
        #expect(TimerFormat.clock(-0.5, roundingUp: true) == "0:00")
    }
}
