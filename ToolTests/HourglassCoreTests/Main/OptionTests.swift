import Testing
import HourglassCore

private let t0 = ContinuousClock.now
private func at(_ seconds: Double) -> ContinuousClock.Instant { t0.advanced(by: .seconds(seconds)) }

@Suite struct AutoStart {
    @Test func startsOnlyTheChosenKind() {
        var state = TimerState(settings: TimerSettings(autoStartBreaks: true))
        _ = state.apply(.start, at: at(0))
        state.settle(at: at(1200))
        #expect(state.period == .shortBreak)
        #expect(state.phase == .running(endsAt: at(1260)))
        state.settle(at: at(1260))
        #expect(state.period == .session)
        #expect(state.phase == .idle)
    }

    @Test func afterALongSleepTheNextPeriodStartsNow() {
        var state = TimerState(settings: TimerSettings(autoStartSessions: true, autoStartBreaks: true))
        _ = state.apply(.start, at: at(0))
        state.settle(at: at(9000))
        #expect(state.period == .shortBreak)
        #expect(state.phase == .running(endsAt: at(9060)))
    }

    @Test func skippingStartsTheNextOnlyIfSomethingWasUnderWay() {
        let settings = TimerSettings(autoStartSessions: true, autoStartBreaks: true)
        var idle = TimerState(settings: settings)
        _ = idle.apply(.skip, at: at(0))
        #expect(idle.phase == .idle)
        var running = TimerState(settings: settings)
        _ = running.apply(.start, at: at(0))
        _ = running.apply(.skip, at: at(5))
        #expect(running.phase == .running(endsAt: at(65)))
    }
}

@Suite struct ManualFinish {
    private func overtime() -> TimerState {
        var state = TimerState(settings: TimerSettings(manualFinish: true))
        _ = state.apply(.start, at: at(0))
        state.settle(at: at(1300))
        return state
    }

    @Test func countsUpPastZero() {
        let state = overtime()
        #expect(state.period == .session)
        #expect(state.phase == .overtime(since: at(1200)))
        #expect(state.overtime(at: at(1300)) == .seconds(100))
        #expect(state.elapsed(at: at(1300)) == .seconds(1300))
    }

    @Test(arguments: [TimerCommand.finish, .start, .toggle, .skip]) func movesOn(command: TimerCommand) {
        var state = overtime()
        let outcome = state.apply(command, at: at(1300))
        #expect(outcome == .changed)
        #expect(state.period == .shortBreak)
        #expect(state.phase == .idle)
    }

    @Test(arguments: [TimerCommand.pause, .resume]) func cannotBePaused(command: TimerCommand) {
        var state = overtime()
        let outcome = state.apply(command, at: at(1300))
        #expect(outcome == .nothingToDo)
        #expect(state == overtime())
    }

    @Test func stopAndRestartKeepThePeriod() {
        var stopped = overtime()
        _ = stopped.apply(.stop, at: at(1300))
        #expect(stopped.phase == .idle)
        #expect(stopped.period == .session)
        var restarted = overtime()
        _ = restarted.apply(.restart, at: at(1300))
        #expect(restarted.phase == .running(endsAt: at(2500)))
    }
}

@Suite struct Breaks {
    private func skipped(_ mode: BreakMode, times: Int) -> [Period] {
        var state = TimerState(settings: TimerSettings(breaks: mode))
        return (0..<times).map { _ in _ = state.apply(.skip, at: at(0)); return state.period }
    }

    @Test func shortBreaksOnly() {
        #expect(skipped(.shortOnly, times: 10) == Array([[Period.shortBreak, .session]].cycled(5)))
    }

    @Test func noBreaks() {
        var state = TimerState(settings: TimerSettings(breaks: .none))
        var numbers: [Int] = []
        for _ in 0..<5 { _ = state.apply(.skip, at: at(0)); numbers.append(state.sessionNumber); #expect(state.period == .session) }
        #expect(numbers == [2, 3, 4, 1, 2])
    }
}

private extension Array {
    func cycled<T>(_ times: Int) -> [T] where Element == [T] { (0..<times).flatMap { _ in flatMap { $0 } } }
}

@Suite struct Counter {
    @Test func resettingDuringASessionStartsTheCycleAgain() {
        var state = TimerState()
        for _ in 0..<4 { _ = state.apply(.skip, at: at(0)) }
        #expect(state.sessionNumber == 3)
        _ = state.apply(.start, at: at(0))
        _ = state.apply(.resetCounter, at: at(5))
        #expect(state.sessionNumber == 1)
        #expect(state.phase == .running(endsAt: at(1200)))
    }

    @Test func resettingDuringABreakMakesTheNextSessionTheFirst() {
        var state = TimerState()
        for _ in 0..<3 { _ = state.apply(.skip, at: at(0)) }
        _ = state.apply(.resetCounter, at: at(0))
        _ = state.apply(.skip, at: at(0))
        #expect(state.period == .session)
        #expect(state.sessionNumber == 1)
    }

    @Test func inactivityResetLeavesARunningPeriodAlone() {
        var state = TimerState()
        _ = state.apply(.skip, at: at(0))
        _ = state.apply(.start, at: at(0))
        let running = state
        state.resetWhenInactive()
        #expect(state == running)
        _ = state.apply(.stop, at: at(1))
        state.resetWhenInactive()
        #expect(state.period == .session)
        #expect(state.sessionNumber == 1)
    }
}

@Test func changingLengthsLeavesThePeriodUnderWayAlone() {
    var state = TimerState()
    _ = state.apply(.start, at: at(0))
    state.settings.session = .seconds(600)
    #expect(state.remaining(at: at(100)) == .seconds(1100))
    #expect(state.elapsed(at: at(100)) == .seconds(100))
    _ = state.apply(.stop, at: at(100))
    #expect(state.remaining(at: at(100)) == .seconds(600))
}

@Test func anAlertForAPeriodThatStartedItselfHasNoButton() {
    let end = PeriodEnd(finished: .session, next: .shortBreak, nextLength: .seconds(60), nextStartsByItself: true)
    #expect(end.startTitle == nil)
    #expect(end.message == "Your 1-minute break has started.")
}

@Suite struct ChangedOptionTests {
    private let now = ContinuousClock.now

    @Test func aLongBreakAlwaysEndsTheCycle() {
        var state = TimerState()
        for _ in 0..<7 { _ = state.apply(.skip, at: now) }
        let period = state.period
        #expect(period == .longBreak)
        state.settings.sessionsPerCycle = 6
        _ = state.apply(.skip, at: now)
        let number = state.sessionNumber
        #expect(number == 1)
    }

    @Test func aWaitingLongBreakBecomesShortWhenLongOnesAreOff() {
        var state = TimerState()
        for _ in 0..<7 { _ = state.apply(.skip, at: now) }
        state.settings.breaks = .shortOnly
        let period = state.period
        #expect(period == .shortBreak)
    }

    @Test func aBreakUnderWayIsLeftAlone() {
        var state = TimerState()
        _ = state.apply(.skip, at: now)
        _ = state.apply(.start, at: now)
        state.settings.breaks = .none
        let period = state.period
        #expect(period == .shortBreak)
    }
}
