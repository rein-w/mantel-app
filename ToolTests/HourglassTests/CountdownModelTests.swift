import AppKit
import HourglassCore
import MantelCore
import Testing
@testable import Hourglass

@MainActor final class FakeCountdownAlerter: CountdownAlerting {
    private(set) var prepared = 0, told: [(id: UUID, title: String, message: String)] = [], cleared: [UUID] = []
    func prepare() { prepared += 1 }
    func countdownEnded(_ id: UUID, title: String, message: String) { told.append((id, title, message)) }
    func clearCountdown(_ id: UUID) { cleared.append(id) }
}

@MainActor @Suite(.timeLimit(.minutes(1)))
struct CountdownModelTests {
    private let time = FakeTime(), alerter = FakeCountdownAlerter()
    private let file = FileManager.default.temporaryDirectory.appending(path: "countdown-\(UUID().uuidString).json")
    private func make(_ time: FakeTime? = nil) -> CountdownModel {
        let model = CountdownModel(file: file, time: (time ?? self.time).source, alerter: alerter)
        model.open()
        return model
    }
    private func started(_ typed: String = "10 laundry") -> CountdownModel {
        let model = make()
        model.typed = typed
        #expect(model.startTyped())
        return model
    }

    @Test func startsFromWhatIsTyped() {
        let model = make()
        model.typed = "nonsense"
        #expect(!model.startTyped() && model.state.isIdle && model.typed == "nonsense")
        model.typed = "12 laundry"
        #expect(model.startTyped() && model.state.isRunning && model.clockText == "12:00" && model.state.name == "laundry" && model.typed == "")
        #expect(alerter.prepared == 1 && model.endDate == time.start.addingTimeInterval(720))
        model.typed = "5"
        #expect(!model.startTyped() && model.clockText == "12:00", "The one under way stays")
    }

    @Test func showsEverySecondAndEndsOnce() async {
        let model = started()
        time.advance(1)
        await eventually { model.clockText == "09:59" }
        #expect(model.clockText == "09:59")
        time.advance(599)
        await eventually { model.state.isFinished }
        #expect(alerter.told.map(\.title) == ["Laundry is done"] && alerter.told[0].message.hasPrefix("10 min, ended at "))
        #expect(model.clockText == "00:00" && model.endDate == time.start.addingTimeInterval(600))
        time.advance(500)
        await Task.yield()
        #expect(alerter.told.count == 1 && model.state.isFinished, "It stays until answered")
        model.pressMain()
        #expect(model.state.isIdle && alerter.cleared.last == alerter.told[0].id)
    }

    @Test func aPressAtTheVeryEndDoesNothing() async {
        for press in [CountdownModel.pressMain, CountdownModel.stop, CountdownModel.addMinute, CountdownModel.done, CountdownModel.again] {
            let model = started()
            time.advance(600)
            press(model)()
            press(model)()
            #expect(model.state.isFinished, "Not answered by a press meant for the time still running")
            time.advance(1)
            model.done()
            #expect(model.state.isIdle)
        }
    }

    @Test func repeatsWithoutTheAddedMinutes() async {
        let model = started()
        model.addMinute()
        #expect(model.clockText == "11:00" && model.endDate == time.start.addingTimeInterval(660))
        time.advance(660)
        await eventually { model.state.isFinished }
        time.advance(2)
        model.again()
        #expect(model.clockText == "10:00" && model.state.name == "laundry" && model.state.isRunning)
    }

    @Test func keepsTheLastThreeLengths() {
        let model = make()
        for typed in ["12", "5", "3pm", "1h tea"] { model.typed = typed; model.startTyped(); model.stop() }
        #expect(model.recent == [.seconds(3600), .seconds(300), .seconds(720)])
        #expect(make().recent == model.recent)
    }

    // MARK: Sleep

    @Test func anEndDuringSleepIsToldOnceOnWaking() async {
        let model = started()
        model.systemWillSleep()
        time.advance(600 + 1200)
        for _ in 0..<50 { await Task.yield() }
        #expect(alerter.told.isEmpty)
        model.systemDidWake(); model.systemDidWake()
        #expect(alerter.told.map(\.message) == ["10 min, ended 20 min ago"] && model.state.isFinished)
    }

