import HourglassCore
import SwiftUI

struct TimerPane: View {
    @Bindable var preferences: PreferencesStore

    private var breaks: BreakMode { preferences.current.breaks }

    var body: some View {
        SettingsForm(preferences: preferences, restore: { $0.restoreTimer() }) {
            Section {
                NumberField("Session", $preferences.current.sessionMinutes, unit: "minutes", in: Preferences.minutesRange)
                NumberField(
                    "Short break", $preferences.current.shortBreakMinutes, unit: "minutes", in: Preferences.minutesRange,
                    help: breaks == .none ? "Breaks are off." : nil
                )
                .disabled(breaks == .none)
                NumberField(
                    "Long break", $preferences.current.longBreakMinutes, unit: "minutes", in: Preferences.minutesRange,
                    help: noLongBreaks
                )
                .disabled(breaks != .shortAndLong)
            } header: {
                Text("Length")
            } footer: {
                Text("From \(Preferences.minutesRange.lowerBound) to \(Preferences.minutesRange.upperBound) minutes. A period under way keeps its length.")
            }
            Section {
                Picker("Breaks", selection: $preferences.current.breaks) {
                    Text("Short and long").tag(BreakMode.shortAndLong)
                    Text("Short only").tag(BreakMode.shortOnly)
                    Text("None").tag(BreakMode.none)
                }
                .plainMenu()
                NumberField(
                    "Long break after", $preferences.current.sessionsPerCycle, unit: "sessions", in: Preferences.cycleRange,
                    help: noLongBreaks ?? "From \(Preferences.cycleRange.lowerBound) to \(Preferences.cycleRange.upperBound) sessions."
                )
                .disabled(breaks != .shortAndLong)
            }
            Section {
                Toggle("Start sessions automatically", isOn: $preferences.current.autoStartSessions)
                Toggle(isOn: $preferences.current.autoStartBreaks) {
                    ExplainedLabel("Start breaks automatically", breaks == .none ? "Breaks are off." : nil)
                }
                .disabled(breaks == .none)
                Toggle(isOn: $preferences.current.manualFinish) {
                    ExplainedLabel("Finish periods manually", "The timer counts past zero until you press Finish.")
                }
                Toggle(isOn: $preferences.current.resetAfterInactivity) {
                    ExplainedLabel("Reset the cycle when idle", "After 30 minutes without a session.")
                }
            }
        }
    }

    /// Why the long break settings are dimmed, or nil if they are not.
    private var noLongBreaks: String? { breaks == .shortAndLong ? nil : "Long breaks are off." }
}
