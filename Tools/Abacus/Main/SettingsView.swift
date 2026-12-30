import SwiftUI
import AbacusData
import AbacusEngine
import AbacusSupport
import FamilyKit
import MantelCore

/// What the Settings window shows about exchange rates; refreshed when `RateStore` posts an update.
@MainActor
@Observable
final class RatesModel {
    /// When the rates were last fetched, and the day the provider put on them.
    private(set) var date = Date.distantPast
    private(set) var published: Date?
    private(set) var isBundled = true
    private(set) var lastError: String?
    private(set) var isUpdating = false
    /// Ends "updating" if the store takes too long; a newer update replaces it.
    @ObservationIgnored private var giveUp: Task<Void, Never>?

    init() {
        sync()
    }

    func sync() {
        let table = RateStore.shared.table
        date = table.date
        published = table.published
        isBundled = table.isBundled
        lastError = RateStore.shared.lastError
    }

    /// Fetches rates. `force` skips the store's "fresh enough" check.
    func update(force: Bool) {
        isUpdating = true
        Task { [weak self] in
            // A failure is shown from the store's `lastError`.
            _ = try? await RateStore.shared.refresh(force: force)
            self?.finishUpdate()
        }
        // Never leave the button disabled if the store does not answer.
        giveUp?.cancel()
        giveUp = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30), clock: .suspending)
            guard !Task.isCancelled else { return }
            self?.finishUpdate()
        }
    }

    private func finishUpdate() {
        giveUp?.cancel()
        giveUp = nil
        isUpdating = false
        sync()
    }
}

/// The Settings tabs.
enum SettingsTab: String, CaseIterable {
    case general = "General", calculation = "Calculation", shortcuts = "Shortcuts"
}

/// Things the Settings view asks the app to do.
struct SettingsActions {
    var chooseNotesFolder: () -> Void = {}
    var revealNotesFolder: () -> Void = {}
    var resetNotesFolder: () -> Void = {}
}

/// One tab of the Settings window.
struct SettingsView: View {
    let tab: SettingsTab
    @Bindable var settings: AppSettings
    var rates: RatesModel
    var actions = SettingsActions()

    static func pages(settings: AppSettings, rates: RatesModel, actions: SettingsActions) -> [ToolPage] {
        SettingsTab.allCases.map { tab in
            ToolPage(tab.rawValue) { SettingsView(tab: tab, settings: settings, rates: rates, actions: actions) }
        }
    }

    var body: some View {
        switch tab {
        case .general: general
        case .calculation: calculation
        case .shortcuts: shortcuts
        }
    }

    // MARK: General

