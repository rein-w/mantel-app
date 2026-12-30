import AppKit
import SwiftUI
import Testing
@testable import FamilyKit

@Suite(.serialized) struct WindowTests {
    private func defaults() -> UserDefaults { let d = UserDefaults(suiteName: "family-test-\(UUID().uuidString)")!; return d }
    private func pages() -> [SettingsPage] {
        func form(_ rows: Int) -> some View { Form { ForEach(0..<rows, id: \.self) { Toggle("Row \($0)", isOn: .constant(true)) } } }
        return [SettingsPage("General", symbol: "gearshape") { form(3) }, SettingsPage("Shortcuts", symbol: "keyboard") { form(8) },
                SettingsPage("Long", symbol: "list.bullet") { form(60) }]
    }

    @Test func everyPageIsOneWidth() throws {
        _ = NSApplication.shared
        let window = SettingsWindow(pages: pages(), defaults: defaults())
        var heights: [CGFloat] = []
        for page in ["General", "Shortcuts", "Long"] {
            window.show(page)
            RunLoop.main.run(until: .now + 0.4)
            let size = try #require(window.window?.contentLayoutRect.size)
            #expect(size.width == Measure.settingsWidth)
            #expect(size.height <= Measure.settingsMaxHeight + 1)
            #expect(window.window?.title == page)
            heights.append(size.height)
        }
        #expect(heights[0] < heights[1] && heights[1] < heights[2])
        window.close()
    }

    @Test func opensOnTheLastTabAndIgnoresOnesThatAreGone() {
        _ = NSApplication.shared
        let store = defaults()
        let window = SettingsWindow(pages: pages(), defaults: store)
        window.show("Shortcuts"); window.close(); window.show()
        #expect(window.window?.title == "Shortcuts")
        window.close()
        store.set("Gone", forKey: SettingsWindow.tabKey)
        window.show()
        #expect(window.window?.title == "General")
        window.close()
    }

    @Test func opensWhereItWasLeft() throws {
        _ = NSApplication.shared
        let store = defaults(), window = SettingsWindow(pages: pages(), defaults: store)
        window.show()
        let area = try #require(NSScreen.main?.visibleFrame), place = CGPoint(x: area.minX + 80, y: area.maxY - 60)
        window.window?.setFrameTopLeftPoint(place)
        window.close(); window.show("Shortcuts")
        let frame = try #require(window.window?.frame)
        #expect(frame.minX == place.x && frame.maxY == place.y)
        window.close()
        store.set(NSStringFromPoint(CGPoint(x: 90000, y: 90000)), forKey: SettingsWindow.placeKey)
        window.show()
        let back = try #require(window.window?.frame)
        #expect(NSScreen.screens.contains { $0.frame.intersects(back) }, "a display that is gone")
        window.close()
    }

    @Test func welcomeFitsItsLongestStepAndKeepsItsSize() throws {
        _ = NSApplication.shared
        let long = String(repeating: "A longer explanation that needs several lines. ", count: 6)
        let welcome = WelcomeWindow(name: "Test", steps: [WelcomeStep(title: "Short", text: "Hello"), WelcomeStep(title: "Long", text: long, note: long)]) {}
        welcome.show(); RunLoop.main.run(until: .now + 0.3)
        let first = try #require(welcome.window?.contentLayoutRect.height)
        welcome.next(); RunLoop.main.run(until: .now + 0.3)
        #expect(first > 400 && welcome.window?.contentLayoutRect.height == first)
        welcome.close()
        let short = WelcomeWindow(name: "Test", steps: steps()) {}
        short.show(); RunLoop.main.run(until: .now + 0.3)
        #expect(short.window?.contentLayoutRect.height == 340)
        short.close()
    }

