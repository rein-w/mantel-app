import AppKit
import HourglassCore
import MantelCore
import SwiftUI
import Testing
@testable import Hourglass

struct WidgetPlacementTests {
    private let main = CGRect(x: 0, y: 80, width: 1440, height: 790)
    private let left = CGRect(x: -1920, y: -200, width: 1920, height: 1055)
    private let below = CGRect(x: 100, y: -1080, width: 1200, height: 1000)
    private let medium = CGSize(width: 192, height: 72)

    @Test func startsInTheBottomRightOfTheMainDisplay() {
        #expect(WidgetPlacement.frame(size: medium, saved: nil, screens: [main, left])
            == CGRect(x: 1440 - 16 - 192, y: 80 + 16, width: 192, height: 72))
    }

    @Test func keepsASavedPlaceOnAnyDisplay() {
        for origin in [CGPoint(x: 500, y: 300), CGPoint(x: -1900, y: -190), CGPoint(x: 700, y: -900)] {
            let saved = CGRect(origin: origin, size: medium)
            #expect(WidgetPlacement.frame(size: medium, saved: saved, screens: [main, left, below]) == saved)
        }
    }

    @Test func movesToTheNearestDisplayWhenItsOwnIsGone() {
        let saved = CGRect(x: -900, y: 200, width: 192, height: 72)
        #expect(WidgetPlacement.frame(size: medium, saved: saved, screens: [main]) == CGRect(x: 0, y: 200, width: 192, height: 72))
        // `below` is not the main display but is closer.
        let low = CGRect(x: 1500, y: -900, width: 192, height: 72)
        #expect(WidgetPlacement.frame(size: medium, saved: low, screens: [main, below])
            == CGRect(x: 1300 - 192, y: -900, width: 192, height: 72))
    }

    @Test func comesBackInWhenTheResolutionDrops() {
        let saved = CGRect(x: 1240, y: 790, width: 192, height: 72)
        let smaller = CGRect(x: 0, y: 0, width: 1024, height: 640)
        #expect(WidgetPlacement.frame(size: medium, saved: saved, screens: [smaller])
            == CGRect(x: 1024 - 192, y: 640 - 72, width: 192, height: 72))
    }

    @Test func aFrameAcrossTwoDisplaysGoesToTheOneShowingMost() {
        let saved = CGRect(x: -150, y: 300, width: 192, height: 72)
        #expect(WidgetPlacement.frame(size: medium, saved: saved, screens: [main, left])
            == CGRect(x: -192, y: 300, width: 192, height: 72))
    }

    @Test func changingSizeKeepsTheNearestCorner() throws {
        let large = CGSize(width: 176, height: 176)
        let small = CGSize(width: 100, height: 36)
        for screen in [main, left] {
            for isRight in [false, true] {
                for isTop in [false, true] {
                    let saved = CGRect(
                        x: isRight ? screen.maxX - 30 - 192 : screen.minX + 30,
                        y: isTop ? screen.maxY - 40 - 72 : screen.minY + 40, width: 192, height: 72
                    )
                    for size in [large, small] {
                        let new = try #require(WidgetPlacement.frame(size: size, saved: saved, screens: [main, left]))
                        #expect(new.size == size)
                        #expect(isRight ? new.maxX == saved.maxX : new.minX == saved.minX)
                        #expect(isTop ? new.maxY == saved.maxY : new.minY == saved.minY)
                    }
                }
            }
        }
    }

    @Test func growingNeverLeavesTheScreen() throws {
        let short = CGRect(x: -300, y: -100, width: 250, height: 200)
        let saved = CGRect(x: -270, y: 0, width: 192, height: 72)
        let new = try #require(WidgetPlacement.frame(size: CGSize(width: 176, height: 176), saved: saved, screens: [short]))
        #expect(short.contains(new))
    }

    @Test func noDisplayGivesNoFrame() {
        #expect(WidgetPlacement.frame(size: medium, saved: nil, screens: []) == nil)
    }
}

struct WidgetProgressTests {
    private let start = ContinuousClock.now
    private func at(_ seconds: Int) -> ContinuousClock.Instant { start.advanced(by: .seconds(seconds)) }

