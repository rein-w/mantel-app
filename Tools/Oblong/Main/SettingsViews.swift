import FamilyKit
import OblongCore
import SwiftUI
import UniformTypeIdentifiers

struct WindowsView: View {
    let app: AppController
    @State private var macTiles = MacTiling.isOn

    var body: some View {
        @Bindable var store = app.store
        Form {
            Section {
                Toggle(isOn: $store.settings.snapsByDragging) {
                    Text("Snap windows by dragging")
                    if store.settings.snapsByDragging, macTiles { Text("macOS does this too. Turn that off so the two don’t compete.") }
                }
                if store.settings.snapsByDragging, macTiles {
                    LabeledContent("Tiling in macOS") { Button("Open System Settings") { MacTiling.openSettings() } }
                }
                Toggle("Restore size when unsnapped", isOn: $store.settings.restoresSizeWhenUnsnapped)
            }
            Section {
                Picker("Repeated commands", selection: $store.settings.repeatMode) {
                    ForEach([RepeatMode.nothing, .cycleDisplays, .cycleSizes, .adjacentDisplay, .adjacentDisplayAndCycle], id: \.self) {
                        Text($0.title)
                    }
                }
                .plainMenu()
                LabeledContent("Gaps between windows") {
                    HStack(spacing: Space.s) {
                        Slider(value: $store.settings.gap.rounded, in: Settings.gapRange)
                            .accessibilityLabel("Gaps between windows")
                            .accessibilityValue("\(Int(store.settings.gap)) pixels")
                        Text("\(Int(store.settings.gap)) px")
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                }
                Toggle(isOn: $store.settings.movesCursorAcrossDisplays) {
                    Text("Move pointer with window")
                    Text("When the window goes to another display.")
                }
            }
            Section {
                Toggle(isOn: $store.settings.showsTodo) {
                    Text("Show Todo mode in Mantel")
                    Text("Keeps an app you choose visible at the right of its display.")
                }
                LabeledContent {
                    HStack(spacing: Space.s) {
                        TextField("Todo app width", value: $store.settings.todoWidth.clamped(to: Settings.todoWidthRange),
                                  format: .number.grouping(.never).precision(.fractionLength(0)))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                        Stepper("Todo app width", value: $store.settings.todoWidth, in: Settings.todoWidthRange, step: 10).labelsHidden()
                        Text("px")
                    }
                } label: {
                    Text("Todo app width")
                    Text(store.settings.showsTodo ? "100 to 2000" : "Turn on Todo mode to change this.")
                }
                .disabled(!store.settings.showsTodo)
                LabeledContent("Reflow Todo") { Recorder(name: "Reflow Todo", shortcut: $store.settings.reflowShortcut, app: app) }
                    .disabled(!store.settings.showsTodo)
            }
            RestoreDefaultsRow($store.settings, defaults: store.settings.withWindowDefaults)
            Section { SettingsFileRow(store: app.store) }
        }
        .reportsSaveProblems(app.store)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in macTiles = MacTiling.isOn }
    }
}

struct ShortcutsView: View {
    let app: AppController
    @AppStorage("showsMoreShortcuts") private var showsMore = false

    var body: some View {
        @Bindable var store = app.store
        Form {
            ForEach([Action.Group.halves, .corners, .sizing, .displays], id: \.self) { group in
                Section { rows(group) }
            }
            Section { DisclosureGroup("More shortcuts", isExpanded: $showsMore) {} }
            if showsMore {
                ForEach([Action.Group.thirds, .edges, .fourths, .sixths], id: \.self) { group in
                    Section { rows(group) }
                }
            }
            Section {
                Toggle(isOn: $store.settings.allowsAnyShortcut) {
                    Text("Allow any shortcut")
                    Text("Even ones that typing, macOS or most apps use.")
                }
            }
            RestoreRow(store: store, title: "Restore Default Shortcuts…", question: "Which shortcuts do you want to use?",
                       detail: "This replaces all your current shortcuts.",
                       choices: [("Control-Option", { $0.replaceShortcuts(with: ShortcutSet.controlOption.shortcuts) }),
                                 ("Option-Command", { $0.replaceShortcuts(with: ShortcutSet.optionCommand.shortcuts) })])
        }
        .reportsSaveProblems(app.store)
    }

    private func rows(_ group: Action.Group) -> some View {
        ForEach(group.actions) { action in
            LabeledContent {
                Recorder(name: action.name, shortcut: Binding { app.store.settings.shortcuts[action] } set: { app.store.settings.setShortcut($0, for: action) }, app: app)
            } label: {
                Label { Text(action.name) } icon: { Image(nsImage: action.icon).foregroundStyle(.secondary).accessibilityHidden(true) }
            }
        }
    }
}

