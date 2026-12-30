import AppKit
import FamilyKit
import MantelCore
import SwiftUI

struct GeneralPane: View {
    @Bindable var preferences: PreferencesStore
    let alerter: SystemAlerter
    let resetWidget: () -> Void

    private var current: Preferences { preferences.current }

    var body: some View {
        SettingsForm(preferences: preferences, restore: { $0.restoreGeneral() }) {
            Section {
                Toggle(isOn: Binding { current.menuBarStyle != .icon } set: { preferences.current.menuBarStyle = $0 ? .iconAndTime : .icon }) {
                    ExplainedLabel("Show time in menu bar", "Beside Mantel’s icon, while the timer runs.")
                }
                if alerter.notificationsAreOff {
                    BlockedLine("Notifications are off, so a sound plays when time is up.", need: .notifications, permissions: alerter.permissions)
                }
            }
            Section("Widget") {
                Picker(selection: $preferences.current.widgetSize) {
                    Text("Off").tag(WidgetSize.off)
                    Text("Small").tag(WidgetSize.small)
                    Text("Medium").tag(WidgetSize.medium)
                    Text("Large").tag(WidgetSize.large)
                } label: {
                    ExplainedLabel("Size", current.widgetSize == .off ? "Choose a size to change the settings below." : nil)
                }
                .plainMenu()
                Group {
                    Toggle("Show controls on hover", isOn: $preferences.current.widgetShowsControlsOnHover)
                    Toggle("Show on all Spaces", isOn: $preferences.current.widgetOnAllSpaces)
                    LabeledContent("Position") {
                        Button("Reset", action: resetWidget).accessibilityLabel("Reset widget position")
                    }
                }
                .disabled(current.widgetSize == .off)
            }
            Section("Sleep") {
                Toggle("Pause when the Mac sleeps", isOn: $preferences.current.pauseOnSleep)
                Toggle(isOn: $preferences.current.resumeOnWake) {
                    ExplainedLabel("Resume when it wakes", current.pauseOnSleep ? nil : "Only if the timer pauses when the Mac sleeps.")
                }
                .disabled(!current.pauseOnSleep)
                Toggle(isOn: $preferences.current.keepAwake) {
                    ExplainedLabel("Keep the Mac awake", "While the timer runs. The display stays on too.")
                }
            }
        }
        .onAppear { alerter.refreshPermission() }
        // The answer may have been changed in System Settings in the meantime.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            alerter.refreshPermission()
        }
    }
}
