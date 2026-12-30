import HourglassCore

enum AlertSound: String, Codable, CaseIterable, Sendable { case system, bell, chime, marimba, glass, strings }
enum TickSound: String, Codable, CaseIterable, Sendable { case clock, soft, wood, click }
enum MenuBarStyle: String, Codable, CaseIterable, Sendable { case icon, iconAndTime, time }
enum WidgetSize: String, Codable, CaseIterable, Sendable { case off, small, medium, large }
enum HotKeyAction: String, Codable, CaseIterable, Sendable { case toggle, stop, skip, restart, finish, toggleWidget, newTimer }

/// Everything the person can choose, saved as one file.
struct Preferences: Codable, Equatable, Sendable {
    // Timer
    var sessionMinutes = 20
    var shortBreakMinutes = 1
    var longBreakMinutes = 15
    var sessionsPerCycle = 4
    var breaks = BreakMode.shortAndLong
    var autoStartSessions = false
    var autoStartBreaks = false
    var manualFinish = false
    var resetAfterInactivity = false
    // Sleep
    var pauseOnSleep = false
    var resumeOnWake = false
    var keepAwake = false
    // Sounds
    var alertSound = AlertSound.system
    var alertVolume = 1.0
    var ticks = false
    var tickSound = TickSound.clock
    var tickVolume = 0.5
    var muteTicksInBreaks = true
    // Menu bar and widget
    var showInMenuBar = true
    var menuBarStyle = MenuBarStyle.iconAndTime
    var widgetSize = WidgetSize.off { didSet { if widgetSize == .off, oldValue != .off { lastWidgetSize = oldValue } } }
    /// The size it comes back in.
    var lastWidgetSize = WidgetSize.medium
    var widgetShowsControlsOnHover = true
    var widgetOnAllSpaces = true
    // Statistics
    var showCompletedOnly = false
    // Shortcuts, by `HotKeyAction.rawValue`
    var hotKeys: [String: KeyCombo] = [:]

    static let minutesRange = 1...600
    static let cycleRange = 2...10

    var timerSettings: TimerSettings {
        func minutes(_ value: Int) -> Duration {
            .seconds(60 * min(max(value, Self.minutesRange.lowerBound), Self.minutesRange.upperBound))
        }
        return TimerSettings(
            session: minutes(sessionMinutes), shortBreak: minutes(shortBreakMinutes), longBreak: minutes(longBreakMinutes),
            sessionsPerCycle: min(max(sessionsPerCycle, Self.cycleRange.lowerBound), Self.cycleRange.upperBound),
            breaks: breaks, autoStartSessions: autoStartSessions, autoStartBreaks: autoStartBreaks, manualFinish: manualFinish
        )
    }
}

// MARK: Defaults

/// What Restore Defaults puts back on each settings page. The history filter and where the widget is are not settings.
extension Preferences {
    mutating func restoreGeneral() {
        restore(\.showInMenuBar); restore(\.menuBarStyle)
        restore(\.widgetSize); restore(\.lastWidgetSize); restore(\.widgetShowsControlsOnHover); restore(\.widgetOnAllSpaces)
        restore(\.pauseOnSleep); restore(\.resumeOnWake); restore(\.keepAwake)
    }

    mutating func restoreTimer() {
        restore(\.sessionMinutes); restore(\.shortBreakMinutes); restore(\.longBreakMinutes)
        restore(\.sessionsPerCycle); restore(\.breaks)
        restore(\.autoStartSessions); restore(\.autoStartBreaks); restore(\.manualFinish); restore(\.resetAfterInactivity)
    }

    mutating func restoreSounds() {
        restore(\.alertSound); restore(\.alertVolume)
        restore(\.ticks); restore(\.tickSound); restore(\.tickVolume); restore(\.muteTicksInBreaks)
    }

    mutating func restoreShortcuts() { restore(\.hotKeys) }

    private mutating func restore<Value>(_ path: WritableKeyPath<Preferences, Value>) {
        self[keyPath: path] = Preferences()[keyPath: path]
    }
}
