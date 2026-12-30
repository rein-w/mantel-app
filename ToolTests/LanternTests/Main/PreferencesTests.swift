import Foundation
import LanternCore
import LanternDisplay
import LanternSupport
import Testing
@testable import Lantern

@MainActor struct PreferencesTests {
    /// Written by Lantern 1.0.0, before the family style.
    private let old = Bundle.module.url(forResource: "settings-1.0.0", withExtension: "json", subdirectory: "Fixtures")!

    private func temporaryFile() -> URL { URL.temporaryDirectory.appending(path: "lantern-tests/\(UUID().uuidString)/settings.json") }

    @Test func opensAFileFromTheOldVersion() {
        let p = PreferencesFile(url: old).load()
        #expect(!p.isOn && !p.followsTimeZone && p.pausesInFullScreen && p.darkAtSunset && p.bedtimeReminder)
        #expect(p.schedule.place.name == "Sydney" && p.schedule.day.kelvin == 4000 && p.schedule.wakeTime == 480)
        #expect(p.schedule.bedtime == Tone(kelvin: 1900, brightness: 0.8) && p.schedule.weekendWakeTime == 540)
        #expect(p.schedule.sunsetStart == .sun(offset: -30))
        #expect(p.rules == [AppRule(bundleID: "com.apple.Photos", name: "Photos", effect: .off)])
        #expect(p.displays["D1"]?.strength == 1.2 && p.methods["D1"] == .overlay)
        #expect(p.shortcuts["warmer"]?.keys.label == "⌃⌘↑" && p.shortcuts["restore"] == nil && p.shortcuts["toggle"] != nil)
        // New in this version.
        #expect(p.showsInMenuBar && p.hasSeenWelcome)
    }

    @Test func savesWhatTheOldVersionCanRead() throws {
        let file = PreferencesFile(url: temporaryFile())
        try file.save(PreferencesFile(url: old).load())
        func json(_ url: URL) throws -> [String: Any] { try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]) }
        var new = try json(file.url)
        #expect(new.removeValue(forKey: "showsInMenuBar") as? Bool == true && new.removeValue(forKey: "hasSeenWelcome") as? Bool == true)
        #expect(try NSDictionary(dictionary: new) == NSDictionary(dictionary: json(old)))
    }

    @Test func onlyANewPersonSeesTheWelcome() throws {
        let file = PreferencesFile(url: temporaryFile())
        #expect(!file.load().hasSeenWelcome)
        // Left halfway: it comes back next time.
        try file.save(file.load())
        #expect(!file.load().hasSeenWelcome)
    }

    @Test func shortcutsSurviveTheSharedRecorder() {
        for combo in HotAction.defaults.values { #expect(KeyCombo(combo.keys) == combo) }
    }

    @Test func restoringATabLeavesTheOthersAndTheAppList() {
        let before = PreferencesFile(url: old).load()
        var p = before
        p.copy(.general, from: .initial)
        #expect(!p.darkAtSunset && !p.bedtimeReminder && !p.pausesInFullScreen)
        #expect(p.rules == before.rules && p.schedule == before.schedule && p.shortcuts == before.shortcuts && p.displays == before.displays)
        p.copy(.general, from: before)
        #expect(p == before)
        for page in Page.allCases { p.copy(page, from: .initial); p.copy(page, from: before) }
        #expect(p == before)
    }
}
