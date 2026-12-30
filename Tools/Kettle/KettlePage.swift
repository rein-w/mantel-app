import FamilyKit
import SwiftUI

/// No end time or a set one, and what it is doing now.
struct KettlePage: View {
    @Bindable var kettle: Kettle
    @State private var sleepIsOff = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if kettle.isOn { running } else { choices }
            Divider()
            Toggle(isOn: $kettle.keepsScreen) {
                Text("Keep the screen on")
                Text("If off, the screen can turn off and lock.").font(.subheadline).foregroundStyle(.secondary)
            }
            .toggleStyle(SwitchAtTheEnd())
            if sleepIsOff {
                line("Another app has turned sleep off, so this Mac won’t sleep by itself.", symbol: "info.circle", colour: Palette.quietText.color)
            }
        }
        // Looked at when it opens, starts and stops.
        .onAppear { sleepIsOff = kettle.sleepIsOff }
        .onChange(of: kettle.isOn) { sleepIsOff = kettle.sleepIsOff }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if let note = kettle.note { line(KettleWords.short(note), symbol: "exclamationmark.triangle.fill", colour: Palette.warning.color) }
            Text(KettleWords.job)
            Button { kettle.start(nil) } label: { Text("No end time").frame(maxWidth: .infinity) }
                .mainButtonStyle().controlSize(.large).keyboardShortcut(.defaultAction)
            times
        }
    }

    private var times: some View {
        HStack(spacing: Space.s) {
            ForEach(Kettle.lengths, id: \.self) { minutes in
                Button { kettle.start(minutes) } label: { Text(KettleWords.length(minutes)).lineLimit(1).frame(maxWidth: .infinity) }
                    .neutralButtonStyle().buttonBorderShape(.capsule).controlSize(.large)
                    .accessibilityLabel(KettleWords.spokenLength(minutes))
            }
        }
    }

    @ViewBuilder private var running: some View { if let end = kettle.end { counting(to: end) } else { endless } }

    private var endless: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(spacing: Space.xs) {
                Text("No end time").font(.system(size: 28, weight: .light))
                Text(kettle.hasBattery ? "Awake until you turn it off.\nOn battery, it stops at \(Kettle.lowBattery)%." : KettleWords.endless)
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            stop
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Or stop after")
                times
            }
        }
    }

    private var stop: some View {
        Button(action: kettle.stop) { Text("Stop").frame(maxWidth: .infinity) }
            .mainButtonStyle().controlSize(.large).keyboardShortcut(.defaultAction)
    }

    private func counting(to end: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(spacing: Space.m) {
                VStack(spacing: Space.xs) {
                    Text(KettleWords.left(kettle.left))
                        .font(.system(size: 48, weight: .light)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        .accessibilityLabel("Time left").accessibilityValue(KettleWords.left(kettle.left))
                    Text(KettleWords(date: kettle.date).until(end)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                HStack(spacing: Space.s) {
                    Button { kettle.start(nil) } label: { Text("No end time").frame(maxWidth: .infinity) }
                    Button(action: kettle.addHalfHour) { Text("+30 min").frame(maxWidth: .infinity) }
                        .disabled(!kettle.canAdd).accessibilityLabel("Add 30 minutes")
                }
                .neutralButtonStyle().controlSize(.large)
                stop
            }
        }
    }

    private func line(_ text: String, symbol: String, colour: Color) -> some View {
        Label(text, systemImage: symbol).font(.subheadline).foregroundStyle(colour).fixedSize(horizontal: false, vertical: true)
    }
}

/// The words at the left and the switch at the right, as in Settings.
private struct SwitchAtTheEnd: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Space.s) {
            VStack(alignment: .leading, spacing: 1) { configuration.label }.accessibilityHidden(true)
            Spacer(minLength: 0)
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch).controlSize(.small).labelsHidden()
        }
    }
}

/// Nothing to set: what is chosen often is on Kettle's page in the list.
struct KettleSettings: View {
    var body: some View {
        Form {
            Section {
                LabeledContent("Stays on", value: "Until you turn it off, or for a set time")
                LabeledContent("On battery", value: "Stops at \(Kettle.lowBattery)%")
                LabeledContent("When Mantel quits", value: "Stops, and stays off")
                LabeledContent("With the lid closed", value: "The Mac sleeps as usual")
            } footer: {
                Text("Switch it on from Mantel in the menu bar. A small kettle shows there while it’s on.")
            }
        }
    }
}
