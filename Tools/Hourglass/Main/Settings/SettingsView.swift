import FamilyKit
import SwiftUI

/// A settings page: a notice if saving failed, the settings, then Restore Defaults for this page only.
struct SettingsForm<Content: View>: View {
    @Bindable var preferences: PreferencesStore
    let restore: (inout Preferences) -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Form {
            if preferences.saveFailed {
                NoticeBar("Couldn’t save your settings", detail: "Changes will be lost when you quit.", kind: .failure) {
                    Button("Try Again") { preferences.save() }
                }
            }
            content
            RestoreDefaultsRow($preferences.current, defaults: defaults)
        }
    }

    private var defaults: Preferences {
        var new = preferences.current
        restore(&new)
        return new
    }
}

/// A row title with a line of explanation below it.
struct ExplainedLabel: View {
    let title: String
    let explanation: String?

    init(_ title: String, _ explanation: String?) {
        self.title = title
        self.explanation = explanation
    }

    var body: some View {
        Text(title)
        if let explanation { Text(explanation) }
    }
}
