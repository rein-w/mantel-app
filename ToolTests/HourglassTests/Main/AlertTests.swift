import HourglassCore
import Testing
@testable import Hourglass

@MainActor @Suite(.timeLimit(.minutes(1)))
struct AlertTests {
    private let time = FakeTime()
    private let alerter = FakeAlerter()
    private let model: TimerModel

    init() { model = TimerModel(time: time.source, alerter: alerter) }

    private func runOut(after seconds: Double) async {
        time.advance(seconds)
        await eventually { !model.isTicking }
    }

    @Test func alertsOnceWhenASessionRunsOut() async throws {
        model.send(.start)
        await runOut(after: 1200)
        for _ in 0..<1000 { await Task.yield() }
        let end = try #require(alerter.ends.first)
        #expect(alerter.ends.count == 1)
        #expect(end.finished == .session)
        #expect(end.next == .shortBreak)
        #expect(end.nextLength == .seconds(60))
    }

    @Test func alertsOnceAfterSleepingFarPastZero() async {
        model.send(.start)
        await runOut(after: 50_000)
        #expect(alerter.ends.count == 1)
    }

    @Test func theFourthSessionLeadsToALongBreak() async {
        for _ in 0..<6 { model.send(.skip) }
        model.send(.start)
        await runOut(after: 1200)
        #expect(alerter.ends.map(\.next) == [.longBreak])
        #expect(alerter.ends.map(\.nextLength) == [.seconds(900)])
    }

    /// The press arrives before the ticker has noticed that time is up.
    @Test func stillAlertsWhenAPressArrivesAtZero() async {
        model.send(.start)
        time.advance(1200)
        #expect(model.send(.toggle) == .periodHadEnded)
        #expect(alerter.ends.count == 1)
        for _ in 0..<1000 { await Task.yield() }
        #expect(alerter.ends.count == 1)
    }

    @Test func isSilentWhenThePersonEndsIt() {
        for command: TimerCommand in [.start, .pause, .resume, .restart, .stop, .start, .skip, .start, .skip] {
            model.send(command)
        }
        #expect(alerter.ends.isEmpty)
    }

    @Test func preparesOnlyWhenTheTimerStartsRunning() {
        #expect(alerter.prepared == 0)
        model.send(.pause); model.send(.skip)
        #expect(alerter.prepared == 0)
        model.send(.start)
        #expect(alerter.prepared == 1)
    }

    @Test(arguments: [TimerCommand.start, .skip]) func movingOnClearsTheAlert(command: TimerCommand) async {
        model.send(.start)
        await runOut(after: 1200)
        let before = alerter.cleared
        model.send(.pause)   // does nothing, so the alert stays
        #expect(alerter.cleared == before)
        model.send(command)
        #expect(alerter.cleared == before + 1)
    }

    @Test func theStartButtonStartsTheWaitingPeriod() async throws {
        model.send(.start)
        await runOut(after: 1200)
        model.startNext(after: try #require(alerter.ends.first).id)
        #expect(model.state.period == .shortBreak)
        #expect(model.isTicking)
    }

    @Test func aPeriodThatStartedItselfLeavesNothingWaiting() async throws {
        let model = TimerModel(settings: TimerSettings(autoStartBreaks: true), time: time.source, alerter: alerter)
        model.send(.start)
        time.advance(1200)
        await eventually { alerter.ends.count == 1 }
        #expect(alerter.ends[0].nextStartsByItself)
        #expect(model.isRunning)
        let state = model.state
        model.startNext(after: alerter.ends[0].id)
        #expect(model.state == state)
    }

    @Test func overtimeAlertsAtZeroAndStartsTheNextFromTheButton() async throws {
        let model = TimerModel(settings: TimerSettings(manualFinish: true), time: time.source, alerter: alerter)
        model.send(.start)
        time.advance(1212.5)
        await eventually { model.clockText == "+00:12" }
        #expect(model.clockText == "+00:12")
        #expect(alerter.ends.count == 1)
        model.startNext(after: alerter.ends[0].id)
        #expect(model.state.period == .shortBreak)
        #expect(model.isRunning)
        #expect(alerter.ends.count == 1)
    }

    /// In the widget, the panel and the shortcut.
    @Test(arguments: [true, false]) func onePressStartsWhatComesNext(manualFinish: Bool) async {
        model.use(TimerSettings(manualFinish: manualFinish))
        #expect(model.mainAction.title == "Start" && model.otherAction.title == "Skip")
        model.pressMain()
        #expect(model.mainAction.title == "Pause")
        time.advance(TimerSettings().session / .seconds(1) + 5)
        await eventually { model.waiting != nil }
        #expect(model.mainAction.title == "Start Break" && model.otherAction.title == (manualFinish ? "Finish" : "Skip"))
        // Meant as Pause or Skip, a moment too late.
        model.pressMain(); model.pressOther()
        #expect(model.waiting != nil)
        time.advance(2)
        model.pressMain()
        #expect(model.isRunning && model.state.period == .shortBreak && model.waiting == nil)
    }

    @Test func finishingNeedNotStartTheNext() async {
        model.use(TimerSettings(manualFinish: true))
        model.pressMain()
        time.advance(TimerSettings().session / .seconds(1) + 5)
        await eventually { model.waiting != nil }
        time.advance(2)
        model.pressOther()
        #expect(model.state.phase == .idle && model.state.period == .shortBreak && model.waiting == nil)
        #expect(model.mainAction.title == "Start")
    }

    @Test func whatComesNextFollowsTheSettings() async throws {
        var settings = TimerSettings(manualFinish: true)
        model.use(settings)
        model.pressMain()
        time.advance(TimerSettings().session / .seconds(1) + 5)
        await eventually { model.waiting != nil }
        let id = try #require(model.waiting).id
        settings.shortBreak = .seconds(300)
        model.use(settings)
        #expect(model.waiting?.nextLength == .seconds(300))
        settings.breaks = .none
        model.use(settings)
        #expect(model.mainAction.title == "Start Session" && model.waiting?.id == id)
    }

    @Test func anOldStartButtonDoesNothing() async throws {
        model.send(.start)
        await runOut(after: 1200)
        let old = try #require(alerter.ends.first).id
        model.send(.skip)
        model.startNext(after: old)
        #expect(model.state.phase == .idle)
        #expect(model.state.period == .session)

        model.send(.start); model.send(.pause)
        model.startNext(after: old)
        #expect(!model.isTicking)
    }
}
