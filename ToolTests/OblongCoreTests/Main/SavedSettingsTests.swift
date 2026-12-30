import Foundation
import Testing
import OblongCore

struct SavedSettingsTests {
    /// Written by the version before the shared style.
    private var old: Data {
        get throws { try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/settings-before-style", withExtension: "json"))) }
    }

    @Test func oldSettingsLoadAndSaveUnchanged() throws {
        let settings = try JSONDecoder().decode(Settings.self, from: old)
        #expect(settings.gap == 12 && settings.repeatMode == .cycleSizes && settings.todoWidth == 350)
        #expect(settings.todoApp == "com.apple.reminders" && settings.reflowShortcut == nil && settings.shortcuts.count == 2)
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? NSDictionary
        #expect(try saved == JSONSerialization.jsonObject(with: old) as? NSDictionary)
    }

    @Test func hiddenIconStaysHidden() throws {
        var settings = try JSONDecoder().decode(Settings.self, from: old)
        #expect(!settings.showsMenuBarIcon)
        settings.gap = 3
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any]
        #expect(saved?["hidesMenuBarIcon"] as? Bool == true)
        settings.showsMenuBarIcon = true
        #expect(!settings.hidesMenuBarIcon)
    }

    @Test func restoringWindowDefaultsKeepsEverythingElse() throws {
        var settings = try JSONDecoder().decode(Settings.self, from: old)
        let before = settings, new = Settings()
        settings.restoreWindowDefaults()
        #expect(settings.gap == 0 && settings.repeatMode == new.repeatMode && settings.todoWidth == 400 && !settings.showsTodo)
        #expect(settings.reflowShortcut == new.reflowShortcut)
        #expect(settings.shortcuts == before.shortcuts && settings.todoApp == before.todoApp && settings.ignoredApps == before.ignoredApps)
        #expect(settings.hidesMenuBarIcon)

        settings.setShortcut(new.reflowShortcut, for: .center)
        settings.restoreWindowDefaults()
        #expect(settings.reflowShortcut == nil, "a window shortcut keeps its keys")
    }
}
