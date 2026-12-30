import Foundation
import HourglassCore
import Testing
@testable import Hourglass

@MainActor @Suite(.timeLimit(.minutes(1)))
struct RecordTests {
    private let time = FakeTime()
    private let recorder = FakeRecorder()

    private func model(_ settings: TimerSettings = TimerSettings()) -> TimerModel {
        TimerModel(settings: settings, time: time.source, recorder: recorder)
    }

    @Test func keepsACompletedPeriodWithoutItsPause() async throws {
        let model = model()
        model.send(.start)
        time.advance(100); model.send(.pause)
        time.advance(500); model.send(.resume)
        time.advance(1100)
        await eventually { !model.isTicking }
        let record = try #require(recorder.records.first)
        #expect(recorder.records.count == 1)
        #expect(record == ActivityRecord(
            period: .session, plannedLength: .seconds(1200), elapsed: .seconds(1200),
            startedAt: time.start, endedAt: time.start.addingTimeInterval(1700), wasSkipped: false))
    }

    @Test func aPeriodThatEndedDuringSleepEndsAtZeroNotAtWaking() async throws {
        let model = model()
        model.send(.start)
        time.advance(9000)
        await eventually { !model.isTicking }
        #expect(recorder.records.first?.endedAt == time.start.addingTimeInterval(1200))
    }

    @Test(arguments: [(59.0, 0), (60.0, 1)]) func keepsSkipsOfAMinuteOrMore(seconds: Double, count: Int) {
        let model = model()
        model.send(.start)
        time.advance(seconds)
        model.send(.skip)
        #expect(recorder.records.count == count)
        #expect(recorder.records.allSatisfy { $0.wasSkipped && $0.elapsed == .seconds(seconds) })
    }

    @Test func keepsNothingWhenStoppedOrRestarted() {
        let model = model()
        model.send(.start); time.advance(600); model.send(.restart)
        time.advance(600); model.send(.stop)
        #expect(recorder.records.isEmpty)
    }

    @Test func restartingBeginsANewStartTime() async {
        let model = model()
        model.send(.start); time.advance(100); model.send(.pause); model.send(.restart)
        time.advance(1200)
        await eventually { !model.isTicking }
        #expect(recorder.records.first?.startedAt == time.start.addingTimeInterval(100))
    }

    @Test(arguments: [TimerCommand.finish, .stop, .skip, .restart])
    func overtimeCountsHoweverItIsLeft(command: TimerCommand) async {
        let model = model(TimerSettings(manualFinish: true))
        model.send(.start)
        time.advance(1230)
        await eventually { model.isOvertime }
        #expect(recorder.records.isEmpty)
        model.send(command)
        #expect(recorder.records.map(\.elapsed) == [.seconds(1230)])
        #expect(recorder.records.map(\.wasSkipped) == [false])
    }
}

@MainActor @Suite(.timeLimit(.minutes(1)))
struct SleepAndInactivityTests {
    private let time = FakeTime()

    @Test func pausesOnSleepAndResumesOnWakeOnlyWhenAsked() {
        let model = TimerModel(time: time.source)
        model.send(.start)
        model.systemWillSleep(); #expect(model.isRunning)
        model.pausesOnSleep = true
        model.systemWillSleep(); #expect(!model.isRunning)
        model.systemDidWake(); #expect(!model.isRunning)
        model.resumesOnWake = true
        model.send(.resume)
        model.systemWillSleep(); model.systemDidWake(); #expect(model.isRunning)
    }

    @Test func wakingLeavesAPauseByThePersonAlone() {
        let model = TimerModel(time: time.source)
        model.pausesOnSleep = true; model.resumesOnWake = true
        model.send(.start); model.send(.pause)
        model.systemWillSleep(); model.systemDidWake()
        #expect(!model.isRunning)
    }

    @Test func resetsTheCycleAfterThirtyIdleMinutes() async {
        let model = TimerModel(time: time.source)
        model.resetsAfterInactivity = true
        model.send(.skip)
        await eventually { time.sleeping == 1 }
        time.advance(1799)
        for _ in 0..<1000 { await Task.yield() }
        #expect(model.state.period == .shortBreak)
        time.advance(1)
        await eventually { model.state.period == .session }
        #expect(model.state.sessionNumber == 1)
        #expect(model.clockText == "20:00")
    }

    @Test func doesNotResetWhilePaused() async {
        let model = TimerModel(time: time.source)
        model.resetsAfterInactivity = true
        model.send(.skip); model.send(.start); model.send(.pause)
        time.advance(9000)
        for _ in 0..<1000 { await Task.yield() }
        #expect(model.state.period == .shortBreak)
    }
}

@MainActor @Suite struct PreferencesTests {
    @Test func oneBadValueDoesNotLoseTheRest() {
        let json = #"{"sessionMinutes": 45, "breaks": "sometimes", "alertVolume": "loud", "autoStartBreaks": true, "old": 1}"#
        var expected = Preferences()
        expected.sessionMinutes = 45
        expected.autoStartBreaks = true
        #expect(PreferencesStore.decode(.init(json.utf8)) == expected)
        #expect(PreferencesStore.decode(.init("not json".utf8)) == Preferences())
    }

    @Test func outOfRangeLengthsAreLimited() {
        var preferences = Preferences()
        preferences.sessionMinutes = 0
        preferences.longBreakMinutes = 1_000_000
        preferences.sessionsPerCycle = 0
        #expect(preferences.timerSettings.session == .seconds(60))
        #expect(preferences.timerSettings.longBreak == .seconds(36_000))
        #expect(preferences.timerSettings.sessionsPerCycle == 2)
    }

    @Test func survivesARestart() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = PreferencesStore(file: file)
        store.current.sessionMinutes = 33
        store.current.hotKeys["skip"] = KeyCombo(keyCode: 1, modifiers: 2)
        #expect(PreferencesStore(file: file).current == store.current)
    }

    @Test func oneBadShortcutDoesNotLoseTheOthers() {
        let json = #"{"hotKeys": {"skip": {"keyCode": 1, "modifiers": 2}, "stop": {"keyCode": "x"}}, "sessionMinutes": 30}"#
        let decoded = PreferencesStore.decode(.init(json.utf8))
        #expect(decoded.hotKeys == ["skip": KeyCombo(keyCode: 1, modifiers: 2)])
        #expect(decoded.sessionMinutes == 30)
    }

    @Test func aDamagedFileIsPutAsideBeforeBeingReplaced() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "hourglass-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "preferences.json"), damaged = Data(#"{"sessionMinutes": 45,, }"#.utf8)
        try damaged.write(to: file)
        PreferencesStore(file: file).current.ticks = true
        #expect(try Data(contentsOf: folder.appending(path: "preferences.damaged.json")) == damaged)
        #expect(PreferencesStore(file: file).current.ticks)
    }

    @Test func saysWhenAChangeCannotBeSaved() {
        let store = PreferencesStore(file: URL(filePath: "/dev/null/preferences.json"))
        store.current.ticks = true
        #expect(store.saveFailed)
    }
}
