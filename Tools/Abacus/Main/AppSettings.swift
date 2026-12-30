import AppKit
import Observation
import AbacusData
import AbacusEngine
import AbacusSupport
import MantelCore

/// Which figure the footer shows.
enum StatKind: String, CaseIterable {
    case total, average, count, minimum, maximum

    var title: String {
        switch self {
        case .total: return "Total"
        case .average: return "Average"
        case .count: return "Count"
        case .minimum: return "Minimum"
        case .maximum: return "Maximum"
        }
    }
}

/// Where settings are kept: `UserDefaults` in the app, a dictionary in snapshot and self-test runs.
protocol SettingsStore: AnyObject {
    func read(_ key: String) -> Any?
    func write(_ value: Any?, _ key: String)
}

extension SavedChoices: @MainActor SettingsStore {
    func read(_ key: String) -> Any? { object(forKey: key) }

    func write(_ value: Any?, _ key: String) { set(value, forKey: key) }
}

final class MemorySettingsStore: SettingsStore {
    private var values: [String: Any] = [:]

    func read(_ key: String) -> Any? { values[key] }
    func write(_ value: Any?, _ key: String) { values[key] = value }
}

/// Every user preference, persisted in `UserDefaults` and observable from SwiftUI and AppKit.
/// With `store == nil` (snapshot mode) nothing is read or written.
@MainActor
@Observable
final class AppSettings {
    enum Key: String {
        case theme, fontSize, precision, dollarCurrency, alwaysOnTop, showInMenuBar, showDockIcon
        case hotKey, notesFolder, sidebarVisible, statKind, lastNote, exportFormat, globals, quickHotKey
    }

    static let fontSizeRange: ClosedRange<Double> = 12...24
    static let precisionRange: ClosedRange<Int> = 0...10
    static let defaultFontSize = 15.0
    /// ⌃⌥Space
    static let defaultHotKey = KeyCombo(keyCode: 49, modifiers: NSEvent.ModifierFlags([.control, .option]).rawValue)

    /// ⌥⇧Space
    static let defaultQuickHotKey = KeyCombo(keyCode: 49, modifiers: NSEvent.ModifierFlags([.option, .shift]).rawValue)

    private let store: SettingsStore?
    @ObservationIgnored private var observers: [(Key) -> Void] = []

    var theme: ThemeMode { didSet { changed(.theme, theme.rawValue, oldValue != theme) } }
    var fontSize: Double { didSet { changed(.fontSize, fontSize, oldValue != fontSize) } }
    var precision: Int { didSet { changed(.precision, precision, oldValue != precision) } }
    var dollarCurrency: String { didSet { changed(.dollarCurrency, dollarCurrency, oldValue != dollarCurrency) } }
    var alwaysOnTop: Bool { didSet { changed(.alwaysOnTop, alwaysOnTop, oldValue != alwaysOnTop) } }
    var showInMenuBar: Bool { didSet { changed(.showInMenuBar, showInMenuBar, oldValue != showInMenuBar) } }
    var showDockIcon: Bool { didSet { changed(.showDockIcon, showDockIcon, oldValue != showDockIcon) } }
    /// nil means the user cleared the shortcut.
    var hotKey: KeyCombo? {
        didSet {
            guard oldValue != hotKey else { return }
            let data = hotKey.flatMap { try? JSONEncoder().encode($0) } ?? Data()
            changed(.hotKey, data, true)
        }
    }
    /// Opens the quick-calculation box; nil means the user cleared it.
    var quickHotKey: KeyCombo? {
        didSet {
            guard oldValue != quickHotKey else { return }
            let data = quickHotKey.flatMap { try? JSONEncoder().encode($0) } ?? Data()
            changed(.quickHotKey, data, true)
        }
    }
    /// nil means the default folder in Application Support.
    var notesFolderPath: String? { didSet { changed(.notesFolder, notesFolderPath, oldValue != notesFolderPath) } }
    var sidebarVisible: Bool { didSet { changed(.sidebarVisible, sidebarVisible, oldValue != sidebarVisible) } }
    var statKind: StatKind { didSet { changed(.statKind, statKind.rawValue, oldValue != statKind) } }
    var exportFormat: ExportFormat { didSet { changed(.exportFormat, exportFormat.rawValue, oldValue != exportFormat) } }
    /// Lines such as "gst = 10%" whose names work in every note.
    var globalVariables: String { didSet { changed(.globals, globalVariables, oldValue != globalVariables) } }
    /// File name of the note that was open last.
    @ObservationIgnored var lastNote: String? { didSet { if oldValue != lastNote { store?.write(lastNote, Key.lastNote.rawValue) } } }

