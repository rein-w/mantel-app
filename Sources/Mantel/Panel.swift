import AppKit
import FamilyKit
import MantelCore
import Observation
import SwiftUI

/// Where the panel's buttons lead.
struct Destinations {
    var close: () -> Void = {}
    var tools: () -> Void = {}
    /// Where a tool's shortcuts are changed.
    var shortcuts: (ToolID) -> Void = { _ in }
    var settings: () -> Void = {}
    var toolSettings: (ToolID) -> Void = { _ in }
    var about: () -> Void = {}
    var quit: () -> Void = {}
}

@Observable final class PanelModel {
    /// The tool whose controls are showing, or nil for the list.
    private(set) var page: ToolID?
    /// The row the arrow keys are on.
    private(set) var selected: ToolID?
    let switcher: Switcher
    @ObservationIgnored let go: Destinations

    init(switcher: Switcher, go: Destinations) {
        self.switcher = switcher
        self.go = go
    }

    var rows: [ToolID] { ToolID.allCases.filter(switcher.board.isWanted) }
    /// Tools with controls to show, then tools that do one job.
    var groups: [[ToolID]] {
        let live: Set<ToolID> = [.hourglass, .lantern, .oblong, .kettle]
        return [rows.filter(live.contains), rows.filter { !live.contains($0) }].filter { !$0.isEmpty }
    }

    func press(_ id: ToolID) {
        guard switcher.board.state(id) == .on, let tool = switcher.board.tool(id) else {
            // Whatever is in the way is explained and solved there.
            go.close()
            return go.tools()
        }
        if tool.controls != nil { page = id } else {
            // Closed first, so it isn't in Grab's picture or on top of a window.
            go.close()
            tool.open()
        }
    }

    func changeShortcut(of id: ToolID) {
        go.close()
        go.shortcuts(id)
    }

    /// Mantel's settings, or those of the tool that is showing.
    func openSettings() {
        // Read first, because closing goes back to the list.
        let page = page
        go.close()
        if let page { go.toolSettings(page) } else { go.settings() }
    }

    func back() {
        selected = page
        page = nil
    }

    func reset() { page = nil; selected = nil }

    enum Key { case letter(Character), up, down, enter, escape }

    /// True if the key meant something here.
    func handle(_ key: Key) -> Bool {
        if case .escape = key { go.close(); return true }
        // A tool's own controls take every other key.
        guard page == nil, !rows.isEmpty else { return false }
        switch key {
        case .letter(let letter):
            guard let id = rows.first(where: { String($0.letter) == letter.lowercased() }) else { return false }
            press(id)
        case .up, .down:
            let last = rows.count - 1, now = selected.flatMap(rows.firstIndex)
            let next = if case .down = key { now.map { min($0 + 1, last) } ?? 0 } else { now.map { max($0 - 1, 0) } ?? last }
            selected = rows[next]
        case .enter:
            guard let selected else { return false }
            press(selected)
        case .escape: break
        }
        return true
    }
}

struct PanelView: View {
    let model: PanelModel

    var body: some View {
        VStack(spacing: 0) {
            if let id = model.page, let tool = model.switcher.board.tool(id), let controls = tool.controls {
                HStack(spacing: Space.s) {
                    BackButton { model.back() }
                    Text(id.name).font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    GearButton(name: "\(id.name) Settings") { model.openSettings() }
                }
                .padding(.bottom, Space.m)
                controls
            } else {
                list
            }
        }
        .padding(model.page == nil ? Space.s : Space.l)
        .frame(width: Measure.popoverWidth)
        .familyTint()
    }

    @ViewBuilder private var list: some View {
        if model.rows.isEmpty {
            EmptyState("No tools are on.", button: "Choose Tools") { model.go.close(); model.go.tools() }
        } else {
            ForEach(Array(model.groups.enumerated()), id: \.offset) { index, group in
                if index > 0 { Divider().padding(.horizontal, Space.s).padding(.vertical, 6) }
                ForEach(group, id: \.self) { PanelRow(id: $0, model: model) }
            }
        }
        Divider().padding(.horizontal, Space.s).padding(.vertical, 6)
        HStack {
            if !model.rows.isEmpty {
                Button("Choose Tools…") { model.go.close(); model.go.tools() }
                    .buttonStyle(.plain).foregroundStyle(Palette.orangeText.color)
            }
            Spacer()
            GearButton(name: "Settings", alignment: .trailing) { model.openSettings() }
        }
        .padding(.horizontal, Space.s)
        .frame(minHeight: Measure.hitArea)
    }
}

/// Opens settings, without a menu in between.
private struct GearButton: View {
    let name: String
    /// Under a column of buttons it lines up with their edge.
    var alignment = Alignment.center
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "gearshape").foregroundStyle(.secondary)
                .frame(minWidth: Measure.hitArea, minHeight: Measure.hitArea, alignment: alignment)
                .contentShape(.rect)
        }
        .buttonStyle(.plain).keyboardShortcut(",")
        .accessibilityLabel(name).help(name)
    }
}

struct PanelRow: View {
    let id: ToolID, model: PanelModel
    @State private var isOver = false

    private var isOn: Bool { model.switcher.board.state(id) == .on }
    private var tool: (any Tool)? { isOn ? model.switcher.board.tool(id) : nil }

    var body: some View {
        let status = model.switcher.status(id)
        HStack(spacing: Space.s) {
            Button { model.press(id) } label: {
                HStack(spacing: 10) {
                    ToolIcon(id: id, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(id.name).fontWeight(.semibold)
                        HStack(spacing: Space.xs) {
                            if status.isProblem { Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true) }
                            Text(status.text).lineLimit(1).monospacedDigit()
                        }
                        .font(.subheadline)
                        .foregroundStyle(status.isProblem ? Palette.warning.color : tool?.statusIsGood == true ? Palette.success.color : Palette.quietText.color)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(id.name), \(status.text)")
            if case .failed = model.switcher.board.state(id) {
                Button("Try Again") { model.switcher.tryAgain(id) }
            } else if let extra = tool?.extra, let isOn = extra.isOn {
                Toggle("\(extra.title), \(id.name)", isOn: Binding(get: { isOn }, set: { _ in extra.action() })).toggleStyle(.switch).controlSize(.small).labelsHidden()
            } else if let extra = tool?.extra {
                Button(extra.title, action: extra.action).accessibilityLabel("\(extra.title), \(id.name)")
            }
            if tool?.controls != nil {
                Image(systemName: "chevron.forward").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            } else if let keys = tool?.shortcut, tool?.extra == nil {
                ShortcutKey(label: keys.label, name: id.name) { model.changeShortcut(of: id) }
            }
        }
        .padding(.horizontal, Space.s)
        .frame(minHeight: 46)
        .background(isOver || model.selected == id ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: Space.s))
        .onHover { isOver = $0 }
    }
}

/// A tool's shortcut, drawn as a key. Clicking it leads to where it can be changed.
private struct ShortcutKey: View {
    let label: String, name: String, action: () -> Void
    @State private var isOver = false

    var body: some View {
        Button(action: action) {
            Text(label)
                .foregroundStyle(isOver ? .primary : .secondary)
                .padding(.horizontal, Space.s)
                .padding(.vertical, Space.xs)
                .background(.quaternary.opacity(isOver ? 1 : 0.6), in: .rect(cornerRadius: 6))
                .frame(minHeight: Measure.hitArea)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isOver = $0 }
        .help("Change this shortcut")
        .accessibilityLabel("Change \(name)’s shortcut, \(label)")
    }
}
