import FamilyKit
import MantelCore
import SwiftUI

/// The eight switches, with whatever is in the way underneath. Used in Settings and on first run.
struct ToolRow: View {
    let id: ToolID, switcher: Switcher

    var body: some View {
        let state = switcher.board.state(id)
        VStack(alignment: .leading, spacing: Space.s) {
            Toggle(isOn: Binding(get: { switcher.board.isWanted(id) }, set: { switcher.set(id, on: $0) })) {
                HStack(spacing: 10) {
                    ToolIcon(id: id, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(id.name).fontWeight(.semibold)
                        Text(id.summary).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .toggleStyle(.switch)
            .accessibilityLabel("\(id.name), \(id.summary)")
            if switcher.copying.contains(id) {
                note("Copying your data…", kind: .info) { ProgressView().controlSize(.small) }
            } else {
                switch state {
                case .off, .starting: EmptyView()
                case .on:
                    if let tool = switcher.board.tool(id), let warning = tool.warning {
                        note("\(warning).") { Button("Open \(id.name)") { tool.open() } }
                    }
                    // It works without these, so there is no warning.
                    ForEach(switcher.missing(id), id: \.need) { missing in
                        VStack(alignment: .leading, spacing: Space.s) {
                            Text(missing.text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            AllowButton(need: missing.need, permissions: switcher.permissions)
                        }
                        .padding(.leading, 42)
                    }
                case .needs(let need):
                    note("Needs \(need.name). It starts by itself once allowed.") { AllowButton(need: need, permissions: switcher.permissions) }
                case .separateAppOpen:
                    note("The separate \(id.name) app is open. Only one can run at a time.") {
                        Button("Quit It and Turn On") { switcher.quitSeparateApp(id) }
                    }
                case .hasOldData:
                    note(switcher.copyProblems[id] ?? "Copy what you have in the separate app? After that, the two don’t share changes.",
                         kind: switcher.copyProblems[id] == nil ? .info : .failure) {
                        Button("Start Fresh") { Task { await switcher.startFresh(id) } }
                        Button(switcher.copyProblems[id] == nil ? "Bring It Across" : "Try Again") { Task { await switcher.bringAcross(id) } }
                    }
                case .failed(let reason): note(reason, kind: .failure) { Button("Try Again") { switcher.tryAgain(id) } }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func note(_ text: String, kind: MessageKind = .warning, @ViewBuilder buttons: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: kind.symbol).foregroundStyle(kind.tint.color) }
                .font(.subheadline)
            HStack(spacing: Space.s) { buttons() }
        }
        .padding(.leading, 42)
    }
}

/// Every permission, once, in General.
struct PermissionsSection: View {
    let switcher: Switcher

    var body: some View {
        Section {
            ForEach(Need.allCases, id: \.self) { need in
                let row = switcher.row(need)
                LabeledContent {
                    switch row.state {
                    case .allowed: Label("Allowed", systemImage: "checkmark").foregroundStyle(Palette.success.color)
                    case .notUsed: Text("Not used").foregroundStyle(.secondary)
                    case .needed, .notAsked: AllowButton(need: need, permissions: switcher.permissions)
                    }
                } label: {
                    Text(need.name)
                    Text(row.why)
                    if let waiting = row.waiting { Text(waiting).foregroundStyle(Palette.warning.color) } else if row.state == .notAsked { Text("Not asked yet.") }
                }
            }
        } header: { Text("Permissions") } footer: {
            Text("You allow these once, for Mantel. macOS asks only when a tool you turn on needs one.")
        }
        .task {
            // Not watched all the time: see PermissionCenter.
            while !Task.isCancelled {
                if switcher.permissions.followed.contains(.automation) { await switcher.permissions.check(.automation) }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}
