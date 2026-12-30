import HourglassCore
import Testing
@testable import Hourglass

@MainActor @Suite(.timeLimit(.minutes(1)))
struct TimerModelTests {
    private let time = FakeTime()
    private func model() -> TimerModel { TimerModel(time: time.source) }

    @Test func showsEachSecond() async {
        let model = model()
        model.send(.start)
        for expected in ["19:59", "19:58", "19:57"] {
            time.advance(1)
            await eventually { model.clockText == expected }
            #expect(model.clockText == expected)
        }
    }

    @Test func endsByItselfAndThenRests() async {
        let model = model()
        model.send(.start)
        time.advance(5000)
        await eventually { !model.isTicking }
        #expect(model.state.period == .shortBreak)
        #expect(model.clockText == "01:00")
        #expect(!model.isTicking)
    }

    @Test func nothingIsScheduledUnlessRunning() {
        let model = model()
        #expect(!model.isTicking)
        model.send(.start); #expect(model.isTicking)
        model.send(.pause); #expect(!model.isTicking)
        model.send(.resume); #expect(model.isTicking)
        model.send(.stop); #expect(!model.isTicking)
        model.send(.start); model.send(.skip); #expect(!model.isTicking)
    }

    @Test func aStoppedTimerDoesNotDisturbTheNextOne() async {
        let model = model()
        model.send(.start)
        model.send(.stop)
        model.send(.start)
        for _ in 0..<1000 { await Task.yield() }
        #expect(model.isTicking)
        time.advance(2)
        await eventually { model.clockText == "19:58" }
        #expect(model.clockText == "19:58")
    }

    @Test func pausingCancelsTheWakeUpAndResumingMakesOnlyOne() async {
        let model = model()
        func settled(_ count: Int) async {
            await eventually { time.sleeping == count }
            for _ in 0..<1000 { await Task.yield() }
        }
        model.send(.start)
        await settled(1); #expect(time.sleeping == 1)
        model.send(.pause)
        await settled(0); #expect(time.sleeping == 0)
        model.send(.resume)
        await settled(1); #expect(time.sleeping == 1)
        model.send(.restart)
        await settled(1); #expect(time.sleeping == 1)
        model.send(.stop)
        await settled(0); #expect(time.sleeping == 0)
    }

    @Test func reportsCommandsThatDidNothing() {
        #expect(model().send(.pause) == .nothingToDo)
    }

}
