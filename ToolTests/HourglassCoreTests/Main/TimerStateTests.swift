import Testing
@testable import HourglassCore

private let t0 = ContinuousClock.now
private func at(_ seconds: Double) -> ContinuousClock.Instant { t0.advanced(by: .seconds(seconds)) }

enum Start: CaseIterable { case idle, running, paused }
enum Expected { case idleFull, runningFull, runningHeld, pausedHeld, nextIdle, same }

/// A session, five seconds in unless idle. Commands are then given at t+10; a running timer has 19:50 left.
private func make(_ start: Start) -> TimerState {
    var state = TimerState()
    if start != .idle { _ = state.apply(.start, at: at(0)) }
    if start == .paused { _ = state.apply(.pause, at: at(5)) }
    return state
}

@Suite struct CommandTable {
    static let table: [(TimerCommand, Start, Expected)] = [
        (.start, .idle, .runningFull), (.start, .running, .same), (.start, .paused, .runningHeld),
        (.toggle, .idle, .runningFull), (.toggle, .running, .pausedHeld), (.toggle, .paused, .runningHeld),
        (.pause, .idle, .same), (.pause, .running, .pausedHeld), (.pause, .paused, .same),
        (.resume, .idle, .same), (.resume, .running, .same), (.resume, .paused, .runningHeld),
        (.stop, .idle, .same), (.stop, .running, .idleFull), (.stop, .paused, .idleFull),
        (.restart, .idle, .same), (.restart, .running, .runningFull), (.restart, .paused, .runningFull),
        (.finish, .idle, .same), (.finish, .running, .same), (.finish, .paused, .same),
        (.resetCounter, .idle, .same), (.resetCounter, .running, .same), (.resetCounter, .paused, .same),
        (.skip, .idle, .nextIdle), (.skip, .running, .nextIdle), (.skip, .paused, .nextIdle),
    ]

    @Test func coversEveryCell() {
        #expect(Self.table.count == TimerCommand.allCases.count * Start.allCases.count)
    }

    @Test(arguments: table) func cell(command: TimerCommand, start: Start, expected: Expected) {
        let before = make(start)
        var state = before
        let outcome = state.apply(command, at: at(10))
        let full = Duration.seconds(1200)
        let held = start == .paused ? Duration.seconds(1195) : .seconds(1190)

        #expect(outcome == (expected == .same ? .nothingToDo : .changed))
        switch expected {
        case .same: #expect(state == before)
        case .idleFull: #expect(state.phase == .idle); #expect(state.period == .session)
        case .runningFull: #expect(state.phase == .running(endsAt: at(10).advanced(by: full)))
        case .runningHeld: #expect(state.phase == .running(endsAt: at(10).advanced(by: held)))
        case .pausedHeld: #expect(state.phase == .paused(remaining: held))
        case .nextIdle: #expect(state.phase == .idle); #expect(state.period == .shortBreak)
        }
    }
}

@Suite struct Cycle {
    private let expected: [Period] = [
        .shortBreak, .session, .shortBreak, .session, .shortBreak, .session, .longBreak, .session,
    ]

    @Test func skippingWalksTheCycleAndStartsAgain() {
        var state = TimerState()
        var seen: [Period] = []
        for _ in 0..<16 { _ = state.apply(.skip, at: at(0)); seen.append(state.period) }
        #expect(seen == expected + expected)
        #expect(state.sessionNumber == 1)
    }

    @Test func finishingWalksTheSameCycle() {
        var state = TimerState()
        var now = 0.0
        for period in expected {
            _ = state.apply(.start, at: at(now))
            now += Double(state.settings.length(of: state.period).components.seconds)
            let ended = state.settle(at: at(now))
            #expect(ended)
            #expect(state.period == period)
            #expect(state.phase == .idle)
        }
    }

    @Test func stoppingABreakStaysOnThatBreak() {
        var state = TimerState()
        for _ in 0..<7 { _ = state.apply(.skip, at: at(0)) }
        _ = state.apply(.start, at: at(0))
        _ = state.apply(.stop, at: at(3))
        #expect(state.period == .longBreak)
        #expect(state.remaining(at: at(3)) == .seconds(900))
    }
}

@Suite struct Time {
    @Test func countsDown() {
        let state = make(.running)
        #expect(state.remaining(at: at(5)).clockText == "19:55")
        #expect(state.remaining(at: at(5000)) == .zero)
    }

    @Test func aLongPauseKeepsTheHeldTime() {
        var state = make(.paused)
        #expect(state.remaining(at: at(90_000)) == .seconds(1195))
        _ = state.apply(.resume, at: at(90_000))
        #expect(state.remaining(at: at(90_005)) == .seconds(1190))
    }

    @Test func doesNotEndEarly() {
        var state = make(.running)
        let early = state.settle(at: at(1199.99))
        #expect(!early)
        let onTime = state.settle(at: at(1200))
        #expect(onTime)
        let again = state.settle(at: at(1200))
        #expect(!again)
    }

    @Test func sleepingFarPastZeroEndsOnePeriod() {
        var state = make(.running)
        let ended = state.settle(at: at(50_000))
        #expect(ended)
        #expect(state.period == .shortBreak)
        #expect(state.phase == .idle)
    }

    @Test(arguments: TimerCommand.allCases) func aPressAfterZeroIsNotPassedOn(command: TimerCommand) {
        var state = make(.running)
        let outcome = state.apply(command, at: at(1200))
        #expect(outcome == .periodHadEnded)
        #expect(state.period == .shortBreak)
        #expect(state.phase == .idle)
    }

    @Test(arguments: [(1200.0, "20:00"), (1199.2, "20:00"), (59, "00:59"), (0.1, "00:01"), (0, "00:00"), (6000, "100:00")])
    func clockText(seconds: Double, text: String) {
        #expect(Duration.seconds(seconds).clockText == text)
    }
}

@Test func breaksAreNamedSeparately() {
    #expect(Period.allCases.map(\.title) == ["Session", "Short Break", "Long Break"])
}

@Test func rapidMixedCommandsStayValid() {
    var state = TimerState()
    var random = SystemRandomNumberGenerator()
    var now = 0.0
    for _ in 0..<20_000 {
        now += Double.random(in: 0...400, using: &random)
        _ = state.apply(TimerCommand.allCases.randomElement(using: &random)!, at: at(now))
        #expect((0...4).contains(state.sessionNumber))
        let left = state.remaining(at: at(now))
        #expect(left >= .zero && left <= state.settings.length(of: state.period))
        #expect(state.period != .longBreak || [0, 4].contains(state.sessionNumber))
    }
}
