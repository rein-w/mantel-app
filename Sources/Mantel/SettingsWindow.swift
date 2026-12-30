import AppKit
import FamilyKit
import MantelCore
import Observation
import SwiftUI

enum Page: Hashable {
    case general, tools, tool(ToolID), shortcuts, about

    static var all: [[Page]] { [[.general, .tools], ToolID.allCases.map(Page.tool), [.shortcuts, .about]] }

    var title: String {
        switch self {
        case .general: "General"
        case .tools: "Tools"
        case .tool(let id): id.name
        case .shortcuts: "Shortcuts"
        case .about: "About"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .tools, .tool: "switch.2"
        case .shortcuts: "keyboard"
        case .about: "info.circle"
        }
    }
}

/// What the settings pages need from the app.
struct SettingsActions {
    var userOf: (ShortcutKeys) -> String? = { _ in nil }
    var recording: (Bool) -> Void = { _ in }
    /// Why Mantel's own shortcut doesn't work.
    var shortcutProblem: () -> String? = { nil }
    var acknowledgements: URL?
    var quit: () -> Void = {}
}

@Observable final class SettingsModel {
    var page: Page = .general { didSet { if page != oldValue { part = 0 } } }
    /// Which part of a tool’s page.
    var part = 0
    let switcher: Switcher
    @ObservationIgnored let actions: SettingsActions
    init(switcher: Switcher, actions: SettingsActions) { self.switcher = switcher; self.actions = actions }

    func showShortcuts(of id: ToolID) {
        page = .tool(id)
        part = switcher.board.tool(id)?.pages.firstIndex { $0.title == "Shortcuts" } ?? 0
    }
}

final class SettingsWindow: NSObject, NSWindowDelegate {
    static let height: CGFloat = 560, sidebar: CGFloat = 180
    let model: SettingsModel
    private(set) var window: NSWindow?

    init(switcher: Switcher, actions: SettingsActions) { model = SettingsModel(switcher: switcher, actions: actions) }

    /// Opens a page, or the last one.
    func show(_ page: Page? = nil) {
        prepare(page)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// Opens the page where a tool's shortcuts are changed.
    func showShortcuts(of id: ToolID) {
        prepareShortcuts(of: id)
        show()
    }

    func prepareShortcuts(of id: ToolID) {
        model.showShortcuts(of: id)
        prepare(nil)
    }

    func prepare(_ page: Page?) {
        if let page { model.page = page }
        if window == nil {
            let new = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            new.styleMask = [.titled, .closable]
            new.isReleasedWhenClosed = false
            new.delegate = self
            new.center()
            window = new
            model.switcher.permissions.shown(true, in: self)
        }
        window?.title = model.page.title
    }

    func windowDidResignKey(_ notification: Notification) { model.actions.recording(false) }

    func windowWillClose(_ notification: Notification) {
        model.actions.recording(false)
        model.switcher.permissions.shown(false, in: self)
        window?.contentViewController = nil
        window = nil
    }
}

struct SettingsView: View {
    @Bindable var model: SettingsModel

