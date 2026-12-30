import FamilyKit
import LanternCore
import LanternDisplay
import LanternSupport
import MantelCore
import SwiftUI
import UniformTypeIdentifiers

/// The tabs, in order.
enum Page: String, CaseIterable {
    case general, schedule, displays, shortcuts, about

    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .schedule: "sun.horizon"
        case .displays: "display"
        case .shortcuts: "keyboard"
        case .about: "info.circle"
        }
    }

    @MainActor @ViewBuilder func view(_ model: AppModel) -> some View {
        switch self {
        case .general: GeneralPage(model: model)
        case .schedule: SchedulePage(model: model)
        case .displays: DisplaysPage(model: model)
        case .shortcuts: ShortcutsPage(model: model)
        case .about: AboutPage(name: "Lantern", credits: "Warms your screen in the evening.")
        }
    }
}

private extension Text {
    /// Quiet help under a group.
    func help() -> some View { font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

/// What the Undo button is called and how it puts things back.
private struct Undo {
    var name: String
    var back: (inout Preferences) -> Void
}

/// The bottom row of a tab. Restoring happens at once and can be undone until the window closes.
private struct RestoreRow: View {
    let model: AppModel, page: Page
    @Binding var undo: Undo?

    var body: some View {
        Section {} footer: {
            HStack(spacing: Space.s) {
                Spacer()
                if let undo {
                    Button("Undo \(undo.name)") { undo.back(&model.preferences); self.undo = nil }.keyboardShortcut("z")
                }
                Button("Restore Defaults") {
                    let old = model.preferences
                    model.preferences.copy(page, from: .initial)
                    if model.preferences != old { undo = Undo(name: "Restore Defaults") { $0.copy(page, from: old) } }
                }
            }
        }
    }
}

/// Picks a clock time stored as minutes after midnight.
private struct TimeField: View {
    var title: String
    @Binding var minutes: Int
    var body: some View {
        DatePicker(title, selection: Binding(
            get: { Calendar.current.date(bySettingHour: minutes / 60 % 24, minute: minutes % 60, second: 0, of: .now) ?? .now },
            set: {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }), displayedComponents: .hourAndMinute)
    }
}

// MARK: General

private struct GeneralPage: View {
    @Bindable var model: AppModel
    @State private var undo: Undo?

    var body: some View {
        Form {
            if let problem = model.saveProblem {
                Section {
                    LabeledContent {
                        Button("Try Again") { model.save() }
                    } label: {
                        Text("Couldn’t save your settings").foregroundStyle(Palette.danger.color)
                        Text(problem)
                    }
                }
            }
            Section {
                Toggle("Dark appearance from sunset", isOn: Binding(
                    get: { model.preferences.darkAtSunset }, set: { on in Task { await model.setDarkAtSunset(on) } }))
                if model.isBlocked(.automation) {
                    BlockedLine("Dark mode won’t switch until Automation is allowed.", need: .automation, permissions: model.permissions)
                }
                Toggle("Remind me at bedtime", isOn: Binding(
                    get: { model.preferences.bedtimeReminder }, set: { on in Task { await model.setBedtimeReminder(on) } }))
                if model.isBlocked(.notifications) {
                    BlockedLine("The reminder won’t show until Notifications are allowed.", need: .notifications, permissions: model.permissions)
                }
            }
            AppRules(model: model, undo: $undo)
            RestoreRow(model: model, page: .general, undo: $undo)
        }
        .task {
            // Permissions change in System Settings, which says nothing.
            while !Task.isCancelled {
                await model.checkPermissions()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

private struct AppRules: View {
    @Bindable var model: AppModel
    @Binding var undo: Undo?
    @State private var selected: Set<String> = []
    @State private var isChoosing = false

    private var rules: [AppRule] { model.preferences.rules }

    var body: some View {
        Section("Apps") {
            Toggle("Pause in full screen", isOn: $model.preferences.pausesInFullScreen)
            VStack(alignment: .leading, spacing: Space.s) {
                Text("While these apps are in front")
                if rules.isEmpty { Text("Add an app that needs true colours, such as a photo editor.").help() } else { list }
                HStack(spacing: Space.xs) {
                    Button { isChoosing = true } label: { symbol("Add App", "plus") }.help("Add an app")
                    Button(action: remove) { symbol("Remove App", "minus") }.help("Remove the selected app").disabled(selected.isEmpty)
                }
            }
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.application]) { result in
            guard case .success(let url) = result, let id = Bundle(url: url)?.bundleIdentifier else { return }
            model.setRule(.off, bundleID: id, name: FileManager.default.displayName(atPath: url.path))
        }
        .fileDialogDefaultDirectory(.applicationDirectory)
    }

    private var list: some View {
        List(rules, selection: $selected) { rule in
            HStack(spacing: Space.s) {
                Image(nsImage: icon(rule.bundleID)).resizable().frame(width: 20, height: 20).accessibilityHidden(true)
                Text(rule.name).lineLimit(1)
                Spacer()
                Picker(rule.name, selection: Binding(
                    get: { rule.effect }, set: { model.setRule($0, bundleID: rule.bundleID, name: rule.name) })) {
                    Text("Gentler").tag(AppRule.Effect.gentler)
                    Text("Off").tag(AppRule.Effect.off)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .frame(height: 24)
            .contextMenu { Button("Remove \(rule.name)") { selected = [rule.bundleID]; remove() } }
        }
        .listStyle(.bordered)
        .environment(\.defaultMinListRowHeight, 32)
        .frame(height: min(CGFloat(rules.count), 6) * 32 + 4)
        .onDeleteCommand(perform: remove)
    }

    private func remove() {
        let gone = rules.filter { selected.contains($0.bundleID) }
        guard let first = rules.firstIndex(where: { selected.contains($0.bundleID) }) else { return }
        model.preferences.rules.removeAll { selected.contains($0.bundleID) }
        selected = rules.isEmpty ? [] : [rules[min(first, rules.count - 1)].bundleID]
        undo = Undo(name: "Remove \(gone.count == 1 ? gone[0].name : "\(gone.count) Apps")") { preferences in
            preferences.rules = (preferences.rules.filter { rule in !gone.contains { $0.bundleID == rule.bundleID } } + gone)
                .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        }
    }

    /// Plus and minus differ in height, which would make their buttons differ too.
    private func symbol(_ title: String, _ name: String) -> some View {
        Label(title, systemImage: name).labelStyle(.iconOnly).frame(width: 12, height: 14)
    }

    private func icon(_ bundleID: String) -> NSImage {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .application)
    }
}

// MARK: Schedule

private struct SchedulePage: View {
    @Bindable var model: AppModel
    @State private var undo: Undo?
    /// Nothing can be previewed while Lantern is off, so the choice is kept here.
    @State private var chosen: Phase?
    private var phase: Phase { model.previewPhase ?? (model.isWorking ? nil : chosen) ?? model.moment.phase }

    var body: some View {
        Form {
            Section {
                DayCurve(settings: model.preferences.schedule, now: .now).frame(height: 84)
                Picker("Phase", selection: Binding(get: { phase }, set: { chosen = $0; model.preview($0) })) {
                    ForEach(Phase.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                ToneSliders(tone: Binding(
                    get: { model.preferences.schedule[phase] },
                    set: { edit(phase, $0) }))
                Text(!model.isWorking ? "Turn Lantern on to see each phase on your screen."
                    : model.previewPhase == nil ? "Choose a phase to see it on your screen for a few seconds."
                    : "Previewing \(phase.title). It will reset by itself.").help()
            } header: {
                Text("Colours")
            } footer: {
                Text("For exact colours, turn off Night Shift and True Tone in System Settings.").help()
            }
            Section("Times") {
                TimeField(title: "Wake", minutes: $model.preferences.schedule.wakeTime)
                Toggle("Different time on weekends", isOn: Binding(
                    get: { model.preferences.schedule.weekendWakeTime != nil },
                    set: { model.preferences.schedule.weekendWakeTime = $0 ? model.preferences.schedule.wakeTime + 60 : nil }))
                if model.preferences.schedule.weekendWakeTime != nil {
                    TimeField(title: "Weekend wake", minutes: Binding(
                        get: { model.preferences.schedule.weekendWakeTime ?? 0 },
                        set: { model.preferences.schedule.weekendWakeTime = $0 }))
                }
                sunset
                TimeField(title: "Bedtime", minutes: $model.preferences.schedule.bedtimeStart)
                Picker("Change over", selection: $model.preferences.schedule.fadeSeconds) {
                    Text("20 seconds").tag(20.0)
                    Text("20 minutes").tag(1200.0)
                    Text("1 hour").tag(3600.0)
                }.plainMenu()
            }
            Section("Location") {
                Toggle(isOn: Binding(
                    get: { model.preferences.followsTimeZone },
                    set: {
                        model.preferences.followsTimeZone = $0
                        if $0 { model.preferences.schedule.place = .matching(.current) }
                    })) {
                    Text("Match the Mac’s time zone")
                    Text("Only used to work out sunset. It never leaves this Mac.")
                }
                if model.preferences.followsTimeZone {
                    LabeledContent("City", value: model.preferences.schedule.place.name)
                } else {
                    Picker("City", selection: $model.preferences.schedule.place) {
                        ForEach(places) { Text($0.name).tag($0) }
                    }.plainMenu()
                }
            }
            RestoreRow(model: model, page: .schedule, undo: $undo)
        }
    }

    private var places: [Place] {
        var seen: Set<Place> = [], list = Place.all.map(\.place)
        if !list.contains(model.preferences.schedule.place) { list.insert(model.preferences.schedule.place, at: 0) }
        return list.filter { seen.insert($0).inserted }
    }

    /// Dragging a slider shows the phase being edited.
    private func edit(_ phase: Phase, _ tone: Tone) {
        if model.previewPhase != phase { model.preview(phase) }
        model.preferences.schedule[phase] = tone
    }

    @ViewBuilder private var sunset: some View {
        let start = $model.preferences.schedule.sunsetStart
        Picker(selection: Binding<Int?>(
            get: { if case .sun(let offset) = start.wrappedValue { offset } else { nil } },
            set: { start.wrappedValue = $0.map { .sun(offset: $0) } ?? .clock(18 * 60) })) {
            Text("1 hour before the sun sets").tag(Int?.some(-60))
            Text("30 minutes before the sun sets").tag(Int?.some(-30))
            Text("When the sun sets").tag(Int?.some(0))
            Text("30 minutes after the sun sets").tag(Int?.some(30))
            Text("1 hour after the sun sets").tag(Int?.some(60))
            Divider()
            Text("At a set time").tag(Int?.none)
        } label: {
            Text("Sunset")
            if case .sun = start.wrappedValue, case .normal(_, let set) = SunTimes.on(.now, at: model.preferences.schedule.place, calendar: .current) {
                Text("The sun sets at \(set.formatted(date: .omitted, time: .shortened)) today in \(model.preferences.schedule.place.name).")
            }
        }
        .plainMenu()
        if case .clock(let minutes) = start.wrappedValue {
            TimeField(title: "Sunset time", minutes: Binding(get: { minutes }, set: { start.wrappedValue = .clock($0) }))
        }
    }
}

// MARK: Displays

private struct DisplaysPage: View {
    @Bindable var model: AppModel
    @State private var undo: Undo?

    var body: some View {
        Form {
            ForEach(model.displays) { display in
                let preference = Binding(
                    get: { model.preferences.displays[display.id, default: DisplayPreference()] },
                    set: { model.preferences.displays[display.id] = $0 })
                Section(display.name) {
                    Toggle("Warm this display", isOn: preference.isOn)
                    LabeledContent("Strength") {
                        HStack(spacing: Space.s) {
                            Slider(value: preference.strength, in: DisplayPreference.strengthRange) { Text("Strength") }
                                minimumValueLabel: { Text("Cooler").font(.subheadline).foregroundStyle(Palette.quietText.color) }
                                maximumValueLabel: { Text("Warmer").font(.subheadline).foregroundStyle(Palette.quietText.color) }
                                .labelsHidden()
                            Text(preference.wrappedValue.strength, format: .percent.precision(.fractionLength(0)))
                                .monospacedDigit().foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                        }
                    }
                    .disabled(!preference.wrappedValue.isOn)
                    LabeledContent {
                        Picker("Method", selection: Binding(
                            get: { model.preferences.methods[display.id, default: .colorTable] },
                            set: { model.preferences.methods[display.id] = $0 })) {
                            Text("Standard").tag(DisplayMethod.colorTable)
                            Text("Backup").tag(DisplayMethod.overlay)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    } label: {
                        Text("Method")
                        Text("Choose Backup if the colour doesn’t change. It tints screenshots too.")
                    }
                    LabeledContent("Status", value: status(model.displayStatus[display.id] ?? .off))
                }
            }
            if model.displays.count > 1 { RestoreRow(model: model, page: .displays, undo: $undo) }
        }
    }

    private func status(_ status: DisplayStatus) -> String {
        switch status {
        case .off: "Not tinted now"
        case .working: "Working"
        case .usingOverlay: "Using backup"
        case .notApplied: "macOS did not apply the colour. Try Backup."
        }
    }
}

// MARK: Shortcuts

struct ShortcutsPage: View {
    @Bindable var model: AppModel
    @State private var undo: Undo?

    init(model: AppModel) { self.model = model }

    func recorder(for action: HotAction) -> some View {
        KeyRecorder(action.title, keys: Binding(
            get: { model.preferences.shortcuts[action.rawValue]?.keys },
            set: { model.preferences.shortcuts[action.rawValue] = $0.map { KeyCombo($0) } }),
            problem: ShortcutHub.shared.problem(with: model.preferences.shortcuts[action.rawValue]?.keys, for: .tool(.lantern)),
            userOf: { keys in
                HotAction.allCases.first { $0 != action && model.preferences.shortcuts[$0.rawValue]?.keys == keys }?.title
                    ?? ShortcutHub.shared.otherUser(of: keys, than: .tool(.lantern))
            },
            onRecording: { $0 ? ShortcutHub.shared.pause() : ShortcutHub.shared.resume() })
    }

    var body: some View {
        Form {
            Section {
                ForEach(HotAction.allCases) { action in
                    LabeledContent { recorder(for: action) } label: {
                        Text(action.title)
                        if action == .restore { Text("Also turns Lantern off.") }
                    }
                }
            } footer: {
                Text("These work in every app.").help()
            }
            RestoreRow(model: model, page: .shortcuts, undo: $undo)
        }
    }
}