    @Test func runsOnThroughSleep() async {
        let model = started()
        model.systemWillSleep()
        time.advance(300)
        model.systemDidWake()
        #expect(model.clockText == "05:00" && alerter.told.isEmpty)
        time.advance(300)
        await eventually { model.state.isFinished }
        #expect(model.state.isFinished)
    }

    @Test func aPressShowsThatTheMacIsAwake() async {
        let model = started()
        model.systemWillSleep()
        time.advance(10)
        model.pressMain(); model.pressMain()
        time.advance(590)
        await eventually { model.state.isFinished }
        #expect(model.state.isFinished)
    }

    // MARK: Closing Mantel

    @Test func goesOnAfterClosing() async {
        var old: CountdownModel? = started()
        old?.close(); old = nil
        time.advance(240)
        let model = make()
        #expect(model.clockText == "06:00" && model.state.name == "laundry" && alerter.told.isEmpty)
        time.advance(360)
        await eventually { model.state.isFinished }
        #expect(alerter.told.count == 1)
    }

    @Test func anEndWhileClosedIsToldOnceOnOpening() {
        started().close()
        time.advance(600 + 3 * 86_400)
        let model = make()
        #expect(model.state.isFinished && alerter.told.map(\.message) == ["10 min, ended 3 days ago"])
        #expect(make().state.isFinished && alerter.told.count == 1)
        time.advance(2)
        model.done()
        #expect(make().state.isIdle)
    }

    @Test func aPausedOneStaysPaused() {
        let model = started()
        time.advance(60)
        model.pressMain()
        model.close()
        time.advance(9999)
        let next = make()
        #expect(next.state.isPaused && next.clockText == "09:00" && next.endDate == nil)
        next.pressMain()
        #expect(next.state.isRunning && next.clockText == "09:00")
    }

    @Test func switchingOffForgetsItButNotTheLengths() {
        let model = started("12")
        model.forget()
        #expect(make().state.isIdle && make().recent.first == .seconds(720))
    }

    @Test func aClockSetBackNeverMakesItLonger() {
        started().close()
        let earlier = FakeTime()
        earlier.advance(-7200)
        #expect(make(earlier).clockText == "10:00")
    }

    @Test(arguments: ["", "{}", "[1]", #"{"timer":{"name":"x","length":-5,"asked":1,"endsAt":1}}"#, #"{"timer":{"name":"x","length":60,"asked":60}}"#,
                      #"{"timer":{"name":"x","length":60,"asked":60,"remaining":1e300},"recent":[-1,1e300]}"#])
    func aDamagedFileIsHarmless(text: String) throws {
        try Data(text.utf8).write(to: file)
        let model = make()
        #expect(model.state.isIdle && model.recent == CountdownModel.firstLengths && alerter.told.isEmpty)
        #expect(model.read("5") != nil)
    }

    // MARK: Words

    @Test func says() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Australia/Sydney")!
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 14, minute: 13)))
        func words(_ state: Countdown) -> CountdownWords {
            var words = CountdownWords(state, date: now)
            words.calendar = calendar; words.locale = Locale(identifier: "en_AU")
            return words
        }
        func text(_ typed: String) throws -> String {
            words(Countdown()).understood(try #require(TypedTime(typed, now: now, calendar: calendar))).replacing("\u{202F}", with: " ")
        }
        #expect(try text("12 laundry") == "12 min, ends at 2:25 pm")
        #expect(try text("3pm") == "47 min, ends at 3:00 pm")
        #expect(try text("2pm") == "23 h 47 min, ends tomorrow at 2:00 pm")
        #expect(words(Countdown()).done == "Timer is done")
        #expect(words(Countdown(name: "tea", length: .seconds(60), asked: .seconds(60), phase: .paused(remaining: .seconds(5)))).under(nil).name == "Paused, tea")
        #expect(words(Countdown()).ended(now.addingTimeInterval(-86_400)).contains("yesterday"))
    }
}

/// Both timers in one app.
@MainActor @Suite(.timeLimit(.minutes(1)))
struct BothTimersTests {
    private let time = FakeTime(), sender = FakeSender(), output = FakeSoundOutput(), workspace = NotificationCenter(), hotKeys = FakeHotKeys()
    private let app: AppModel