    private var general: some View {
        Form {
            Section {
                Toggle("Keep window on top", isOn: $settings.alwaysOnTop)
            }
            Section {
                Picker("Appearance", selection: $settings.theme) {
                    ForEach(ThemeMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                .pickerStyle(.segmented)
                NumberRow(title: "Text size", unit: "pt",
                          range: Int(AppSettings.fontSizeRange.lowerBound)...Int(AppSettings.fontSizeRange.upperBound),
                          value: Binding(get: { Int(settings.fontSize) }, set: { settings.fontSize = Double($0) }))
            }
            Section {
                LabeledContent {
                    HStack(spacing: Space.s) {
                        Button("Show in Finder", action: actions.revealNotesFolder)
                        Button("Choose…", action: actions.chooseNotesFolder)
                    }
                } label: {
                    Text("Notes folder")
                    Text(notesFolderDisplay).lineLimit(1).truncationMode(.middle).help(notesFolderDisplay)
                }
                if settings.notesFolderPath != nil {
                    ButtonRow { Button("Use Default Folder", action: actions.resetNotesFolder) }
                }
            }
            RestoreDefaultsRow($settings.general, defaults: .defaults)
        }
    }

    private var notesFolderDisplay: String {
        ((settings.notesFolderPath ?? NoteStore.defaultFolder.path) as NSString).abbreviatingWithTildeInPath
    }

    // MARK: Calculation

    private var calculation: some View {
        Form {
            Section {
                NumberRow(title: "Decimal places", range: AppSettings.precisionRange, value: $settings.precision)
                Picker("$ means", selection: $settings.dollarCurrency) {
                    ForEach(CurrencyCatalog.shared.dollarCurrencyCodes, id: \.self) { code in
                        Text(Self.currencyLabel(code)).tag(code)
                    }
                }
                .plainMenu()
            }
            Section("Variables for every note") {
                TextEditor(text: $settings.globalVariables)
                    .font(.system(size: 13, design: .monospaced))
                    .autocorrectionDisabled()
                    .scrollContentBackground(.hidden)
                    .frame(height: 64)
                    .accessibilityLabel("Variables for every note")
                if let problem = globalsProblem {
                    ProblemText(problem)
                } else {
                    Text("One per line, like gst = 10%. A note can still give a name its own value.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Section {
                LabeledContent {
                    HStack(spacing: Space.s) {
                        if rates.isUpdating { ProgressView().controlSize(.small) }
                        Button("Update Now") { rates.update(force: true) }.disabled(rates.isUpdating)
                    }
                } label: {
                    Text("Exchange rates")
                    Text(ratesDescription)
                }
                if let error = rates.lastError, !error.isEmpty { ProblemText(error) }
            }
        }
    }

    /// Says which line of the global variables does not set one, if any.
    private var globalsProblem: String? {
        let text = settings.globalVariables
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var engine = EngineSettings()
        engine.precision = settings.precision
        engine.defaultDollarCurrency = settings.dollarCurrency
        for line in Engine.evaluate(text, settings: engine).lines {
            switch line.kind {
            case .empty, .comment, .header:
                continue
            case .error:
                return "Line \(line.lineIndex + 1): \(line.errorMessage ?? "can’t be worked out")"
            default:
                if line.kind != .value || line.assignedVariable == nil {
                    return "Line \(line.lineIndex + 1) doesn’t set a variable. Write it like gst = 10%."
                }
            }
        }
        return nil
    }

    private var ratesDescription: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = rates.isBundled ? .none : .short
        let date = formatter.string(from: rates.date)
        if rates.isBundled { return "Estimates from \(date)" }
        // At weekends the newest rates are a few days old, however recently they were checked.
        guard let published = rates.published, rates.date.timeIntervalSince(published) > 36 * 3600 else { return "Updated \(date)" }
        formatter.timeStyle = .none
        return "Updated \(date) with rates from \(formatter.string(from: published))"
    }

    private static func currencyLabel(_ code: String) -> String {
        if let name = CurrencyCatalog.shared.info(code: code)?.name { return "\(code) – \(name)" }
        return code
    }

    // MARK: Shortcuts

    private var shortcuts: some View {
        Form {
            Section {
                shortcutRow("Show or hide Abacus", $settings.hotKey,
                            other: settings.quickHotKey, otherName: "Quick sum")
                shortcutRow("Quick sum", help: "A small box for one sum. Return copies its answer.", $settings.quickHotKey,
                            standard: AppSettings.defaultQuickHotKey,
                            other: settings.hotKey, otherName: "Show or hide Abacus")
            }
            RestoreDefaultsRow($settings.shortcuts, defaults: .defaults)
        }
    }

    private func shortcutRow(_ name: String, help: String? = nil, _ combo: Binding<KeyCombo?>, standard: KeyCombo? = nil,
                             other: KeyCombo?, otherName: String) -> some View {
        LabeledContent { recorder(name, combo, standard: standard, other: other, otherName: otherName) } label: {
            Text(name)
            if let help { Text(help) }
        }
    }

    private func recorder(_ name: String, _ combo: Binding<KeyCombo?>, standard: KeyCombo? = nil, other: KeyCombo?, otherName: String) -> some View {
        KeyRecorder(name, keys: Binding(get: { combo.wrappedValue?.keys }, set: { combo.wrappedValue = $0.map { KeyCombo($0) } }), standard: standard?.keys,
                    problem: ShortcutHub.shared.problem(with: combo.wrappedValue?.keys, for: .tool(.abacus)),
                    userOf: { $0 == other?.keys ? otherName : ShortcutHub.shared.otherUser(of: $0, than: .tool(.abacus)) },
                    onRecording: { $0 ? ShortcutHub.shared.pause() : ShortcutHub.shared.resume() })
    }

    /// The same recorder, for Mantel's Shortcuts page.
    var mainRecorder: some View { recorder("Show or hide Abacus", $settings.hotKey, other: settings.quickHotKey, otherName: "Quick sum") }
}

/// A number typed or stepped, with its range underneath. Checked on Return or on leaving the field.
private struct NumberRow: View {
    let title: String
    var unit: String?
    let range: ClosedRange<Int>
    @Binding var value: Int
    @State private var typed: Int?

    var body: some View {
        LabeledContent {
            HStack(spacing: Space.s) {
                TextField(title, value: Binding(get: { typed ?? value }, set: { typed = $0 }), format: .number)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 80)
                Stepper(title, value: $value, in: range).labelsHidden()
                if let unit { Text(unit) }
            }
        } label: {
            Text(title)
            Text("\(range.lowerBound) to \(range.upperBound)")
        }
        .onChange(of: typed) { _, new in
            guard let new else { return }
            value = min(max(new, range.lowerBound), range.upperBound)
            typed = nil
        }
    }
}

private struct ProblemText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: MessageKind.failure.symbol).font(.subheadline).foregroundStyle(Palette.danger.color)
    }
}
