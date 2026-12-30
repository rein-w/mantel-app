import AppKit
import HourglassCore
import Testing
@testable import Hourglass

/// Whether the parts are really connected to each other.
@MainActor @Suite(.timeLimit(.minutes(1)))
struct AppModelTests {
    private let time = FakeTime()
    private let output = FakeSoundOutput()
    private let sender = FakeSender()
    private let hotKeys = FakeHotKeys()
    private let awake = FakeAwakeRequester()
    private let workspace = NotificationCenter()
    private let notifications = NotificationCenter()
    private let app: AppModel

    init() {
        app = AppModel(
            folder: nil, time: time.source, soundOutput: output, makeSender: { [sender] in sender },
            registrar: hotKeys, awake: awake, workspace: workspace, notifications: notifications
        )
    }

    @Test func aFinishedSessionIsShownAndRecordedAndItsButtonStartsTheBreak() async throws {
        app.timer.send(.start)
        time.advance(1200)
        await eventually { !sender.showing.isEmpty }
        let message = try #require(sender.showing.first)
        #expect(app.statistics.count == 1)
        sender.onStart(message.id)
        #expect(app.timer.state.period == .shortBreak && app.timer.isRunning)
        #expect(sender.showing.isEmpty)
    }

    @Test func tickingAndKeepingAwakeFollowEveryChange() async {
        app.preferences.current.ticks = true
        app.preferences.current.keepAwake = true
        for _ in 1...3 {
            app.timer.send(.start)
            await eventually { output.playing.count == 1 && awake.held.count == 1 }
            #expect(output.playing.count == 1 && awake.held.count == 1)
            app.timer.send(.pause)
            await eventually { output.playing.isEmpty && awake.held.isEmpty }
            #expect(output.playing.isEmpty && awake.held.isEmpty)
        }
    }

    @Test func aForgottenTimerLetsTheMacSleep() async {
        app.preferences.current.keepAwake = true
        app.preferences.current.manualFinish = true
        app.timer.send(.start)
        await eventually { awake.held.count == 1 }
        time.advance(1200)
        await eventually { app.timer.isOvertime && awake.held.isEmpty }
        #expect(app.timer.isOvertime)
        #expect(awake.held.isEmpty)
    }

    @Test func sleepOptionsReachTheTimer() {
        app.preferences.current.pauseOnSleep = true
        app.timer.send(.start)
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        #expect(app.timer.state.isPaused)
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        #expect(app.timer.state.isPaused)
        app.preferences.current.resumeOnWake = true
        app.timer.send(.resume)
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(app.timer.isRunning)
    }

    @Test func theInactivityOptionReachesTheTimer() async {
        app.preferences.current.resetAfterInactivity = true
        app.timer.send(.skip)
        await eventually { time.sleeping == 1 }
        time.advance(1800)
        await eventually { app.timer.state.period == .session }
        #expect(app.timer.state.period == .session)
    }

    @Test func lengthsAndShortcutsReachTheirParts() {
        let combo = KeyCombo(keyCode: 64, modifiers: NSEvent.ModifierFlags([.command, .option]).rawValue)
        app.preferences.current.sessionMinutes = 45
        app.preferences.current.hotKeys = ["toggle": combo]
        #expect(app.timer.clockText == "45:00")
        hotKeys.press(combo)
        #expect(app.timer.isRunning)
    }

    @Test func theWidgetComesBackInItsOwnSize() {
        app.preferences.current.widgetSize = .large
        app.toggleWidget(); #expect(app.preferences.current.widgetSize == .off)
        app.toggleWidget(); #expect(app.preferences.current.widgetSize == .large)
    }

    @Test func quittingPastZeroIsRecorded() async {
        app.preferences.current.manualFinish = true
        app.timer.send(.start)
        time.advance(1230)
        await eventually { app.timer.isOvertime }
        notifications.post(name: NSApplication.willTerminateNotification, object: nil)
        #expect(app.statistics.count == 1)
    }

    @Test func nothingKeepsTheAppModelAlive() {
        weak var released: AppModel?
        do {
            let model = AppModel(folder: nil, soundOutput: output, makeSender: { nil }, registrar: FakeHotKeys(), awake: awake, workspace: workspace)
            model.timer.send(.start)
            released = model
        }
        #expect(released == nil)
    }
}
