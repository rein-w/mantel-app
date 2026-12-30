import AppKit
import FamilyKit
import MantelCore
import Observation
import OblongCore
import SwiftUI

/// Oblong inside Mantel.
@Observable public final class OblongTool: Tool {
    public let id = ToolID.oblong
    @ObservationIgnored public var onFailure: (String) -> Void = { _ in }
    @ObservationIgnored let host: ToolHost
    private(set) var app: AppController?
    /// The app a position will be applied to: the last one in front that isn't Mantel.
    private(set) var target: NSRunningApplication?
    @ObservationIgnored private var watching: (any NSObjectProtocol)?

    public init(host: ToolHost) { self.host = host }

    public func start() async throws {
        guard app == nil else { return }
        let store = SettingsStore(file: host.folder.appending(path: "settings.json"))
        // Snapping listens to the mouse everywhere.
        if host.isPretend { store.settings.snapsByDragging = false }
        let app = host.isPretend ? AppController(store: store, isGranted: { true }) : AppController(store: store, isGranted: { [permissions = host.permissions] in permissions.isGranted(.accessibility) },
                                                     askForAccess: { [permissions = host.permissions] in Task { await permissions.request(.accessibility) } })
        watching = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.noticeFrontApp() }
        }
        noticeFrontApp()
        self.app = app
        app.start()
    }

    public func stop() async {
        watching.map(NSWorkspace.shared.notificationCenter.removeObserver)
        watching = nil
        app?.stop()
        app = nil
    }

    private func noticeFrontApp() {
        guard let front = NSWorkspace.shared.frontmostApplication, front != .current else { return }
        target = front
    }

    // MARK: In the panel

    public var status: String { target?.localizedName.map { "Move the \($0) window" } ?? "Move the window in front" }
    public var shortcut: ShortcutKeys? { app?.store.settings.shortcuts[.leftHalf]?.keys }
    /// It has one for each position, and none stands for it.
    public var shortcutSummary: String? {
        app.map { let count = $0.store.settings.shortcuts.count; return count == 0 ? "None" : count == 1 ? "1 shortcut" : "\(count) shortcuts" }
    }
    public var controls: AnyView? { app.map { AnyView(PositionsView(tool: self, app: $0)) } }

    /// The panel goes first: the window to move belongs to the app that was in front before it.
    func perform(_ action: Action) {
        Task {
            await host.leavePanel()
            // One of Mantel's own windows may have been in front, but the panel named this app.
            if NSWorkspace.shared.frontmostApplication == .current, let target, !target.isTerminated {
                NSApp.yieldActivation(to: target)
                target.activate(from: .current)
                for _ in 0..<100 where NSWorkspace.shared.frontmostApplication == .current { try? await Task.sleep(for: .milliseconds(10)) }
            }
            guard NSWorkspace.shared.frontmostApplication != .current else { return }
            app?.perform(action)
        }
    }

    public var pages: [ToolPage] {
        guard let app else { return [] }
        return [ToolPage("Windows") { WindowsView(app: app) }, ToolPage("Shortcuts") { ShortcutsView(app: app) }]
    }
}

/// Pictures of the positions. Pointing at one, or reaching it with Tab, names it and its shortcut.
struct PositionsView: View {
    let tool: OblongTool, app: AppController
    @State private var pointed: Action?
    @FocusState private var focused: Action?

    private static let rows: [Action.Group] = [.halves, .corners, .thirds, .sizing, .displays]
    private var settings: Settings { app.store.settings }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                if let action = pointed ?? focused {
                    Text(action.name)
                    Spacer()
                    Text(settings.shortcuts[action]?.keys.label ?? "")
                } else { Text(tool.status) }
            }
            .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            .accessibilityHidden(true)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.xs), count: 7), alignment: .leading, spacing: Space.xs) {
                ForEach(Self.rows, id: \.self) { group in
                    // Displays only matter with more than one.
                    if group != .displays || NSScreen.screens.count > 1 {
                        Section { ForEach(group.actions) { button($0) } }
                    }
                }
            }
            HStack(spacing: Space.s) {
                Menu("More Positions") {
                    ForEach([Action.Group.edges, .fourths, .sixths], id: \.self) { group in
                        Menu(group.rawValue) { ForEach(group.actions) { action in Button(action.name) { tool.perform(action) } } }
                    }
                }
                .plainMenu().fixedSize()
                Spacer()
                if settings.showsTodo {
                    Menu { options } label: {
                        Image(systemName: "ellipsis").frame(width: Measure.hitArea, height: Measure.hitArea).contentShape(.rect)
                    }
                    .menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).tint(Palette.quietText.color).fixedSize()
                    .accessibilityLabel("More").help("Show More")
                } else {
                    // One choice needs no menu.
                    ignore.toggleStyle(.checkbox).lineLimit(1).truncationMode(.tail)
                        .help("Oblong’s shortcuts and snapping leave this app alone")
                }
            }
        }
    }

    private func button(_ action: Action) -> some View {
        Button { tool.perform(action) } label: {
            Image(nsImage: action.icon).frame(maxWidth: .infinity, minHeight: Measure.hitArea).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(pointed == action || focused == action ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.quaternary.opacity(0.4)), in: .rect(cornerRadius: Corner.small))
        .focused($focused, equals: action)
        .onHover { pointed = $0 ? action : pointed == action ? nil : pointed }
        .accessibilityLabel(action.name)
        .accessibilityHint(settings.shortcuts[action].map { "Shortcut \($0.keys.label)" } ?? "")
    }

    /// What Oblong's own menu had besides positions.
    @ViewBuilder private var options: some View {
        @Bindable var store = app.store
        let name = tool.target?.localizedName, id = tool.target?.bundleIdentifier
        Toggle("Todo Mode", isOn: $store.settings.todoEnabled).disabled(settings.todoApp == nil)
        if let name, let id { Toggle("Use \(name) as Todo App", isOn: Binding { settings.todoApp == id } set: { _ in store.settings.todoApp = id }) }
        Button("Reflow Todo") { app.reflowTodo() }.disabled(settings.activeTodoApp == nil)
        Divider()
        ignore
    }

    @ViewBuilder private var ignore: some View {
        let store = app.store
        if let id = tool.target?.bundleIdentifier {
            Toggle("Ignore this app", isOn: Binding { settings.ignoredApps.contains(id) } set: { on in
                if on { store.settings.ignoredApps.insert(id) } else { store.settings.ignoredApps.remove(id) }
            })
        }
    }
}
