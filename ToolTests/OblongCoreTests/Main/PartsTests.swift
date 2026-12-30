import CoreGraphics
import Foundation
import Testing
@testable import OblongCore

struct SnapZoneTests {
    private let landscape = Display(frame: CGRect(x: 0, y: 0, width: 1500, height: 1000), usable: CGRect(x: 0, y: 0, width: 1500, height: 970))
    private let portrait = Display(frame: CGRect(x: 1500, y: 0, width: 900, height: 1500), usable: CGRect(x: 1500, y: 0, width: 900, height: 1470))

    private func action(_ x: CGFloat, _ y: CGFloat, on display: Display, after previous: Action? = nil) -> Action? {
        SnapZones.target(at: CGPoint(x: x, y: y), among: [display],
                         previous: previous.map { SnapTarget(action: $0, display: display) })?.action
    }

    @Test func landscapeEdges() {
        #expect(action(24, 976, on: landscape) == .topLeft)
        #expect(action(1500, 1000, on: landscape) == .topRight)
        #expect(action(0, 0, on: landscape) == .bottomLeft)
        #expect(action(1480, 10, on: landscape) == .bottomRight)
        #expect(action(0, 900, on: landscape) == .topHalf)
        #expect(action(1499, 100, on: landscape) == .bottomHalf)
        #expect(action(4, 500, on: landscape) == .leftHalf)
        #expect(action(1496, 500, on: landscape) == .rightHalf)
        #expect(action(750, 1000, on: landscape) == .maximize)
        #expect(action(5, 500, on: landscape) == nil)
        #expect(action(750, 500, on: landscape) == nil)
    }

    @Test func bottomEdgeGivesThirdsAndSlidingWidensThem() {
        #expect(action(300, 0, on: landscape) == .firstThird)
        #expect(action(750, 0, on: landscape) == .centerThird)
        #expect(action(1300, 0, on: landscape) == .lastThird)
        #expect(action(750, 0, on: landscape, after: .firstThird) == .firstTwoThirds)
        #expect(action(750, 0, on: landscape, after: .firstTwoThirds) == .firstTwoThirds)
        #expect(action(750, 0, on: landscape, after: .lastThird) == .lastTwoThirds)
    }

    @Test func portraitSidesGiveThirdsAndTheBottomGivesHalves() {
        #expect(action(1500, 1200, on: portrait) == .firstThird)
        #expect(action(1500, 750, on: portrait) == .centerThird)
        #expect(action(2399, 300, on: portrait) == .lastThird)
        #expect(action(1700, 0, on: portrait) == .leftHalf)
        #expect(action(2200, 0, on: portrait) == .rightHalf)
    }
}

struct TodoLayoutTests {
    private let area = CGRect(x: 0, y: 70, width: 1500, height: 900)

    @Test func sidebarSitsBesideTheUsableArea() {
        #expect(TodoLayout.usable(area, sidebarWidth: 400) == CGRect(x: 0, y: 70, width: 1100, height: 900))
        #expect(TodoLayout.sidebar(in: area, width: 400, gap: 0) == CGRect(x: 1100, y: 70, width: 400, height: 900))
        #expect(TodoLayout.sidebar(in: area, width: 400, gap: 10) == CGRect(x: 1105, y: 80, width: 385, height: 880))
    }

    @Test func windowsMoveBeforeTheyShrink() {
        let usable = CGRect(x: 0, y: 70, width: 1100, height: 900)
        func cleared(_ x: CGFloat, _ width: CGFloat) -> CGRect? {
            TodoLayout.cleared(CGRect(x: x, y: 100, width: width, height: 500), from: usable, gap: 0)
        }
        #expect(cleared(100, 1000) == nil)
        #expect(cleared(900, 600) == CGRect(x: 500, y: 100, width: 600, height: 500))
        #expect(cleared(0, 1500) == CGRect(x: 0, y: 100, width: 1100, height: 500))
    }
}

struct SettingsTests {
    @Test func savedSettingsLoadBack() throws {
        var settings = Settings()
        settings.gap = 12
        settings.reflowShortcut = nil
        settings.shortcuts[.leftHalf] = nil
        settings.ignoredApps = ["com.example.game"]
        #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings)) == settings)
    }

    @Test func missingSettingsKeepTheirDefaults() throws {
        let settings = try JSONDecoder().decode(Settings.self, from: Data(#"{"gap": 8, "shortcuts": {"leftHalf": {"keyCode": 1, "modifierFlags": 262144}}}"#.utf8))
        #expect(settings.gap == 8 && settings.repeatMode == .adjacentDisplay && settings.reflowShortcut != nil)
        #expect(settings.shortcuts == [.leftHalf: Shortcut(keyCode: 1, modifierFlags: Shortcut.control)])
    }

    @Test func onlyOblongsOwnFilesAreImported() {
        for file in ["{}", "[]", #"{"gap": 8}"#, #"{"oblong": 1}"#, "words"] {
            #expect(throws: DecodingError.self, "\(file)") { try SettingsExport(data: Data(file.utf8)) }
        }
    }

    @Test func exportComesBackUnchanged() throws {
        var settings = Settings()
        settings.gap = 20
        settings.showsTodo = true
        settings.todoApp = "com.apple.reminders"
        settings.ignoredApps = ["a", "b"]
        settings.shortcuts[.center] = nil
        #expect(try SettingsExport(data: SettingsExport(settings).encoded()).settings == settings)
    }

    @Test func importSettlesAShortcutClash() throws {
        let file = #"{"oblong": 1, "settings": {"shortcuts": {"center": {"keyCode": 45, "modifierFlags": 786432}}}}"#
        let settings = try SettingsExport(data: Data(file.utf8)).settings
        #expect(settings.reflowShortcut == nil && settings.shortcuts.count == 1)
    }

    @Test func oneBadValueDoesNotLoseTheRest() throws {
        let file = #"{"gap": 8, "repeatMode": 99, "reflowShortcut": {"keyCode": -1, "modifierFlags": 0}}"#
        let settings = try JSONDecoder().decode(Settings.self, from: Data(file.utf8))
        #expect(settings.gap == 8 && settings.repeatMode == .adjacentDisplay && settings.reflowShortcut == nil)
    }

    @Test func badShortcutsAndNumbersAreSkippedOneByOne() throws {
        let file = #"{"gap": 1e300, "todoWidth": -5, "shortcuts": {"center": {"keyCode": 8, "modifierFlags": 8650752}, "future": {"keyCode": 1, "modifierFlags": 0}, "maximize": {"keyCode": 999, "modifierFlags": 0}}}"#
        let settings = try JSONDecoder().decode(Settings.self, from: Data(file.utf8))
        #expect(settings.gap == 100 && settings.todoWidth == 100)
        #expect(settings.shortcuts == [.center: Shortcut(keyCode: 8, modifierFlags: Shortcut.control)])
    }

    @Test func aClearedReflowShortcutStaysClearedAfterImport() throws {
        var settings = Settings()
        settings.reflowShortcut = nil
        #expect(try SettingsExport(data: SettingsExport(settings).encoded()).settings == settings)
    }

    @Test func aHiddenReflowShortcutGivesWay() {
        var settings = Settings()
        settings.setShortcut(settings.reflowShortcut, for: .center)
        #expect(settings.reflowShortcut == nil && settings.shortcuts[.center]?.keyCode == 45)
    }

    @Test func titlesReadNaturally() {
        #expect(Action.firstTwoThirds.title == "First Two Thirds")
        #expect(Action.leftHalf.title == "Left Half")
        #expect(Action.larger.title == "Make Larger")
    }
}