    @Test func followsThePeriod() {
        var state = TimerState(settings: TimerSettings(session: .seconds(400), manualFinish: true))
        #expect(WidgetProgress.fraction(of: state, at: at(50)) == 0)
        _ = state.apply(.start, at: start)
        #expect(WidgetProgress.fraction(of: state, at: start) == 0)
        #expect(WidgetProgress.fraction(of: state, at: at(100)) == 0.25)
        _ = state.apply(.pause, at: at(100))
        #expect(WidgetProgress.fraction(of: state, at: at(300)) == 0.25)
        _ = state.apply(.resume, at: at(300))
        #expect(WidgetProgress.fraction(of: state, at: at(400)) == 0.5)
        state.settle(at: at(700))
        #expect(WidgetProgress.fraction(of: state, at: at(700)) == 1)
        #expect(WidgetProgress.fraction(of: state, at: at(5000)) == 1)
    }

    @Test func aNewLengthDoesNotMoveAPeriodUnderWay() {
        var state = TimerState(settings: TimerSettings(session: .seconds(400)))
        _ = state.apply(.start, at: start)
        state.settings.session = .seconds(200)
        #expect(WidgetProgress.fraction(of: state, at: at(300)) == 0.75)
        _ = state.apply(.stop, at: at(300))
        #expect(WidgetProgress.fraction(of: state, at: at(300)) == 0)
    }
}

