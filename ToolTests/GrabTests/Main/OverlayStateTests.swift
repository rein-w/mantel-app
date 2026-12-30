import AppKit
import Testing
@testable import Grab

@MainActor @Suite struct OverlayStateTests {
    let size = CGSize(width: 1000, height: 800)
    private func run(_ steps: (SelectionSession) -> Void) async -> Selection? {
        let s = SelectionSession()
        return await withCheckedContinuation { c in s.begin { c.resume(returning: $0) }; steps(s) }
    }
    @Test func dragGivesSelection() async {
        #expect(await run { s in
            s.press(at: CGPoint(x: 300, y: 200), display: 7, size: size); s.drag(to: CGPoint(x: 100, y: 150)); s.release()
        } == Selection(displayID: 7, rect: CGRect(x: 100, y: 150, width: 200, height: 50)))
    }
    @Test func dragStaysOnItsDisplay() async {
        #expect(await run { s in
            s.press(at: CGPoint(x: 900, y: 700), display: 7, size: size); s.drag(to: CGPoint(x: 1500, y: 1200)); s.release()
        } == Selection(displayID: 7, rect: CGRect(x: 900, y: 700, width: 100, height: 100)))
    }
    @Test func tinyDragCancels() async {
        #expect(await run { s in s.press(at: .zero, display: 7, size: size); s.drag(to: CGPoint(x: 3, y: 90)); s.release() } == nil)
    }
    @Test func clickCancels() async {
        #expect(await run { s in s.press(at: CGPoint(x: 5, y: 5), display: 7, size: size); s.release() } == nil)
    }
    @Test func cancelsWhenDisplaysChange() async {
        #expect(await run { s in
            s.press(at: .zero, display: 7, size: size); s.drag(to: CGPoint(x: 90, y: 90))
            NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil); s.release()
        } == nil)
    }
    @Test func cancelsOnSleep() async {
        #expect(await run { s in
            s.press(at: .zero, display: 7, size: size); s.drag(to: CGPoint(x: 90, y: 90))
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil); s.release()
        } == nil)
    }
    @Test func answersOnlyOnce() {
        let s = SelectionSession(); var answers = 0
        s.begin { _ in answers += 1 }; s.cancel(); s.cancel(); s.release(); #expect(answers == 1)
    }
}
