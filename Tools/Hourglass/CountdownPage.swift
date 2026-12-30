import FamilyKit
import HourglassCore
import SwiftUI

/// The simple timer: type a time, watch it, and answer it once it is done.
struct CountdownPage: View {
    let model: CountdownModel
    /// Goes up when the field should be ready.
    let typingRequests: Int
    /// Both halves are this high in the middle, so the panel doesn't jump between them.
    static let middle: CGFloat = 100

    private var state: Countdown { model.state }
    private var words: CountdownWords { model.words }

    var body: some View {
        if state.isIdle { CountdownStart(model: model, typingRequests: typingRequests) } else {
            Group { if state.isFinished { finished } else { running } }
                .frame(maxWidth: .infinity, minHeight: Self.middle)
            HStack(spacing: Space.s) {
                if state.isFinished {
                    wide("Repeat", action: model.again).neutralButtonStyle()
                    wide("Done", action: model.done).mainButtonStyle().keyboardShortcut(.defaultAction)
                } else {
                    wide("Stop", action: model.stop).neutralButtonStyle()
                    wide("+1 min", action: model.addMinute).neutralButtonStyle().disabled(!model.canAdd)
                        .accessibilityLabel("Add 1 minute")
                    wide(model.mainAction.title, action: model.pressMain).mainButtonStyle().keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.large)
        }
    }

    private func wide(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).lineLimit(1).frame(maxWidth: .infinity) }
    }

    private var running: some View {
        VStack(spacing: Space.xs) {
            Text(model.clockText)
                .font(.system(size: 48, weight: .light)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(state.isPaused ? .secondary : .primary)
                .accessibilityLabel(words.title).accessibilityValue(model.clockText)
            HStack(spacing: Space.xs) {
                if state.isPaused { Image(systemName: "pause.fill").accessibilityHidden(true) }
                let parts = words.under(model.endDate)
                HStack(spacing: 0) {
                    // Only the name gives way.
                    Text(parts.name)
                    Text(parts.end).fixedSize()
                }
                .lineLimit(1)
                .accessibilityElement(children: .ignore).accessibilityLabel(parts.name + parts.end)
            }
            .foregroundStyle(.secondary)
            .help(state.name)
        }
    }

    private var finished: some View {
        VStack(spacing: Space.xs) {
            Image(systemName: "checkmark").font(.system(size: 30, weight: .bold)).foregroundStyle(Palette.success.color).accessibilityHidden(true)
                .padding(.bottom, Space.xs)
            Text(words.done).fontWeight(.semibold).lineLimit(1).truncationMode(.middle).foregroundStyle(Palette.success.color).help(state.name)
            Text(words.ended(model.endDate)).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CountdownStart: View {
    @Bindable var model: CountdownModel
    let typingRequests: Int
    @FocusState private var isTyping: Bool

    var body: some View {
        let entry = model.read(model.typed)
        VStack(spacing: Space.s) {
            TextField("Time", text: $model.typed, prompt: Text("25, 1h 30m or 3pm"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder).controlSize(.large).font(.title3)
                .focused($isTyping)
            // The end moves on while nothing is typed.
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(hint).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8).monospacedDigit()
            }
            HStack(spacing: Space.s) {
                ForEach(model.recent.sorted(), id: \.self) { length in
                    Button(length.lengthText) { model.start(recent: length) }
                        .buttonBorderShape(.capsule).neutralButtonStyle()
                        .help("Start \(length.lengthText)").accessibilityLabel("Start \(length.lengthText)")
                }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, minHeight: CountdownPage.middle)
        .onAppear { isTyping = true }
        .onChange(of: typingRequests) { isTyping = true }
        Button { model.startTyped() } label: { Text("Start").frame(maxWidth: .infinity) }
            .mainButtonStyle().controlSize(.large).keyboardShortcut(.defaultAction)
            .disabled(entry == nil)
    }

    private var hint: String {
        if model.typed.allSatisfy(\.isWhitespace) { return "Add a name if you like: 12 laundry" }
        return model.read(model.typed).map(model.words.understood) ?? "Try 25, 1h 30m or 3pm"
    }
}

extension CountdownModel {
    var mainAction: TimerAction {
        switch state.phase {
        case .paused: ("Resume", "play.fill")
        case .finished: ("Done", "checkmark")
        case .idle, .running: ("Pause", "pause.fill")
        }
    }
}