/// The real window. The person never sees it: it is not shown, or for clicks is shown transparent and far off screen.
@MainActor @Suite(.serialized)
final class WidgetControllerTests {
    private let app = AppModel(folder: nil)
    private let defaults = SavedChoices(folder: nil)
    private var screens = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: -1920, y: 0, width: 1920, height: 1080)]
    private var shown = 0
    private var isFarAway = false
    private var controller: WidgetController!

    init() {
        controller = makeController()
    }

    private func makeController() -> WidgetController {
        WidgetController(app: app, defaults: defaults, screens: { [unowned self] in screens }, show: { [unowned self] panel in
            shown += 1
            if isFarAway { panel.alphaValue = 0; panel.orderFrontRegardless() }
        })
    }

    private func use(_ size: WidgetSize, hover: Bool = true, allSpaces: Bool = true) {
        var preferences = Preferences()
        preferences.widgetSize = size
        preferences.widgetShowsControlsOnHover = hover
        preferences.widgetOnAllSpaces = allSpaces
        controller.update(preferences)
    }

    private func send(_ type: NSEvent.EventType, at point: NSPoint, to panel: WidgetPanel, clicks: Int = 1) throws {
        panel.sendEvent(try #require(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1
        )))
    }

    private func drag(_ panel: WidgetPanel, from point: NSPoint = NSPoint(x: 30, y: 36), by distance: CGVector) throws {
        panel.pointer = { .zero }
        try send(.leftMouseDown, at: point, to: panel)
        panel.pointer = { NSPoint(x: distance.dx, y: distance.dy) }
        try send(.leftMouseDragged, at: point, to: panel)
        try send(.leftMouseUp, at: point, to: panel)
    }

    @Test func theWindowExistsOnlyWhileOn() async {
        use(.off)
        #expect(controller.panel == nil)
        use(.medium)
        weak let panel = controller.panel
        #expect(panel != nil)
        use(.medium)
        use(.large)
        #expect(controller.panel === panel)
        #expect(shown == 1)
        use(.off)
        #expect(controller.panel == nil)
        for _ in 0..<50 where panel != nil { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(panel == nil)
    }

    @Test func theWindowStaysOutOfTheWay() throws {
        use(.small)
        let panel = try #require(controller.panel)
        #expect(!panel.canBecomeKey && !panel.canBecomeMain && !panel.hidesOnDeactivate)
        #expect(panel.styleMask == [.borderless, .nonactivatingPanel])
        #expect(panel.level == .floating && panel.isExcludedFromWindowsMenu)
        #expect(panel.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]))
        use(.small, allSpaces: false)
        #expect(!panel.collectionBehavior.contains(.canJoinAllSpaces) && panel.collectionBehavior.contains(.ignoresCycle))
    }

    @Test func aDragIsRememberedAndResetForgetsIt() throws {
        use(.medium)
        let start = try #require(controller.panel).frame
        try drag(try #require(controller.panel), by: CGVector(dx: -2000, dy: 300))
        let dropped = start.offsetBy(dx: -2000, dy: 300)
        #expect(controller.panel?.frame == dropped)

        controller = makeController()
        use(.medium)
        #expect(controller.panel?.frame == dropped)

        controller.resetPosition()
        #expect(controller.panel?.frame == start)
        #expect(defaults.string(forKey: WidgetPositionStore.key) == nil)
    }

    @Test func droppedPartlyOffScreenItComesBackIn() throws {
        use(.medium)
        try drag(try #require(controller.panel), by: CGVector(dx: 150, dy: -60))
        #expect(controller.panel?.frame == CGRect(x: 1440 - 192, y: 0, width: 192, height: 72))
    }

    @Test func returnsWhenItsDisplayReturns() async throws {
        use(.medium)
        try drag(try #require(controller.panel), by: CGVector(dx: -2000, dy: 300))
        let dropped = try #require(controller.panel).frame
        // Let the controller start listening.
        try await Task.sleep(for: .milliseconds(50))
        let all = screens
        screens = [all[0]]
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        await eventually { controller.panel?.frame.minX == 0 }
        #expect(controller.panel?.frame.minX == 0)
        screens = all
        controller.place()
        #expect(controller.panel?.frame == dropped)
    }

    @Test func changingSizeBackAndForthEndsWhereItBegan() throws {
        use(.medium)
        try drag(try #require(controller.panel), by: CGVector(dx: -600, dy: -400))
        let before = try #require(controller.panel).frame
        use(.large)
        use(.small)
        use(.medium)
        #expect(controller.panel?.frame == before)
    }

    @Test func aDamagedSavedPositionIsIgnored() {
        defaults.set("nonsense", forKey: WidgetPositionStore.key)
        use(.medium)
        #expect(controller.panel?.frame.maxX == 1424)
    }

    // MARK: Controls

    /// The hover buttons of the medium size, and a place on the time in any size.
    private let mainButton = NSPoint(x: 82, y: 19), otherButton = NSPoint(x: 110, y: 19), onTheTime = NSPoint(x: 80, y: 18)

    /// SwiftUI ignores clicks in a window that is not ordered in, so use a pretend display where nobody can see.
    private func openFarAway(_ size: WidgetSize = .medium, hover: Bool = true) throws -> WidgetPanel {
        screens = [CGRect(x: -30_000, y: -30_000, width: 1440, height: 900)]
        isFarAway = true
        use(size, hover: hover)
        return try #require(controller.panel)
    }

    private func hover(_ inside: Bool, _ panel: WidgetPanel) async throws {
        let backdrop = try #require(panel.contentView as? WidgetBackdrop)
        backdrop.onHover(inside)
        try await settleLayout(panel)
    }

    private func settleLayout(_ panel: WidgetPanel) async throws {
        for _ in 0..<3 {
            panel.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func click(_ point: NSPoint, _ panel: WidgetPanel, clicks: Int = 1) async throws {
        try send(.leftMouseDown, at: point, to: panel, clicks: clicks)
        try send(.leftMouseUp, at: point, to: panel, clicks: clicks)
        try await settleLayout(panel)
    }

    @Test func buttonsWorkOnTheFirstClick() async throws {
        let panel = try openFarAway()
        defer { use(.off) }
        #expect(panel.contentView?.subviews.first?.acceptsFirstMouse(for: nil) == true)
        try await hover(true, panel)
        try await click(mainButton, panel)
        #expect(app.timer.isRunning)
        try await click(mainButton, panel)
        #expect(app.timer.state.isPaused)
        try await click(otherButton, panel)
        #expect(app.timer.state.period == .shortBreak)
    }

    @Test(arguments: [WidgetSize.small, .medium, .large], [true, false])
    func aClickAnywhereStartsAndPauses(size: WidgetSize, hover isOn: Bool) async throws {
        let panel = try openFarAway(size, hover: isOn)
        defer { use(.off) }
        try await settleLayout(panel)
        try await click(NSPoint(x: 18, y: 18), panel)
        #expect(app.timer.isRunning)
        try await hover(true, panel)
        try await click(NSPoint(x: 18, y: 18), panel)
        #expect(app.timer.state.isPaused)
        #expect(app.timer.state.period == .session)
    }

    @Test func aDoubleClickStartsAndDoesNotPause() async throws {
        let panel = try openFarAway()
        defer { use(.off) }
        try await settleLayout(panel)
        try await click(onTheTime, panel)
        try await click(onTheTime, panel, clicks: 2)
        #expect(app.timer.isRunning)
    }

    @Test func shrinkingAwayFromThePointerHidesTheButtons() async throws {
        let panel = try openFarAway(.large)
        defer { use(.off) }
        panel.pointer = { NSPoint(x: panel.frame.minX + 5, y: panel.frame.maxY - 5) }
        let pointer = panel.pointer()
        panel.pointer = { pointer }
        try await hover(true, panel)
        use(.medium)
        try await settleLayout(panel)
        try await click(otherButton, panel)
        #expect(app.timer.state.period == .session, "Skip is not there")
    }

    @Test func theSmallSizeHasNoButtonsToHitByMistake() async throws {
        let panel = try openFarAway(.small)
        defer { use(.off) }
        try await hover(true, panel)
        for x in stride(from: 8.0, through: 92, by: 14) { try await click(NSPoint(x: x, y: 18), panel) }
        #expect(app.timer.state.period == .session && app.timer.isRunning)
    }

    @Test func buttonsStayAwayWhenTurnedOff() async throws {
        let panel = try openFarAway(hover: false)
        defer { use(.off) }
        try await hover(true, panel)
        try await click(otherButton, panel)
        #expect(app.timer.state.period == .session, "Not skipped")
    }

    @Test(arguments: [WidgetSize.small, .medium]) func draggingIsNotAClick(size: WidgetSize) async throws {
        let panel = try openFarAway(size)
        defer { use(.off) }
        try await settleLayout(panel)
        try drag(panel, from: onTheTime, by: CGVector(dx: -50, dy: 50))
        try await settleLayout(panel)
        #expect(app.timer.state.phase == .idle)
    }

    @Test func draggingFromAButtonDoesNotPressIt() async throws {
        let panel = try openFarAway()
        defer { use(.off) }
        try await hover(true, panel)
        let start = panel.frame
        try drag(panel, from: mainButton, by: CGVector(dx: -50, dy: 50))
        try await settleLayout(panel)
        #expect(panel.frame == start.offsetBy(dx: -50, dy: 50))
        #expect(!app.timer.isRunning)
        try await click(mainButton, panel)
        #expect(app.timer.isRunning)
    }

    @Test func theMenuOffersEverythingWhenHoverIsOff() async throws {
        use(.medium, hover: false)
        let panel = try #require(controller.panel)
        try await settleLayout(panel)
        let hosting = try #require(panel.contentView?.subviews.first)
        let event = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: NSPoint(x: 60, y: 36), modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        let menu = try #require(hosting.menu(for: event))
        menu.delegate?.menuNeedsUpdate?(menu)
        #expect(menu.items.map(\.title).filter { !$0.isEmpty } 
            == ["Start", "Skip", "Restart", "Stop", "Small", "Medium", "Large", "Hide Widget"])
        #expect(menu.items.filter { $0.state == .on }.map(\.title) == ["Medium"])
    }
}

/// AppKit may draw images on any thread, and a drawing block tied to the main one would crash the app.
@Suite struct WidgetMaskTests {
    @Test func theMaskCanBeDrawnOffTheMainThread() async {
        let mask = await MainActor.run { WidgetBackdrop(content: NSView(), size: CGSize(width: 40, height: 40), cornerRadius: 10).maskImage }
        let drawn = await Task.detached { mask?.cgImage(forProposedRect: nil, context: nil, hints: nil) != nil }.value
        #expect(drawn)
    }
}
