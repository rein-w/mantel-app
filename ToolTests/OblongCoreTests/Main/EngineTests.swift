import CoreGraphics
import Testing
@testable import OblongCore

@MainActor
private final class FakeWindow: ManagedWindow {
    let id: UInt32 = 1
    var frame: CGRect?
    var isResizable = true, isSheet = false, isSystemDialog = false, isFullScreen = false
    var minimumWidth: CGFloat = 0, minimumHeight: CGFloat = 0
    var raised = false

    init(_ frame: CGRect = CGRect(x: 100, y: 100, width: 400, height: 300)) { self.frame = frame }

    func setFrame(_ new: CGRect) {
        frame = CGRect(origin: new.origin, size: isResizable ? new.size : frame!.size)
        frame!.size.width = max(minimumWidth, frame!.width)
        frame!.size.height = max(minimumHeight, frame!.height)
    }
    func setSize(_ size: CGSize) { frame!.size = size }
    func raise() { raised = true }
}

@MainActor
private final class FakeSystem: WindowSystem {
    var displays: [Display]
    var window: FakeWindow?
    var cursor: CGPoint?
    init(_ displays: [Display], _ window: FakeWindow?) { self.displays = displays; self.window = window }
    func focusedWindow() -> ManagedWindow? { window }
    func moveCursor(to point: CGPoint) { cursor = point }
    func openWindows() -> Set<UInt32> { [1] }
}

@MainActor
struct EngineTests {
    private let a = Display(frame: CGRect(x: 0, y: 0, width: 1200, height: 800), usable: CGRect(x: 0, y: 0, width: 1200, height: 780))
    private let b = Display(frame: CGRect(x: 1200, y: 0, width: 2400, height: 800), usable: CGRect(x: 1200, y: 0, width: 2400, height: 800))
    private let window = FakeWindow()

    private func engine(_ displays: [Display], mode: RepeatMode = .adjacentDisplay) -> (Engine, FakeSystem) {
        let system = FakeSystem(displays, window)
        return (Engine(system: system, planner: Planner(repeatMode: mode)), system)
    }

    @Test func repeatedLeftCrossesToTheOtherDisplayAndRestoreComesBack() {
        let original = window.frame, (engine, system) = engine([a, b])
        engine.movesCursorAcrossDisplays = true
        engine.perform(.leftHalf)
        #expect(system.cursor == nil && !window.raised)
        engine.perform(.leftHalf)
        #expect(window.frame == CGRect(x: 2400, y: 0, width: 1200, height: 800))
        #expect(system.cursor == CGPoint(x: 3000, y: 400) && window.raised)
        engine.perform(.restore)
        #expect(window.frame == original)
    }

    @Test func smallDriftKeepsTheSequenceAndTheRestoreFrame() {
        let original = window.frame, (engine, _) = engine([a])
        engine.perform(.firstThird)
        window.frame!.origin.x += 2
        engine.perform(.firstThird)
        #expect(window.frame?.minX == 400)
        engine.perform(.restore)
        #expect(window.frame == original)
    }

    @Test func movingByHandStartsAgainAndChangesWhatIsRestored() {
        let (engine, _) = engine([a])
        engine.perform(.firstThird)
        let byHand = CGRect(x: 50, y: 60, width: 400, height: 300)
        window.frame = byHand
        engine.perform(.firstThird)
        #expect(window.frame?.minX == 0)
        engine.perform(.restore)
        #expect(window.frame == byHand)
    }

    @Test func restoringFromAnUnpluggedDisplayStaysVisible() {
        window.frame = CGRect(x: 2000, y: 100, width: 400, height: 300)
        let (engine, system) = engine([a, b])
        engine.perform(.leftHalf)
        system.displays = [a]
        engine.perform(.restore)
        #expect(window.frame == CGRect(x: 800, y: 100, width: 400, height: 300))
    }

    @Test func cyclingThroughDisplaysKeepsTheRestoreFrame() {
        let original = window.frame, (engine, _) = engine([a, b], mode: .cycleDisplays)
        engine.perform(.firstThird)
        engine.perform(.firstThird)
        #expect(window.frame == CGRect(x: 1200, y: 0, width: 800, height: 800))
        engine.perform(.restore)
        #expect(window.frame == original)
    }

    @Test func wideWindowIsPulledBackOnScreen() {
        window.minimumWidth = 1000
        let (engine, _) = engine([a])
        engine.perform(.rightHalf)
        #expect(window.frame == CGRect(x: 200, y: 20, width: 1000, height: 780))
    }

    @Test func tallWindowKeepsItsTitleBarOnScreen() {
        window.minimumHeight = 1000
        let (engine, _) = engine([a])
        engine.perform(.leftHalf)
        #expect(window.frame?.minY == 20)
    }

    @Test func fixedSizeWindowIsCentredInItsRegionButCanStillMove() {
        window.isResizable = false
        let (engine, _) = engine([a])
        engine.perform(.leftHalf)
        #expect(window.frame == CGRect(x: 100, y: 260, width: 400, height: 300))
        engine.perform(.moveRight)
        #expect(window.frame?.origin == CGPoint(x: 800, y: 260))
    }

    @Test func windowsThatCannotBePlacedAreRejected() {
        let (engine, system) = engine([a])
        #expect(engine.perform(.nextDisplay) == .rejected)
        #expect(engine.perform(.restore) == .moved)  // The rejected press still noted where the window was.
        window.isFullScreen = true
        #expect(engine.perform(.leftHalf) == .rejected)
        window.isFullScreen = false
        window.isSheet = true
        #expect(engine.perform(.leftHalf) == .rejected)
        system.window = nil
        #expect(engine.perform(.leftHalf) == .rejected)
    }

    @Test func refusalsAreExplained() {
        let (engine, system) = engine([a])
        #expect(engine.blocker() == nil)
        #expect(engine.refusal(of: .nextDisplay) == .oneDisplay && engine.refusal(of: .leftHalf) == .other)
        window.isFullScreen = true
        #expect(engine.refusal(of: .leftHalf) == .fullScreen && engine.blocker() == .fullScreen)
        window.isSheet = true
        #expect(engine.refusal(of: .leftHalf) == .dialog)
        window.frame = nil
        #expect(engine.refusal(of: .leftHalf) == .other)
        system.window = nil
        #expect(engine.refusal(of: .nextDisplay) == .noWindow)
    }

    @Test(arguments: [true, false])
    func draggingAPlacedWindowAwayGivesItsSizeBack(restoringSize: Bool) {
        let original = window.frame!, (engine, _) = engine([a])
        engine.perform(.leftHalf)
        let placed = window.frame!
        window.frame!.origin.x += 80
        engine.dragBegan(window, from: placed, restoringSize: restoringSize)
        #expect(window.frame?.size == (restoringSize ? original.size : placed.size))
        engine.perform(.maximize, on: (window, a))
        engine.perform(.restore)
        #expect(window.frame == original)
    }

    @Test func droppingAFreeWindowRestoresToWhereTheDragBegan() {
        let original = window.frame!, (engine, _) = engine([a, b])
        window.frame!.origin.x += 300
        engine.dragBegan(window, from: original, restoringSize: true)
        engine.perform(.firstThird, on: (window, b))
        #expect(window.frame == CGRect(x: 1200, y: 0, width: 800, height: 800))
        engine.perform(.restore)
        #expect(window.frame == original)
    }
}
