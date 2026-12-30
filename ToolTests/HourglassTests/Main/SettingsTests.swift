import AppKit
import Testing
@testable import Hourglass

struct NumberEntryTests {
    private func typed(_ text: String, last: Int = 20) -> NumberEntry {
        var entry = NumberEntry(last, in: 1...600)
        entry.text = text
        entry.commit()
        return entry
    }

    @Test(arguments: [("25", 25), (" 45 ", 45), ("007", 7), ("1", 1), ("600", 600), ("٢٥", 25)])
    func acceptsWholeNumbersInTheRange(text: String, number: Int) {
        #expect(typed(text).value == number)
        #expect(typed(text).text == String(number))
    }

    @Test(arguments: ["", "   ", "abc", "2x", "1.5", "-5", "0", "000", "601", String(repeating: "9", count: 400)])
    func anythingElsePutsTheLastGoodNumberBack(text: String) {
        #expect(typed(text).value == 20)
        #expect(typed(text).text == "20")
    }

    @Test func halfTypedNumbersAreNotUsed() {
        var entry = NumberEntry(20, in: 1...600)
        entry.text = "4"
        #expect(entry.value == 20)
        entry.text = "45"
        #expect(entry.value == 20)
        entry.commit()
        #expect(entry.value == 45)
    }

    @Test func escapePutsTheLastGoodNumberBack() {
        var entry = NumberEntry(20, in: 1...600)
        entry.text = "45"
        entry.cancel()
        entry.commit()
        #expect(entry.value == 20 && entry.text == "20")
    }

    @Test func stepsFromWhatIsTypedAndStopsAtTheEnds() {
        var entry = NumberEntry(20, in: 1...600)
        entry.text = "45"
        entry.step(by: 1)
        #expect(entry.value == 46 && entry.text == "46")
        entry.text = "nonsense"
        entry.step(by: -1)
        #expect(entry.value == 45)
        var last = NumberEntry(600, in: 1...600)
        #expect(!last.canStep(by: 1) && last.canStep(by: -1))
        last.step(by: 1)
        #expect(last.value == 600)
    }

    @Test func aSavedNumberOutsideTheRangeIsShownAsTheNearestAllowed() {
        #expect(NumberEntry(0, in: 1...600).value == 1)
        #expect(NumberEntry(9999, in: 1...600).text == "600")
    }
}

struct HotKeyAssignmentTests {
    private let a = KeyCombo(keyCode: 1, modifiers: 256)
    private let b = KeyCombo(keyCode: 2, modifiers: 256)

    @Test func theNewerOfTwoEqualShortcutsWins() {
        var preferences = Preferences()
        preferences.setHotKey(a, for: .toggle)
        preferences.setHotKey(b, for: .skip)
        preferences.setHotKey(a, for: .stop)
        #expect(preferences.hotKeys == ["stop": a, "skip": b])
    }

    @Test func settingTheSameShortcutAgainKeepsIt() {
        var preferences = Preferences()
        preferences.setHotKey(a, for: .toggle)
        preferences.setHotKey(a, for: .toggle)
        #expect(preferences.hotKeys == ["toggle": a])
    }

    @Test func namesTheActionThatHasAShortcut() {
        var preferences = Preferences()
        preferences.setHotKey(a, for: .toggle)
        #expect(preferences.user(of: a, besides: .skip) == .toggle)
        #expect(preferences.user(of: a, besides: .toggle) == nil)
        #expect(preferences.user(of: b, besides: .skip) == nil)
    }

    @Test func clearingRemovesOnlyThatShortcut() {
        var preferences = Preferences()
        preferences.setHotKey(a, for: .toggle)
        preferences.setHotKey(b, for: .skip)
        preferences.setHotKey(nil, for: .toggle)
        #expect(preferences.hotKeys == ["skip": b])
    }
}

@MainActor
struct RestoreDefaultsTests {
    /// Everything as the old version saved it, with no value left at its default.
    private func changed() throws -> Preferences {
        try PreferencesStore.decode(Data(contentsOf: fixture("preferences.json")))
    }

    @Test func eachPageKeepsWhatBelongsToTheOthers() throws {
        var preferences = try changed()
        preferences.restoreTimer()
        #expect(preferences.sessionMinutes == 20 && preferences.breaks == .shortAndLong && !preferences.manualFinish)
        #expect(preferences.widgetSize == .large && preferences.alertSound == .marimba && preferences.hotKeys.count == 2)
    }

    @Test func thePagesCoverEverySetting() throws {
        var preferences = try changed()
        preferences.showInMenuBar = false
        preferences.lastWidgetSize = .small
        preferences.restoreGeneral(); preferences.restoreTimer(); preferences.restoreSounds(); preferences.restoreShortcuts()
        var expected = Preferences()
        expected.showCompletedOnly = true
        #expect(preferences == expected)
    }
}

@MainActor
final class FakeAwakeRequester: AwakeRequesting {
    private(set) var held: [NSObject] = []
    private(set) var begun = 0

    func begin() -> any NSObjectProtocol {
        let request = NSObject()
        held.append(request)
        begun += 1
        return request
    }

    func end(_ request: any NSObjectProtocol) { held.removeAll { $0 === request } }
}

@MainActor
struct PowerMonitorTests {
    private let time = FakeTime()
    private let center = NotificationCenter()
    private let awake = FakeAwakeRequester()

    private func post(_ name: Notification.Name) { center.post(name: name, object: nil) }

    @Test func holdsOneRequestWhileBothAreTrue() {
        let monitor = PowerMonitor(model: TimerModel(time: time.source), notifications: center, awake: awake)
        monitor.update(isRunning: true, keepAwake: false); #expect(awake.held.isEmpty)
        monitor.update(isRunning: false, keepAwake: true); #expect(awake.held.isEmpty)
        for _ in 1...3 { monitor.update(isRunning: true, keepAwake: true) }
        #expect(awake.held.count == 1 && awake.begun == 1)
        monitor.update(isRunning: false, keepAwake: true); #expect(awake.held.isEmpty)
        monitor.update(isRunning: false, keepAwake: true); #expect(awake.held.isEmpty)
        monitor.update(isRunning: true, keepAwake: true); #expect(awake.held.count == 1)
        monitor.update(isRunning: true, keepAwake: false); #expect(awake.held.isEmpty)
    }

    @Test func pausesBeforeTheNotificationReturnsAndResumesOnWake() {
        let model = TimerModel(time: time.source)
        model.pausesOnSleep = true
        model.resumesOnWake = true
        let monitor = PowerMonitor(model: model, notifications: center, awake: awake)
        model.send(.start)
        post(NSWorkspace.willSleepNotification)
        #expect(!model.isRunning)
        time.advance(5000)
        post(NSWorkspace.didWakeNotification)
        #expect(model.isRunning)
        #expect(model.clockText == "20:00")
        withExtendedLifetime(monitor) {}
    }

    @Test func lettingGoStopsListeningAndReleasesTheRequest() {
        let model = TimerModel(time: time.source)
        model.pausesOnSleep = true
        model.send(.start)
        weak var released: PowerMonitor?
        do {
            let monitor = PowerMonitor(model: model, notifications: center, awake: awake)
            monitor.update(isRunning: true, keepAwake: true)
            released = monitor
        }
        #expect(released == nil)
        #expect(awake.held.isEmpty)
        post(NSWorkspace.willSleepNotification)
        #expect(model.isRunning)
    }
}