    @Test func escapeClosesWelcomeAndKeepsThePlace() throws {
        _ = NSApplication.shared
        var finished = 0
        let welcome = WelcomeWindow(name: "Test", steps: steps()) { finished += 1 }
        welcome.show(); welcome.main()
        let window = try #require(welcome.window)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            window.sendEvent(try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                           context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)))
        }
        #expect(!welcome.isVisible && welcome.step == 1 && finished == 0)
    }

    @Test func saysWhatIsLeftAfterNotNow() {
        _ = NSApplication.shared
        var granted = false
        var all = steps { granted }
        all[1].later = "Allow it later."
        let welcome = WelcomeWindow(name: "Test", steps: all) {}
        welcome.show(); welcome.main()
        #expect(welcome.progress.unfinished == nil)
        welcome.next()
        #expect(welcome.step == 2 && welcome.progress.unfinished?.later == "Allow it later.")
        granted = true; welcome.checkDone()
        #expect(welcome.progress.unfinished == nil && welcome.step == 2)
        welcome.close()
    }

    @Test func closingLetsGo() {
        _ = NSApplication.shared
        let window = SettingsWindow(pages: pages(), defaults: defaults())
        var ended = 0
        window.onEnd = { ended += 1 }
        window.show(); window.close()
        #expect(window.window == nil && ended >= 1 && !window.isVisible)
    }

    @Test func reportsOnlyChanges() {
        var granted = false, seen: [Bool] = []
        let watch = PermissionWatch(isGranted: { granted }) { seen.append($0) }
        for value in [false, false, true, true, false] { granted = value; watch.check() }
        #expect(seen == [true, false])
    }

    private func steps(allowed: @escaping () -> Bool = { false }) -> [WelcomeStep] {
        [WelcomeStep(title: "Welcome", text: "Hello", main: "Continue"),
         WelcomeStep(picture: "nothing", title: "Allow", text: "Please", main: "Open System Settings", action: {}, isDone: allowed, skip: "Not Now"),
         WelcomeStep(title: "Ready", text: "Go", main: "Done")]
    }

    @Test func movesOnWhenAllowed() {
        var granted = false, finished = 0
        let welcome = WelcomeWindow(name: "Test", steps: steps { granted }) { finished += 1 }
        welcome.show()
        welcome.main(); #expect(welcome.step == 1)
        welcome.checkDone(); #expect(welcome.step == 1)
        granted = true
        welcome.checkDone(); welcome.checkDone()
        #expect(welcome.step == 2 && finished == 0)
        welcome.back(); #expect(welcome.step == 1)
        welcome.checkDone(); #expect(welcome.step == 1, "going back must not bounce forward")
        welcome.close(); welcome.show(); #expect(welcome.step == 1)
        welcome.close()
    }

    @Test func doubleClickMovesOneStep() {
        let welcome = WelcomeWindow(name: "Test", steps: steps()) {}
        welcome.show()
        welcome.pressed(at: 10); welcome.pressed(at: 10.1)
        #expect(welcome.step == 1)
        welcome.close()
    }

    @Test func missingPictureUsesAppIcon() {
        _ = NSApplication.shared
        #expect(WelcomeStep.image("nothing") === NSApp.applicationIconImage || WelcomeStep.image("nothing").size == NSApp.applicationIconImage.size)
    }

    @Test(arguments: [false, true]) func welcomePictures(dark: Bool) throws {
        let welcome = WelcomeWindow(name: "Test", steps: steps()) {}
        welcome.show(); welcome.main()
        let window = try #require(welcome.window)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.2)
        #expect(window.contentLayoutRect.width == Measure.sheetWidth, "\(window.frame)")
        try savePicture(of: window, as: "welcome\(dark ? "-dark" : "")")
        welcome.close()
    }

    @Test func pillIsReusedAndHides() async throws {
        _ = NSApplication.shared
        let pill = Pill(success: .milliseconds(150), failure: .milliseconds(400))
        for n in 1...20 { pill.show("Message \(n)", .success) }
        #expect(pill.text == "Message 20" && pill.windowCount == 1)
        #expect(!pill.panel.canBecomeKey && pill.panel.ignoresMouseEvents)
        try await Task.sleep(for: .milliseconds(100)); pill.show("Again", .success)
        try await Task.sleep(for: .milliseconds(100)); #expect(pill.text == "Again", "a repeat starts the time again")
        try await Task.sleep(for: .milliseconds(150)); #expect(pill.text == nil)
        pill.show("No", .failure)
        try await Task.sleep(for: .milliseconds(200)); #expect(pill.text == "No")
        pill.hide(); #expect(pill.text == nil)
    }

    @Test func pillStaysOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800), size = CGSize(width: 200, height: 36)
        for area in [CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 990, y: 790, width: 10, height: 10), screen] {
            #expect(screen.contains(CGRect(origin: Pill.origin(for: size, near: area, in: screen), size: size)))
        }
        #expect(Pill.origin(for: size, near: nil, in: screen) == CGPoint(x: 400, y: 24))
    }
}
