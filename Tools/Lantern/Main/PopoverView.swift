import FamilyKit
import LanternCore
import MantelCore
import SwiftUI

/// The panel under the menu bar icon.
struct PopoverView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            header
            notice
            DayCurve(settings: model.preferences.schedule, now: model.dayPreviewDate ?? .now)
                .frame(height: 96)
                .opacity(model.isWorking ? 1 : 0.4)
            VStack(spacing: Space.s) {
                ToneSliders(tone: Binding(get: { model.current }, set: { model.adjust($0) }))
                if model.adjustment != nil {
                    HStack {
                        Text("Changed until \(model.moment.next.phase == .day ? "you wake" : model.moment.next.phase.title.lowercased())")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        Button("Reset") { model.clearAdjustment() }.controlSize(.small)
                    }
                }
            }
            .disabled(!model.isWorking)
            if let app = model.frontApp { rule(for: app.bundleID, name: app.name) }
            VStack(spacing: Space.xs) {
                buttons
                longPause
            }
        }
        .task { await model.checkPermissions() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: Space.s) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(verbatim: "\(model.shown.kelvinText) · \(model.shown.name)")
                    .font(.title2.weight(.semibold)).monospacedDigit()
                Text(model.statusText).font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Toggle("Warm the screen", isOn: Binding { model.preferences.isOn } set: { model.setOn($0) })
                .toggleStyle(.switch).labelsHidden()
        }
    }

    /// One at a time, the most pressing first.
    @ViewBuilder private var notice: some View {
        if let problem = model.saveProblem {
            NoticeBar("Couldn’t save your settings", detail: problem, kind: .failure) {
                Button("Try Again") { model.save() }
            }
        } else if model.isBlocked(.automation) {
            NoticeBar("Automation is off", detail: "Lantern can’t switch dark mode until it’s on.", kind: .warning) {
                AllowButton(need: .automation, permissions: model.permissions)
            }
        } else if model.isBlocked(.notifications) {
            NoticeBar("Notifications are off", detail: "Lantern can’t remind you at bedtime until they’re on.", kind: .warning) {
                AllowButton(need: .notifications, permissions: model.permissions)
            }
        }
    }

    private func rule(for bundleID: String, name: String) -> some View {
        HStack(spacing: Space.s) {
            Text(name).lineLimit(1).truncationMode(.tail).help(name)
            Spacer(minLength: 0)
            Picker("While \(name) is in front", selection: Binding(
                get: { model.rule(for: bundleID) }, set: { model.setRule($0, bundleID: bundleID, name: name) })) {
                Text("Normal").tag(AppRule.Effect?.none)
                Text("Gentler").tag(AppRule.Effect?.some(.gentler))
                Text("Off").tag(AppRule.Effect?.some(.off))
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("What Lantern does while \(name) is in front")
        }
    }

    /// Two equal halves. The orange one is whatever gets the person on from here.
    private var buttons: some View {
        HStack(spacing: Space.s) {
            Button { model.toggleDayPreview() } label: { half(model.dayPreviewDate == nil ? "Preview Day" : "Stop") }
                .disabled(!model.isWorking)
            if !model.preferences.isOn { main("Turn On") { model.setOn(true) } }
            else if model.pause != nil { main("Resume") { model.resume() } }
            else { main("Pause 1 Hour", returnKey: false) { model.pause(minutes: 60) } }
        }
        .controlSize(.large)
    }

    /// The second choice, for a whole evening.
    @ViewBuilder private var longPause: some View {
        if model.preferences.isOn, model.pause == nil {
            Button("Pause until I wake") { model.pauseUntilWake() }
                .buttonStyle(.plain).foregroundStyle(Palette.orangeText.color)
                .frame(minHeight: Measure.hitArea)
                .frame(maxWidth: .infinity)
        }
    }

    /// Return never pauses, so opening the page with it twice does no harm.
    private func main(_ title: String, returnKey: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) { half(title) }.mainButtonStyle().keyboardShortcut(returnKey ? .defaultAction : nil)
    }
}

private func half(_ title: String) -> some View { Text(title).frame(maxWidth: .infinity) }

/// Warmth and dimming. Warmth moves in even-looking steps, warmest on the right.
struct ToneSliders: View {
    @Binding var tone: Tone

    private var warmth: Binding<Double> {
        Binding(get: { 1e6 / tone.kelvin }, set: { tone.kelvin = ($0 < 155 ? 6500 : (1e6 / $0 / 50).rounded() * 50) })
    }
    private var dimming: Binding<Double> {
        Binding(get: { 1 - tone.brightness }, set: { tone.brightness = 1 - ($0 * 100).rounded() / 100 })
    }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: Space.s, verticalSpacing: Space.s) {
            GridRow {
                Text("Warmth")
                Slider(value: warmth, in: (1e6 / 6500)...1000) { Text("Warmth") }.labelsHidden()
                    .accessibilityValue("\(Int(tone.kelvin)) kelvin, \(tone.name)")
                Text(verbatim: tone.kelvinText).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
            }
            GridRow {
                Text("Dimming")
                Slider(value: dimming, in: 0...0.85) { Text("Dimming") }.labelsHidden()
                    .accessibilityValue(tone.dimmingText)
                Text(verbatim: tone.dimmingText).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
            }
        }
    }
}

extension Tone {
    var dimmingText: String { "\(Int(((1 - brightness) * 100).rounded()))%" }

    var color: Color {
        let g = gains
        return Color(.displayP3, red: g.red, green: g.green, blue: g.blue)
    }
}