    var body: some View {
        HStack(spacing: 0) {
            List(selection: Binding(get: { model.page }, set: { if let page = $0 { model.page = page } })) {
                ForEach(Array(Page.all.enumerated()), id: \.offset) { _, group in
                    Section {
                        ForEach(group, id: \.self) { page in
                            Label { Text(page.title) } icon: {
                                if case .tool(let id) = page { ToolIcon(id: id, size: 20) } else { Image(systemName: page.symbol) }
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .frame(width: SettingsWindow.sidebar)
            Divider()
            PageView(model: model).frame(width: Measure.settingsWidth, height: SettingsWindow.height, alignment: .top).id(model.page)
        }
        .frame(height: SettingsWindow.height)
        .familyTint()
        .navigationTitle(model.page.title)
    }
}

struct PageView: View {
    @Bindable var model: SettingsModel
    private var part: Int { model.part }
    private var switcher: Switcher { model.switcher }

    var body: some View {
        switch model.page {
        case .general: Form { general }.formStyle(.grouped)
        case .tools:
            Form {
                Section { ForEach(ToolID.allCases, id: \.self) { ToolRow(id: $0, switcher: switcher) } }
                footer: { Text("A tool that’s off does nothing in the background. Its data stays.") }
            }.formStyle(.grouped)
        case .tool(let id): tool(id)
        case .shortcuts: Form { shortcuts }.formStyle(.grouped)
        case .about: AboutPage(name: "Mantel", credits: "Eight small tools in one place.", acknowledgements: model.actions.acknowledgements)
        }
    }

    @ViewBuilder private var general: some View {
        Section {
            LoginRow()
            Toggle(isOn: Binding(get: { switcher.settings.current.showsMenuBarIcon }, set: { switcher.settings.current.showsMenuBarIcon = $0 })) {
                Text("Show in menu bar")
                Text("If it’s off, open Mantel again from Applications to see Settings.")
            }
        } footer: {
            if let problem = switcher.settings.problem { Text("Couldn’t save your last change. \(problem)").foregroundStyle(Palette.danger.color) }
        }
        PermissionsSection(switcher: switcher)
        Section {
            LabeledContent {
                Button("Quit") { model.actions.quit() }.accessibilityLabel("Quit Mantel")
            } label: {
                Text("Quit Mantel")
                Text("Its tools stop too.")
            }
        }
    }

    @ViewBuilder private func tool(_ id: ToolID) -> some View {
        let pages = switcher.board.tool(id)?.pages ?? []
        VStack(spacing: 0) {
            if pages.count > 1 {
                Picker("Part of \(id.name)’s settings", selection: $model.part) {
                    ForEach(pages.indices, id: \.self) { Text(pages[$0].title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().padding([.horizontal, .top], 20)
            }
            if !pages.isEmpty {
                HStack {
                    Text("Use \(id.name)")
                    Spacer()
                    Toggle("Use \(id.name)", isOn: Binding(get: { switcher.board.isWanted(id) }, set: { switcher.set(id, on: $0) }))
                        .toggleStyle(.switch).labelsHidden()
                }
                .padding(.horizontal, 30).padding(.top, 14)
            }
            if pages.indices.contains(part) {
                pages[part].content().formStyle(.grouped)
            } else {
                Form { ToolRow(id: id, switcher: switcher) }.formStyle(.grouped)
            }
        }
    }

    @ViewBuilder private var shortcuts: some View {
        Section {
            LabeledContent("Open Mantel") {
                KeyRecorder("Open Mantel", keys: Binding(get: { switcher.settings.current.panelShortcut }, set: { switcher.settings.current.panelShortcut = $0 }),
                            problem: model.actions.shortcutProblem(), userOf: model.actions.userOf, onRecording: model.actions.recording)
            }
        } footer: { Text("Then press a tool’s first letter, or use the arrow keys and Return.") }
        Section {
            ForEach(ToolID.allCases, id: \.self) { id in
                let tool = switcher.board.tool(id), main = tool?.mainShortcut
                LabeledContent {
                    if let main { main.recorder() } else {
                        Text(tool?.shortcutSummary ?? (switcher.board.isWanted(id) ? (id == .satchel ? "In its own settings" : "None") : "Off"))
                        // Kettle has none to change.
                        if id != .kettle {
                            Button("Change…") { if let open = tool?.openOwnSettings { open() } else { model.showShortcuts(of: id) } }
                                .accessibilityLabel("Change \(id.name)’s shortcuts")
                        }
                    }
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(id.name)
                            if let main { Text(main.title).font(.subheadline).foregroundStyle(.secondary) }
                        }
                    } icon: { ToolIcon(id: id, size: 20) }
                }
            }
        } footer: { Text("A tool’s other shortcuts are on its own page.") }
    }
}
