import FamilyKit
import Foundation
import LanternCore
import LanternDisplay
import LanternSupport

/// Everything Lantern remembers between launches.
struct Preferences: Codable, Equatable {
    var version = 1
    var isOn = true
    var schedule: ScheduleSettings
    /// Keep the city in step with the Mac's time zone.
    var followsTimeZone = true
    var rules: [AppRule] = []
    var pausesInFullScreen = false
    var displays: [String: DisplayPreference] = [:]
    var methods: [String: DisplayMethod] = [:]
    var shortcuts: [String: KeyCombo] = HotAction.defaults
    var darkAtSunset = false
    var bedtimeReminder = false
    var showsInMenuBar = true
    var hasSeenWelcome = false

    static var initial: Preferences { Preferences(schedule: ScheduleSettings(place: .matching(.current))) }

    /// Takes one settings tab's choices from another set. The app list is the person's own, so it stays.
    mutating func copy(_ page: Page, from other: Preferences) {
        switch page {
        case .general:
            showsInMenuBar = other.showsInMenuBar
            darkAtSunset = other.darkAtSunset
            bedtimeReminder = other.bedtimeReminder
            pausesInFullScreen = other.pausesInFullScreen
        case .schedule:
            schedule = other.schedule
            followsTimeZone = other.followsTimeZone
        case .displays:
            displays = other.displays
            methods = other.methods
        case .shortcuts: shortcuts = other.shortcuts
        case .about: break
        }
    }
}

/// The saved format is Lantern's own; the shared recorder has another.
extension KeyCombo {
    init(_ keys: ShortcutKeys) { self.init(keyCode: UInt32(keys.keyCode), modifiers: keys.modifierFlags) }
    var keys: ShortcutKeys { ShortcutKeys(keyCode: Int(keyCode), modifierFlags: modifiers) }
}

/// Things a global shortcut can do.
enum HotAction: String, CaseIterable, Identifiable {
    case toggle, trueColours, warmer, cooler, dimmer, brighter, restore
    var id: Self { self }

    var title: String {
        switch self {
        case .toggle: "Turn on or off"
        case .trueColours: "Hold to see true colours"
        case .warmer: "Warmer"
        case .cooler: "Cooler"
        case .dimmer: "Dimmer"
        case .brighter: "Brighter"
        case .restore: "Restore normal screen"
        }
    }

    /// Control-Option-Command with L, T and 0. The rest start empty.
    static let defaults: [String: KeyCombo] = {
        let modifiers: UInt = 1 << 18 | 1 << 19 | 1 << 20
        return [toggle.rawValue: KeyCombo(keyCode: 37, modifiers: modifiers),
                trueColours.rawValue: KeyCombo(keyCode: 17, modifiers: modifiers),
                restore.rawValue: KeyCombo(keyCode: 29, modifiers: modifiers)]
    }()
}

/// Reads and writes the settings file.
struct PreferencesFile {
    /// LANTERN_SETTINGS points a test run at another file, so it leaves the real settings alone.
    var url = ProcessInfo.processInfo.environment["LANTERN_SETTINGS"].map { URL(filePath: $0) }
        ?? URL.applicationSupportDirectory.appending(path: "Lantern/settings.json")

    func load() -> Preferences {
        let initial = Preferences.initial
        guard let data = try? Data(contentsOf: url) else { return initial }
        do {
            // Start from the defaults, so a file from an older version still opens.
            var defaults = try JSONSerialization.jsonObject(with: JSONEncoder().encode(initial)) as? [String: Any] ?? [:]
            // A file from before the welcome belongs to someone who already knows Lantern.
            defaults["hasSeenWelcome"] = true
            let saved = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            let merged = defaults.merging(saved) { _, new in new }
            return try JSONDecoder().decode(Preferences.self, from: JSONSerialization.data(withJSONObject: merged))
        } catch {
            // Keep the unreadable file rather than overwrite it.
            let kept = url.deletingLastPathComponent().appending(path: "settings-unreadable.json")
            _ = try? FileManager.default.replaceItemAt(kept, withItemAt: url)
            return initial
        }
    }

    func save(_ preferences: Preferences) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(preferences).write(to: url, options: .atomic)
    }
}
