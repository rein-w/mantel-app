import FamilyKit
import MantelCore
import SwiftUI

struct ShortcutsPane: View {
    let preferences: PreferencesStore
    let hotKeys: HotKeyCenter

    var body: some View {
        SettingsForm(preferences: preferences, restore: { $0.restoreShortcuts() }) {
            Section {
                ForEach(HotKeyAction.allCases, id: \.self) { action in
                    LabeledContent(action.title) { recorder(for: action) }
                }
            } footer: {
                Text("These work in every app.")
            }
        }
    }

    func recorder(for action: HotKeyAction) -> some View {
        KeyRecorder(
            action.title, keys: keys(for: action),
            problem: ShortcutHub.shared.problem(with: keys(for: action).wrappedValue, for: .tool(.hourglass))
                ?? (hotKeys.refused.contains(action) ? KeyRecorder.takenByAnotherApp : nil),
            userOf: { preferences.current.user(of: KeyCombo($0), besides: action)?.title ?? ShortcutHub.shared.otherUser(of: $0, than: .tool(.hourglass)) }
        ) { $0 ? ShortcutHub.shared.pause() : ShortcutHub.shared.resume() }
    }

    private func keys(for action: HotKeyAction) -> Binding<ShortcutKeys?> {
        Binding { preferences.current.hotKeys[action.rawValue]?.keys }
            set: { preferences.current.setHotKey($0.map(KeyCombo.init), for: action) }
    }
}

extension HotKeyAction {
    var title: String {
        switch self {
        case .toggle: "Start or pause"
        case .stop: "Stop"
        case .skip: "Skip"
        case .restart: "Restart"
        case .finish: "Finish"
        case .toggleWidget: "Show or hide the widget"
        case .newTimer: "New timer"
        }
    }
}