    init(store: SettingsStore?) {
        self.store = store
        func string(_ key: Key) -> String? { store?.read(key.rawValue) as? String }
        func bool(_ key: Key, _ fallback: Bool) -> Bool { store?.read(key.rawValue) as? Bool ?? fallback }

        theme = string(.theme).flatMap(ThemeMode.init(rawValue:)) ?? .system
        let size = store?.read(Key.fontSize.rawValue) as? Double ?? Self.defaultFontSize
        fontSize = min(max(size, Self.fontSizeRange.lowerBound), Self.fontSizeRange.upperBound)
        let places = store?.read(Key.precision.rawValue) as? Int ?? 4
        precision = min(max(places, Self.precisionRange.lowerBound), Self.precisionRange.upperBound)

        let dollars = CurrencyCatalog.shared.dollarCurrencyCodes
        let regional = Locale.current.currency?.identifier.uppercased()
        let fallbackDollar = regional.flatMap { dollars.contains($0) ? $0 : nil } ?? (dollars.contains("USD") ? "USD" : dollars.first ?? "USD")
        let storedDollar = string(.dollarCurrency)
        dollarCurrency = storedDollar.flatMap { dollars.contains($0) ? $0 : nil } ?? fallbackDollar

        alwaysOnTop = bool(.alwaysOnTop, false)
        showInMenuBar = bool(.showInMenuBar, true)
        showDockIcon = bool(.showDockIcon, true)

        if let data = store?.read(Key.hotKey.rawValue) as? Data {
            hotKey = data.isEmpty ? nil : ((try? JSONDecoder().decode(KeyCombo.self, from: data)) ?? Self.defaultHotKey)
        } else {
            hotKey = Self.defaultHotKey
        }

        if let data = store?.read(Key.quickHotKey.rawValue) as? Data {
            quickHotKey = data.isEmpty ? nil : ((try? JSONDecoder().decode(KeyCombo.self, from: data)) ?? Self.defaultQuickHotKey)
        } else {
            quickHotKey = Self.defaultQuickHotKey
        }

        notesFolderPath = string(.notesFolder)
        sidebarVisible = bool(.sidebarVisible, false)
        statKind = string(.statKind).flatMap(StatKind.init(rawValue:)) ?? .total
        exportFormat = string(.exportFormat).flatMap(ExportFormat.init(rawValue:)) ?? .textWithAnswers
        globalVariables = string(.globals) ?? ""
        lastNote = string(.lastNote)
    }

    /// Calls `handler` on the main thread after a setting changes.
    func observe(_ handler: @escaping (Key) -> Void) {
        observers.append(handler)
    }

    /// What the engine needs to know from these settings, for notes and one-off calculations alike.
    var engineSettings: EngineSettings {
        var engine = EngineSettings()
        engine.precision = precision
        engine.defaultDollarCurrency = dollarCurrency
        engine.globals = globalVariables
        return engine
    }

    /// What “Restore Defaults” puts back on the General tab.
    struct General: Equatable {
        var theme: ThemeMode, fontSize: Double, alwaysOnTop: Bool, showInMenuBar: Bool, showDockIcon: Bool
        @MainActor static let defaults = General(theme: .system, fontSize: AppSettings.defaultFontSize, alwaysOnTop: false, showInMenuBar: true, showDockIcon: true)
    }

    var general: General {
        get { General(theme: theme, fontSize: fontSize, alwaysOnTop: alwaysOnTop, showInMenuBar: showInMenuBar, showDockIcon: showDockIcon) }
        set {
            theme = newValue.theme
            fontSize = newValue.fontSize
            alwaysOnTop = newValue.alwaysOnTop
            showInMenuBar = newValue.showInMenuBar
            showDockIcon = newValue.showDockIcon
        }
    }

    /// And on the Shortcuts tab.
    struct Shortcuts: Equatable {
        var hotKey: KeyCombo?, quickHotKey: KeyCombo?
        @MainActor static let defaults = Shortcuts(hotKey: AppSettings.defaultHotKey, quickHotKey: AppSettings.defaultQuickHotKey)
    }

    var shortcuts: Shortcuts {
        get { Shortcuts(hotKey: hotKey, quickHotKey: quickHotKey) }
        set { hotKey = newValue.hotKey; quickHotKey = newValue.quickHotKey }
    }

    /// The Dock icon can only be hidden while the menu bar item gives another way in.
    var effectiveShowDockIcon: Bool { showDockIcon || !showInMenuBar }

    private func changed(_ key: Key, _ value: Any?, _ didChange: Bool) {
        guard didChange else { return }
        store?.write(value, key.rawValue)
        for observer in observers { observer(key) }
    }
}
