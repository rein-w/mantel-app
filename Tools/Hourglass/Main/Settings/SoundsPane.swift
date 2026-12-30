import FamilyKit
import SwiftUI

struct SoundsPane: View {
    @Bindable var preferences: PreferencesStore
    let sounds: SoundPlayer

    private var current: Preferences { preferences.current }

    private func playAlert() { sounds.play(current.alertSound, volume: current.alertVolume) }
    private func playTick() { sounds.preview(current.tickSound, volume: current.tickVolume) }

    var body: some View {
        SettingsForm(preferences: preferences, restore: { $0.restoreSounds() }) {
            Section("Alert") {
                // Heard as it is chosen.
                Picker("Sound", selection: Binding { current.alertSound } set: { preferences.current.alertSound = $0; playAlert() }) {
                    ForEach(AlertSound.allCases, id: \.self) { Text($0.title) }
                }
                .plainMenu()
                VolumeSlider(
                    volume: $preferences.current.alertVolume,
                    help: current.alertSound == .system ? "Set in System Settings, under Sound." : nil
                )
                .disabled(current.alertSound == .system)
                LabeledContent("Preview") {
                    Button("Play", action: playAlert)
                        .accessibilityLabel("Play the alert")
                }
            }
            Section("Ticking") {
                Toggle(isOn: $preferences.current.ticks) {
                    ExplainedLabel("Tick while the timer runs", current.ticks ? nil : "Turn this on to change the settings below.")
                }
                Group {
                    Picker("Sound", selection: Binding { current.tickSound } set: { preferences.current.tickSound = $0; playTick() }) {
                        ForEach(TickSound.allCases, id: \.self) { Text($0.title) }
                    }
                    .plainMenu()
                    VolumeSlider(volume: $preferences.current.tickVolume)
                    Toggle("Mute during breaks", isOn: $preferences.current.muteTicksInBreaks)
                    LabeledContent("Preview") {
                        Button("Play", action: playTick)
                            .accessibilityLabel("Play the ticking")
                    }
                }
                .disabled(!current.ticks)
            }
        }
    }
}

private struct VolumeSlider: View {
    @Binding var volume: Double
    var help: String?

    var body: some View {
        LabeledContent {
            HStack(spacing: Space.s) {
                // Whole steps of 5%, as every change is saved. The slider's own `step` would draw tick marks.
                Slider(value: Binding { volume } set: { volume = ($0 * 20).rounded() / 20 }, in: 0...1) { Text("Volume") }
                    .labelsHidden()
                    .frame(width: 160)
                Text(volume, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .frame(width: 40, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        } label: {
            ExplainedLabel("Volume", help)
        }
    }
}

private extension AlertSound {
    var title: String {
        switch self {
        case .system: "System sound"
        case .bell: "Bell"
        case .chime: "Chime"
        case .marimba: "Marimba"
        case .glass: "Glass"
        case .strings: "Strings"
        }
    }
}

private extension TickSound {
    var title: String {
        switch self {
        case .clock: "Clock"
        case .soft: "Soft"
        case .wood: "Wood"
        case .click: "Click"
        }
    }
}
