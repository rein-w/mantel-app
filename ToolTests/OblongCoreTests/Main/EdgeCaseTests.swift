import CoreGraphics
import Testing
@testable import OblongCore

/// Defects found by the stress tests.
@MainActor
struct EdgeCaseTests {
    private let laptop = Display(frame: CGRect(x: 0, y: 0, width: 1512, height: 982), usable: CGRect(x: 0, y: 0, width: 1512, height: 944))
    private let right = Display(frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080), usable: CGRect(x: 1512, y: 0, width: 1920, height: 1055))

    private func make(_ frame: CGRect, _ displays: [Display], mode: RepeatMode = .adjacentDisplay, gap: CGFloat = 0) -> (Engine, StressWindow, StressSystem) {
        let window = StressWindow(1, frame), system = StressSystem(displays, window)
        return (Engine(system: system, planner: Planner(repeatMode: mode, gap: gap)), window, system)
    }
    private func finite(_ r: CGRect) -> Bool { [r.origin.x, r.origin.y, r.size.width, r.size.height].allSatisfy(\.isFinite) && r.size.width > 0 && r.size.height > 0 }

    @Test(arguments: [(CGFloat(1400), CGFloat(60)), (2000, 0), (2000, 10)])
    func wideTodoSidebarNeverSendsWindowsNowhere(width: CGFloat, gap: CGFloat) {
        var beside = laptop
        beside.usable = TodoLayout.usable(laptop.usable, sidebarWidth: width)
        let (engine, window, _) = make(CGRect(x: 100, y: 100, width: 600, height: 400), [beside], gap: gap)
        window.minimum = CGSize(width: 300, height: 200)
        engine.perform(.leftHalf)
        #expect(window.asked.allSatisfy(finite), "\(window.asked) ended \(window.actual)")
    }

    @Test func narrowSidebarWithWideGapsHasAWidth() {
        #expect(finite(TodoLayout.sidebar(in: laptop.usable, width: 100, gap: 100)), "\(TodoLayout.sidebar(in: laptop.usable, width: 100, gap: 100))")
    }

    @Test func clearingAWindowKeepsAWidth() {
        let usable = TodoLayout.usable(laptop.usable, sidebarWidth: 1400)
        let cleared = TodoLayout.cleared(CGRect(x: 100, y: 100, width: 600, height: 400), from: usable, gap: 100)
        #expect(cleared.map(finite) ?? true, "\(String(describing: cleared))")
    }

    @Test func restoreWhenOnlyASliverIsLeftOnTheRemainingDisplay() {
        let (engine, window, system) = make(CGRect(x: 1500, y: 100, width: 800, height: 600), [laptop, right])
        engine.perform(.leftHalf)
        system.displays = [laptop]
        engine.perform(.restore)
        #expect(window.actual.maxX <= 1512, "\(window.actual)")
    }

    @Test func restoreKeepsTitleBarWhenTheDisplayAboveIsGone() {
        let above = Display(frame: CGRect(x: 0, y: 982, width: 1512, height: 982), usable: CGRect(x: 0, y: 982, width: 1512, height: 950))
        let (engine, window, system) = make(CGRect(x: 100, y: -500, width: 800, height: 600), [laptop, above])
        engine.perform(.leftHalf)
        system.displays = [laptop]
        engine.perform(.restore)
        #expect(window.actual.minY >= 38, "\(window.actual)")
    }

    @Test func fixedSizeWindowAlreadyAsWideAsItsPlaceIsStillPlaced() {
        let (engine, window, _) = make(CGRect(x: 500, y: 100, width: 756, height: 300), [laptop])
        window.isResizable = false
        engine.perform(.leftHalf)
        #expect(window.actual.minX == 0, "\(window.actual)")
    }

    @Test(arguments: [Action.moveLeft, .center, .nextDisplay])
    func systemDialogsMove(action: Action) {
        let start = CGRect(x: 500, y: 100, width: 400, height: 300)
        let (engine, window, _) = make(start, [laptop, right])
        window.isSystemDialog = true
        let outcome = engine.perform(action)
        #expect(window.actual != start, "\(outcome) \(window.actual)")
    }

    @Test func largerStaysOnTheDisplayWithGaps() {
        let (engine, window, _) = make(CGRect(x: 10, y: 48, width: 1480, height: 500), [laptop], gap: 10)
        engine.perform(.larger)
        #expect(window.actual.maxX <= 1512, "\(window.actual)")
    }

    @Test func windowThatFitsTheDisplayIsNotPushedOffByTheGap() {
        let (engine, window, _) = make(CGRect(x: 0, y: 100, width: 1500, height: 500), [laptop], gap: 50)
        window.minimum = CGSize(width: 1500, height: 100)
        engine.perform(.leftHalf)
        #expect(window.actual.maxX <= 1512, "\(window.actual)")
    }

    @Test func pressingTheDropActionMidDragDoesNotChangeTheDrop() {
        let (engine, window, _) = make(CGRect(x: 300, y: 200, width: 800, height: 500), [laptop], mode: .cycleSizes)
        window.actual.origin.x += 50
        engine.dragBegan(window, from: CGRect(x: 300, y: 200, width: 800, height: 500), restoringSize: true)
        engine.perform(.leftHalf)
        let preview = engine.preview(.leftHalf, window: window.actual, on: laptop)!
        engine.perform(.leftHalf, on: (window, laptop))
        #expect(window.actual == preview.flipped(primaryHeight: 982), "\(window.actual)")
    }

    @Test func memoryStaysBounded() {
        let system = StressSystem([laptop]), engine = Engine(system: system, planner: Planner(repeatMode: .adjacentDisplay))
        for id in 1...20000 as ClosedRange<UInt32> {
            system.window = StressWindow(id, CGRect(x: 100, y: 100, width: 500, height: 400))
            engine.perform(.leftHalf)
        }
        engine.perform(.restore)
        #expect(system.window?.actual.width == 500)
        let sizes = Mirror(reflecting: engine).children.compactMap { child in ["lastPlacements", "restoreFrames"].contains(child.label) ? Mirror(reflecting: child.value).children.count : nil }
        #expect(sizes.allSatisfy { $0 <= 500 }, "\(sizes)")
    }
}