struct AboutView: View {
    var bundle = Bundle.main

    var body: some View {
        AboutPage(name: "Oblong", version: bundle.infoDictionary?["CFBundleShortVersionString"] as? String,
                  credits: bundle.infoDictionary?["NSHumanReadableCopyright"] as? String ?? "",
                  acknowledgements: bundle.url(forResource: "THIRD_PARTY_LICENSES", withExtension: "txt"))
    }
}

/// The shared recorder, connected to Oblong's own shortcuts.
private struct Recorder: View {
    let name: String
    @Binding var shortcut: Shortcut?
    let app: AppController

    var body: some View {
        KeyRecorder(name, keys: Binding { shortcut?.keys } set: { shortcut = $0.map(Shortcut.init) },
                    allowsAny: app.store.settings.allowsAnyShortcut, problem: app.problem(with: shortcut),
                    userOf: { app.userOf(Shortcut($0)) }, onRecording: app.setRecording)
    }
}

/// Asks which set of shortcuts to go back to, with Undo until something else changes.
private struct RestoreRow: View {
    let store: SettingsStore
    let title: String, question: String, detail: String
    let choices: [(name: String, change: (inout Settings) -> Void)]
    @State private var isAsking = false
    @State private var last: (before: Settings, after: Settings)?

    var body: some View {
        Section {} footer: {
            ButtonRow {
                if let last, last.after == store.settings {
                    Button("Undo") { store.settings = last.before }.keyboardShortcut("z")
                }
                Button(title) { isAsking = true }
            }
        }
        .confirmationDialog(question, isPresented: $isAsking) {
            ForEach(choices, id: \.name) { choice in
                Button(choice.name) {
                    let before = store.settings
                    choice.change(&store.settings)
                    last = before == store.settings ? nil : (before, store.settings)
                }
            }
        } message: {
            Text(detail)
        }
    }
}

/// Import and export, with the result underneath.
private struct SettingsFileRow: View {
    let store: SettingsStore
    @State private var isImporting = false
    @State private var isExporting = false
    @State private var result: (text: String, kind: MessageKind)?

    var body: some View {
        LabeledContent {
            HStack(spacing: Space.s) {
                Button("Import…") { isImporting = true }
                Button("Export…") { isExporting = true }
            }
            .fileExporter(isPresented: $isExporting, document: ConfigFile(settings: store.settings), contentType: .json,
                          defaultFilename: "OblongConfig") {
                switch $0 {
                case .success: result = ("Exported", .success)
                case .failure(let error): result = (error.localizedDescription, .failure)
                }
            }
        } label: {
            Text("Settings file")
            Text("Keeps a copy, or brings one in from another Mac.")
            if let result {
                Label(result.text, systemImage: result.kind.symbol).foregroundStyle(result.kind.tint.color)
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { importFile($0) }
        .onChange(of: result?.text) { _, text in
            if let text { AccessibilityNotification.Announcement(text).post() }
        }
    }

    private func importFile(_ file: Result<URL, any Error>) {
        do {
            let url = try file.get()
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            store.settings = try SettingsExport(data: Data(contentsOf: url)).settings
            result = ("Imported", .success)
        } catch is DecodingError {
            result = ("That file isn’t an Oblong settings file.", .failure)
        } catch {
            result = (error.localizedDescription, .failure)
        }
    }
}

private extension View {
    func reportsSaveProblems(_ store: SettingsStore) -> some View {
        VStack(spacing: 0) {
            if let problem = store.saveProblem {
                NoticeBar("Your settings couldn’t be saved", detail: problem, kind: .failure) {
                    Button("Try Again") { store.save() }
                }
                .padding([.horizontal, .top], 20)
            }
            self
        }
    }
}

private struct ConfigFile: FileDocument {
    static let readableContentTypes = [UTType.json]
    let data: Data

    init(settings: Settings) { data = (try? SettingsExport(settings).encoded()) ?? Data() }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private extension RepeatMode {
    var title: String {
        switch self {
        case .nothing: "Do nothing"
        case .cycleDisplays: "Cycle through displays"
        case .cycleSizes: "Cycle ½, ⅔ and ⅓ on halves"
        case .adjacentDisplay: "Move to adjacent display on left or right"
        case .adjacentDisplayAndCycle: "Move to display on left or right, cycle sizes on others"
        }
    }
}

private extension Binding<Double> {
    var rounded: Binding<Double> { Binding { wrappedValue } set: { wrappedValue = $0.rounded() } }

    func clamped(to range: ClosedRange<Double>) -> Binding<Double> { Binding { wrappedValue } set: { wrappedValue = range.clamp($0) } }
}

private extension Settings {
    var withWindowDefaults: Settings {
        var new = self
        new.restoreWindowDefaults()
        return new
    }
}
