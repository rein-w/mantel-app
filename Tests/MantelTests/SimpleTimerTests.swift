import AppKit
import Carbon.HIToolbox
import FamilyKit
import HourglassCore
import MantelCore
import SwiftUI
import Testing
@testable import Hourglass
@testable import Mantel

extension RealTools {
/// The simple timer as the person meets it: the real page with real key presses, its row, and the menu bar.
@Suite(.serialized) struct SimpleTimerTests {
    private let base = FileManager.default.temporaryDirectory.appending(path: "mantel-timer-\(UUID().uuidString)")
    private let registrar = CountingRegistrar()

    init() {
        _ = NSApplication.shared
        ShortcutHub.shared = ShortcutHub(registrar: registrar)
    }

    private func makeTool(openPanel: @escaping () -> Void = {}) async throws -> (HourglassTool, AppModel) {
        let tool = HourglassTool(host: ToolHost(folder: base, isPretend: true, openPanel: openPanel))
        try await tool.start()
        return (tool, try #require(tool.app))
    }
    private func begin(_ app: AppModel, _ typed: String) { app.countdown.typed = typed; #expect(app.countdown.startTyped()) }
    /// A page for pictures and sizes, as the panel shows it.
    private func page(_ tool: HourglassTool) -> some View { tool.controls.padding(Space.l).frame(width: Measure.popoverWidth).familyTint().environment(\.controlActiveState, .key).environment(\.appearsActive, true) }

    private final class KeyWindow: NSWindow { override var canBecomeKey: Bool { true }; override var isKeyWindow: Bool { true } }
    /// The page in a window nobody sees.
    private func open(_ tool: HourglassTool) async throws -> KeyWindow {
        let window = KeyWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: 320, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: page(tool))
        window.alphaValue = 0
        window.orderFrontRegardless()
        try await rest(window)
        return window
    }
    private func rest(_ window: NSWindow) async throws {
        for _ in 0..<8 { window.contentView?.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(25)) }
    }
    private func press(_ key: Int, _ text: String, _ window: NSWindow) async throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                      context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(key)))
            // As NSApplication does it: buttons that answer to a key come before the field.
            if type == .keyDown, window.performKeyEquivalent(with: event) { continue }
            window.sendEvent(event)
        }
        try await rest(window)
    }

    @Test func typingAndReturnStartOneTimer() async throws {
        let (tool, app) = try await makeTool()
        app.page = .timer
        let window = try await open(tool)
        let editor = try #require(window.firstResponder as? NSTextView, "The field is ready without a click")
        editor.insertText("12 laundry", replacementRange: editor.selectedRange())
        try await rest(window)
        #expect(app.countdown.typed == "12 laundry")
        try await press(kVK_Return, "\r", window)
        #expect(app.countdown.state.isRunning && app.countdown.state.name == "laundry" && app.timer.state.phase == .idle)
        // The same key now works the button in the same place, once for each press.
        try await press(kVK_Return, "\r", window)
        #expect(app.countdown.state.isPaused)
        window.close()
        await tool.stop()
    }

    @Test func returnDoesNothingWithoutATime() async throws {
        let (tool, app) = try await makeTool()
        app.page = .timer
        let window = try await open(tool)
        for typed in ["", "laundry"] {
            app.countdown.typed = typed
            try await rest(window)
            try await press(kVK_Return, "\r", window)
            #expect(app.countdown.state.isIdle && app.timer.state.phase == .idle && app.countdown.typed == typed)
        }
        window.close()
        await tool.stop()
    }

    @Test func thePageKeepsItsHeight() async throws {
        let (tool, app) = try await makeTool()
        app.page = .pomodoro
        let height = draw(page(tool), "timer-pomodoro").height
        app.page = .timer
        #expect(draw(page(tool), "timer-ready").height == height)
        app.countdown.typed = "12 laundry"
        #expect(draw(page(tool), "timer-typing").height == height)
        app.countdown.typed = "laundry"
        #expect(draw(page(tool), "timer-unreadable").height == height)
        begin(app, "1h 30m the whole family's washing and then the towels too")
        #expect(draw(page(tool), "timer-long").height == height)
        app.countdown.stop()
        begin(app, "12 laundry")
        app.timer.send(.start)
        #expect(draw(page(tool), "timer-both").height == height)
        app.page = .pomodoro
        #expect(draw(page(tool), "timer-both-pomodoro").height == height)
        app.page = .timer
        app.countdown.pressMain()
        #expect(draw(page(tool), "timer-paused").height == height)
        app.countdown.stop()
        begin(app, "1s laundry")
        await eventually { app.countdown.state.isFinished }
        #expect(draw(page(tool), "timer-done").height == height)
        await tool.stop()
    }

    @Test func itsRowAndTheMenuBar() async throws {
        let (tool, app) = try await makeTool()
        #expect(tool.status == "20:00 session" && tool.menuBarText == nil)
        begin(app, "12 laundry")
        #expect(tool.status == "12:00 left, laundry" && tool.extra?.title == "Pause" && tool.menuBarText == "12:00")
        app.timer.send(.start)
        #expect(tool.status == "20:00 and 12:00 laundry" && tool.menuBarText == "12:00", "The one that ends first")
        tool.extra?.action()
        #expect(app.timer.state.isPaused && app.countdown.state.isRunning, "The button works the Pomodoro")
        #expect(tool.status == "20:00 and 12:00 laundry" && tool.menuBarText == "12:00")
        app.timer.pressMain()
        app.countdown.pressMain()
        #expect(tool.menuBarText?.contains(":") == true && tool.menuBarText?.hasSuffix("paused") == false && tool.menuBarText != "12:00")
        app.timer.send(.stop)
        #expect(tool.status == "Paused, 12:00 left, laundry" && tool.menuBarText == "12:00 paused" && tool.extra?.title == "Resume")
        app.countdown.pressMain()
        app.timer.send(.start); app.timer.send(.skip)
        #expect(tool.status == "Break ready, 12:00 laundry" && tool.extra?.title == "Start")
        app.timer.send(.skip)
        app.countdown.stop()
        begin(app, "1s laundry")
        app.timer.send(.start)
        #expect(!tool.statusIsGood)
        await eventually { app.countdown.state.isFinished }
        #expect(tool.status == "Laundry is done" && tool.statusIsGood && tool.extra?.title == "Done")
        try await Task.sleep(for: .seconds(1.1))
        tool.extra?.action()
        #expect(app.countdown.state.isIdle && !tool.statusIsGood && tool.extra?.title == "Pause")
        tool.extra?.action()
        #expect(app.timer.isRunning, "The second click of a double-click on Done")
        try await Task.sleep(for: .seconds(0.6))
        tool.extra?.action()
        #expect(app.timer.state.isPaused)
        await tool.stop()
    }

    @Test func goesOnAfterMantelClosesButNotAfterSwitchingOff() async throws {
        let (tool, app) = try await makeTool()
        begin(app, "12 laundry")
        await tool.stop()
        try await tool.start()
        #expect(tool.app?.countdown.state.isRunning == true && tool.app?.countdown.state.name == "laundry")
        tool.turnedOff()
        await tool.stop()
        try await tool.start()
        #expect(tool.app?.countdown.state.isIdle == true)
        await tool.stop()
    }

    @Test func theShortcutOpensThePanelAtTheField() async throws {
        var opened = 0
        let (tool, app) = try await makeTool { opened += 1 }
        app.perform(.newTimer)
        #expect(opened == 1 && app.page == .timer)
        await tool.stop()
    }

    /// In a real popover, opened the way Mantel opens its panel.
    @Test func theFieldIsReadyInThePanel() async throws {
        let (tool, app) = try await makeTool()
        let desk = Desk()
        desk.makeHourglass = { tool }
        await desk.turnOn(.hourglass)
        let anchor = NSWindow(contentRect: CGRect(x: 300, y: 500, width: 40, height: 20), styleMask: [.borderless], backing: .buffered, defer: false)
        anchor.isReleasedWhenClosed = false; anchor.alphaValue = 0; anchor.ignoresMouseEvents = true
        anchor.orderFrontRegardless()
        for start in [HourglassHalf.pomodoro, .timer] {
            app.page = start
            let popover = NSPopover()
            popover.animates = false
            let host = NSHostingController(rootView: PanelView(model: desk.panel))
            host.sizingOptions = .preferredContentSize
            popover.contentViewController = host
            desk.panel.press(.hourglass)
            popover.show(relativeTo: anchor.contentView!.bounds, of: anchor.contentView!, preferredEdge: .minY)
            let window = try #require(host.view.window)
            window.alphaValue = 0
            try await rest(window)
            #expect((window.firstResponder is NSTextView) == (start == .timer))
            window.makeFirstResponder(nil)
            // The shortcut, while the panel is open.
            app.perform(.newTimer)
            try await rest(window)
            #expect(window.firstResponder is NSTextView)
            popover.close()
            desk.panel.reset()
        }
        anchor.close()
        await tool.stop()
    }

    @Test func drawsTheWidgetWithBoth() async throws {
        func model(_ typed: String, _ ago: Double, _ then: (CountdownModel) -> Void = { _ in }) -> CountdownModel {
            // Started a while ago, so that its ring has moved.
            final class Clock: @unchecked Sendable { nonisolated(unsafe) var back = 0.0 }
            let clock = Clock()
            clock.back = ago
            let model = CountdownModel(file: nil, time: TimeSource(now: { ContinuousClock.now.advanced(by: .seconds(-clock.back)) }, sleep: { _ in try await Task.sleep(for: .seconds(600)) },
                                                                 date: { Date(timeIntervalSinceNow: -clock.back) }))
            model.typed = typed
            #expect(model.startTyped())
            clock.back = 0
            model.addMinute()
            then(model)
            return model
        }
        let session = TimerModel(settings: TimerSettings(session: .seconds(1500)))
        session.send(.start)
        let states: [(String, CountdownModel, WidgetArrangement, Bool)] = [
            ("both", model("20 laundry", 500), .both, false), ("hover", model("20 laundry", 500), .both, true),
            ("paused", model("20 laundry", 500) { $0.pressMain() }, .both, false), ("done", model("5 laundry", 900), .both, false),
            ("long", model("2h the whole family's washing", 60), .both, false),
            ("alone", model("20 laundry", 500), .timer, false), ("alone-hover", model("20 laundry", 500), .timer, true), ("alone-paused", model("20", 500) { $0.pressMain() }, .timer, false),
            ("alone-done", model("5 laundry", 900), .timer, false), ("alone-done-hover", model("5 laundry", 900), .timer, true), ("alone-long", model("2h the whole family's washing", 60), .timer, false),
        ]
        for layout in WidgetLayout.allCases {
            for (part, some) in [("both", states.filter { $0.2 == .both }), ("alone", states.filter { $0.2 == .timer })] {
                draw(HStack(spacing: 16) {
                    ForEach(some, id: \.0) { _, model, arrangement, isHovered in
                        let display = WidgetDisplay()
                        let _ = (display.layout = layout, display.isHovered = isHovered, display.arrangement = arrangement)
                        let size = layout.size(arrangement)
                        WidgetView(timer: session, countdown: model, display: display) { _ in }.frame(width: size.width, height: size.height)
                    }
                }.padding(16), "simple-widget-\(layout.title.lowercased())-\(part)")
            }
        }
        #expect(states[3].1.state.isFinished)
    }

    /// Mantel's own panel, with the real row.
    @Test func drawsTheRow() async throws {
        let (tool, app) = try await makeTool()
        begin(app, "12 laundry")
        app.timer.send(.start)
        let desk = Desk()
        desk.makeHourglass = { tool }
        await desk.turnOn(.hourglass, .lantern)
        draw(PanelView(model: desk.panel), "simple-row-both")
        app.countdown.stop()
        begin(app, "1s laundry")
        await eventually { app.countdown.state.isFinished }
        draw(PanelView(model: desk.panel), "simple-row-done")
        #expect(tool.statusIsGood)
        await tool.stop()
    }
}
}
