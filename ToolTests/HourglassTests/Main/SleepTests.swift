import Foundation
import HourglassCore
import Testing
@testable import Hourglass

/// What happens to counting, alerts and the history around sleep and quitting.
@MainActor @Suite(.timeLimit(.minutes(1)))
struct SleepTests {
    private let time = FakeTime()
    private let recorder = FakeRecorder()
    private let alerter = FakeAlerter()

    private func model(_ settings: TimerSettings) -> TimerModel {
        TimerModel(settings: settings, time: time.source, alerter: alerter, recorder: recorder)
    }

    private func letTasksRun() async { for _ in 0..<1000 { await Task.yield() } }

    @Test(arguments: [false, true]) func sleepingPastZeroIsNotFocusTime(pausesOnSleep: Bool) async {
        let model = model(TimerSettings(manualFinish: true))
        model.pausesOnSleep = pausesOnSleep
        model.send(.start)
        time.advance(1210)
        await eventually { model.isOvertime }
        model.systemWillSleep()
        time.advance(36_000)
        model.systemDidWake()
        #expect(model.clockText == "+00:10")
        time.advance(5)
        model.send(.finish)
        #expect(recorder.records.map(\.elapsed) == [.seconds(1215)])
    }

    @Test func reachingZeroAsleepStartsCountingUpOnWaking() async {
        let model = model(TimerSettings(manualFinish: true))
        model.send(.start)
        time.advance(600)
        model.systemWillSleep()
        time.advance(36_000)
        model.systemDidWake()
        #expect(model.isOvertime)
        #expect(model.clockText == "+00:00")
        model.send(.finish)
        #expect(recorder.records.map(\.elapsed) == [.seconds(1200)])
    }

    /// macOS wakes briefly in the background without telling apps, and they may run then.
    @Test func backgroundWakesEndNothing() async {
        let model = model(TimerSettings(autoStartSessions: true, autoStartBreaks: true))
        model.send(.start)
        time.advance(60)
        model.systemWillSleep()
        for _ in 0..<32 { time.advance(900); await letTasksRun() }
        #expect(alerter.ends.isEmpty)
        #expect(recorder.records.isEmpty)
        model.systemDidWake()
        #expect(alerter.ends.count == 1)
        #expect(recorder.records.map(\.elapsed) == [.seconds(1200)])
        #expect(model.state.period == .shortBreak && model.isRunning && model.clockText == "01:00")
    }

    /// If macOS never reports the waking, a press must still work.
    @Test func aCommandAfterSleepCountsAsWaking() async {
        let model = model(TimerSettings())
        model.send(.start)
        model.systemWillSleep()
        time.advance(100)
        #expect(model.send(.pause) == .changed)
        #expect(model.clockText == "18:20")
        model.send(.resume)
        await eventually { model.isTicking && time.sleeping == 1 }
        time.advance(1)
        await eventually { model.clockText == "18:19" }
        #expect(model.clockText == "18:19")
    }

    @Test func countsOnAfterSleepWhenNotPaused() async {
        let model = model(TimerSettings())
        model.send(.start)
        model.systemWillSleep()
        time.advance(100)
        model.systemDidWake()
        #expect(model.clockText == "18:20")
        await eventually { time.sleeping == 1 }
        time.advance(1)
        await eventually { model.clockText == "18:19" }
        #expect(model.clockText == "18:19")
    }

    @Test func fallingAsleepAtZeroStillPausesTheNextPeriod() {
        let model = model(TimerSettings(autoStartBreaks: true))
        model.pausesOnSleep = true
        model.send(.start)
        time.advance(1200)
        model.systemWillSleep()
        #expect(model.state.period == .shortBreak && !model.isRunning)
        #expect(model.clockText == "01:00")
    }

    @Test func quittingPastZeroKeepsTheSession() async {
        let model = model(TimerSettings(manualFinish: true))
        model.send(.start)
        time.advance(1230)
        await eventually { model.isOvertime }
        model.appWillQuit()
        #expect(recorder.records.map(\.elapsed) == [.seconds(1230)])
    }

    @Test func quittingPartWayKeepsNothing() {
        let model = model(TimerSettings())
        model.send(.start)
        time.advance(600)
        model.appWillQuit()
        #expect(recorder.records.isEmpty)
    }

    @Test func aSessionAfterASkippedPausedOneHasItsOwnStart() async {
        let model = model(TimerSettings(breaks: .none, autoStartSessions: true))
        model.send(.start); time.advance(10); model.send(.pause)
        time.advance(300)
        model.send(.skip)
        time.advance(120)
        model.send(.skip)
        #expect(recorder.records.map(\.startedAt) == [time.start.addingTimeInterval(310)])
    }

    @Test func turningBreaksOffMovesOnFromAWaitingBreak() async {
        let model = model(TimerSettings())
        model.send(.start)
        time.advance(1200)
        await eventually { model.state.period == .shortBreak }
        let cleared = alerter.cleared
        model.use(TimerSettings(breaks: .none))
        #expect(model.state.period == .session && model.state.sessionNumber == 2)
        #expect(model.clockText == "20:00")
        #expect(alerter.cleared == cleared + 1)
        model.startNext(after: alerter.ends[0].id)
        #expect(model.state.phase == .idle)
    }

    @Test func resettingAfterInactivityRemovesTheOldAlert() async {
        let model = model(TimerSettings())
        model.resetsAfterInactivity = true
        model.send(.start)
        time.advance(1200)
        await eventually { model.state.period == .shortBreak && time.sleeping == 1 }
        let cleared = alerter.cleared
        time.advance(1800)
        await eventually { model.state.period == .session }
        #expect(alerter.cleared == cleared + 1)
    }
}