    init() {
        app = AppModel(folder: nil, time: time.source, soundOutput: output, makeSender: { [sender] in sender }, registrar: hotKeys,
                       awake: FakeAwakeRequester(), workspace: workspace, notifications: NotificationCenter())
    }
    private func startBoth(_ typed: String = "20 tea") { app.timer.send(.start); app.countdown.typed = typed; app.countdown.startTyped() }

    @Test func bothEndInTheSameSecondAndEachIsAnsweredAlone() async {
        startBoth()
        time.advance(1200)
        await eventually { sender.showing.count == 2 }
        #expect(Set(sender.showing.map(\.title)) == ["Session finished", "Tea is done"])
        time.advance(2)
        app.countdown.done()
        #expect(sender.showing.map(\.title) == ["Session finished"])
        #expect(app.timer.waiting != nil)
    }

    @Test func answeringTheSessionLeavesTheOther() async {
        startBoth()
        time.advance(1200)
        await eventually { sender.showing.count == 2 }
        time.advance(2)
        app.timer.pressMain()
        #expect(sender.showing.map(\.title) == ["Tea is done"] && app.countdown.state.isFinished && app.timer.isRunning)
        app.alerter.clearAll()
        #expect(sender.showing.isEmpty)
    }

    @Test func theSimpleTimerIsNotInTheStatisticsAndDoesNotTick() async {
        app.preferences.current.ticks = true
        app.countdown.typed = "1"; app.countdown.startTyped()
        for _ in 0..<50 { await Task.yield() }
        #expect(output.playing.isEmpty)
        time.advance(60)
        await eventually { app.countdown.state.isFinished }
        #expect(app.statistics.count == 0 && app.timer.state == TimerState(settings: app.timer.state.settings))
    }

    @Test func theChosenSoundIsUsed() async {
        app.preferences.current.alertSound = .glass
        app.countdown.typed = "1"; app.countdown.startTyped()
        time.advance(60)
        await eventually { !sender.showing.isEmpty }
        #expect(output.played.count == 1 && sender.showing.map(\.hasSound) == [false])
    }

    @Test func pauseOnSleepIsForThePomodoro() {
        app.preferences.current.pauseOnSleep = true
        startBoth()
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        time.advance(60)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(app.timer.state.isPaused && app.countdown.state.isRunning && app.countdown.clockText == "19:00")
    }

    @Test func theNewShortcutOpensThePageWithTheFieldReady() {
        var opened = 0
        app.openPage = { opened += 1 }
        let combo = KeyCombo(keyCode: 64, modifiers: NSEvent.ModifierFlags([.command, .option]).rawValue)
        #expect(Preferences().hotKeys.isEmpty)
        app.preferences.current.hotKeys = ["newTimer": combo]
        hotKeys.press(combo)
        #expect(opened == 1 && app.page == .timer && app.typingRequests == 1)
    }

    @Test func thePageComesBackAsItWasLeft() {
        let choices = SavedChoices(folder: nil)
        func make() -> AppModel { AppModel(folder: nil, soundOutput: output, registrar: FakeHotKeys(), workspace: workspace, notifications: NotificationCenter(), defaults: choices) }
        #expect(make().page == .pomodoro)
        make().page = .timer
        #expect(make().page == .timer)
    }

    // MARK: Widget

    @Test(arguments: [WidgetSize.small, .medium, .large]) func theWidgetGrowsInPlaceAndGoesBack(size: WidgetSize) async throws {
        let defaults = SavedChoices(folder: nil)
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        for corner in [CGPoint(x: 20, y: 20), CGPoint(x: 1200, y: 700), CGPoint(x: 20, y: 700)] {
            WidgetPositionStore(defaults: defaults).frame = CGRect(origin: corner, size: WidgetLayout(size)!.size)
            let controller = WidgetController(app: app, defaults: defaults, screens: { [screen] }, show: { _ in })
            var preferences = Preferences(); preferences.widgetSize = size
            controller.update(preferences)
            let panel = try #require(controller.panel), before = panel.frame
            app.countdown.typed = "5"; app.countdown.startTyped()
            controller.arrange()
            #expect(panel.frame == before, "Alone it takes the main place")
            app.timer.send(.start)
            controller.arrange()
            #expect(panel.frame.height == before.height + 32 && screen.contains(panel.frame))
            #expect(corner.y > 450 ? panel.frame.maxY == before.maxY : panel.frame.minY == before.minY)
            app.timer.send(.stop); app.countdown.stop()
            controller.arrange()
            #expect(panel.frame == before)
            controller.remove()
        }
    }

    /// SwiftUI ignores clicks in a window that is not ordered in, so it is shown transparent on a pretend display.
    @Test(arguments: [WidgetSize.small, .medium, .large]) func aClickOnALineWorksThatOne(size: WidgetSize) async throws {
        startBoth()
        let controller = WidgetController(app: app, screens: { [CGRect(x: -30_000, y: -30_000, width: 1440, height: 900)] }, show: { $0.alphaValue = 0; $0.orderFrontRegardless() })
        defer { controller.remove() }
        var preferences = Preferences(); preferences.widgetSize = size
        controller.update(preferences)
        let panel = try #require(controller.panel)
        func rest() async throws { for _ in 0..<3 { panel.contentView?.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(20)) } }
        func click(_ y: CGFloat) async throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                panel.sendEvent(try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: 50, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            }
            try await rest()
        }
        try await rest()
        try await click(16)
        #expect(app.countdown.state.isPaused && app.timer.isRunning)
        try await click(WidgetLayout(size)!.size.height / 2 + 32)
        #expect(app.countdown.state.isPaused && app.timer.state.isPaused)
        try await click(3)
        #expect(app.countdown.state.isRunning && app.timer.state.isPaused, "The whole line, to its edge")

        let hosting = try #require(panel.contentView?.subviews.first)
        let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 50, y: 16), modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                                                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try #require(hosting.menu(for: event))
        menu.delegate?.menuNeedsUpdate?(menu)
        #expect(menu.items.map(\.title).filter { !$0.isEmpty }.prefix(7) == ["Pause Timer", "Add 1 Minute", "Stop Timer", "Resume", "Skip", "Restart", "Stop"])
    }

    @Test func theAppTellsTheWidget() async {
        #expect(app.arrangement == .pomodoro)
        app.countdown.typed = "5"; app.countdown.startTyped()
        #expect(app.arrangement == .timer)
        app.timer.send(.start)
        #expect(app.arrangement == .both)
        time.advance(1200)
        await eventually { app.timer.waiting != nil }
        #expect(app.arrangement == .both, "The break waiting is still news")
    }

    @Test func skippingToABreakKeepsThePomodoroInItsPlace() {
        startBoth()
        app.timer.pressOther()
        #expect(app.timer.state.period == .shortBreak && app.timer.state.phase == .idle && app.arrangement == .both)
        app.timer.pressOther()
        #expect(app.arrangement == .timer, "Back at a session nobody has started")
    }

    /// The button under the pointer has become the Pomodoro's Start.
    @Test func aDoubleClickOnDoneStartsNothing() async {
        app.countdown.typed = "1"; app.countdown.startTyped()
        time.advance(60)
        await eventually { app.countdown.state.isFinished }
        time.advance(2)
        #expect(!app.countdown.answeredJustNow)
        app.countdown.pressMain()
        #expect(app.countdown.state.isIdle && app.countdown.answeredJustNow)
        time.advance(0.6)
        #expect(!app.countdown.answeredJustNow)
    }

    @Test func shrinkingAwayFromThePointerHidesTheButtons() throws {
        startBoth()
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900), defaults = SavedChoices(folder: nil)
        WidgetPositionStore(defaults: defaults).frame = CGRect(x: 1200, y: 800, width: 192, height: 72)
        let controller = WidgetController(app: app, defaults: defaults, screens: { [screen] }, show: { _ in })
        var preferences = Preferences(); preferences.widgetSize = .medium
        controller.update(preferences)
        let panel = try #require(controller.panel), pointer = NSPoint(x: panel.frame.midX, y: panel.frame.minY + 5)
        panel.pointer = { pointer }
        (panel.contentView as? WidgetBackdrop)?.onHover(true)
        #expect(controller.isHovered)
        app.countdown.stop()
        controller.arrange()
        #expect(!panel.frame.contains(pointer) && !controller.isHovered)
    }
}
