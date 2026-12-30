import AppKit
import FamilyKit
import SwiftUI

/// What is typed in a number field, kept apart from the last good number until the person has finished typing.
struct NumberEntry: Equatable {
    let range: ClosedRange<Int>
    /// The last good number.
    private(set) var value: Int
    var text: String

    init(_ value: Int, in range: ClosedRange<Int>) {
        self.range = range
        self.value = min(max(value, range.lowerBound), range.upperBound)
        text = String(self.value)
    }

    /// The typed number, or nil if it is not a whole number in the range.
    private var typed: Int? {
        let digits = text.trimmingCharacters(in: .whitespacesAndNewlines).map(\.wholeNumberValue)
        guard !digits.isEmpty else { return nil }
        var number = 0
        for digit in digits {
            guard let digit, digit < 10 else { return nil }
            number = number * 10 + digit
            // Stop here, so that a very long number cannot overflow.
            if number > range.upperBound { return nil }
        }
        return number >= range.lowerBound ? number : nil
    }

    /// Accepts what was typed, or puts the last good number back.
    mutating func commit() { set(typed ?? value) }

    /// Puts the last good number back.
    mutating func cancel() { text = String(value) }

    func canStep(by amount: Int) -> Bool { range.contains((typed ?? value) + amount) }

    mutating func step(by amount: Int) {
        if canStep(by: amount) { set((typed ?? value) + amount) }
    }

    private mutating func set(_ number: Int) {
        value = number
        text = String(number)
    }
}

/// A form row for a number. Typing applies on Return or on leaving the field or window, Esc puts the old number back,
/// and the arrows apply at once.
struct NumberField: View {
    let title: String
    let unit: String
    let help: String?
    let range: ClosedRange<Int>
    @Binding var number: Int
    @State private var entry: NumberEntry
    @FocusState private var isFocused: Bool

    init(_ title: String, _ number: Binding<Int>, unit: String, in range: ClosedRange<Int>, help: String? = nil) {
        self.title = title
        self.unit = unit
        self.help = help
        self.range = range
        _number = number
        _entry = State(initialValue: NumberEntry(number.wrappedValue, in: range))
    }

    var body: some View {
        LabeledContent {
            HStack(spacing: Space.s) {
                TextField(title, text: $entry.text)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 80)
                    .focused($isFocused)
                    .onSubmit(commit)
                    .onExitCommand { entry.cancel() }
                    .accessibilityLabel("\(title), \(unit)")
                Stepper(
                    title, onIncrement: entry.canStep(by: 1) ? { step(by: 1) } : nil,
                    onDecrement: entry.canStep(by: -1) ? { step(by: -1) } : nil
                )
                .labelsHidden()
                .accessibilityValue("\(entry.value) \(unit)")
                // One width, so the fields of a group line up.
                Text(unit).foregroundStyle(.secondary).frame(width: 56, alignment: .leading).accessibilityHidden(true)
            }
        } label: {
            Text(title)
            if let help { Text(help) }
        }
        .onChange(of: isFocused) { if !isFocused { commit() } }
        .onChange(of: number) { if number != entry.value { entry = NumberEntry(number, in: range) } }
        .onDisappear(perform: commit)
        // The field keeps the focus when its window closes or another one, such as the popover, comes forward.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in commit() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in commit() }
    }

    private func commit() {
        entry.commit()
        apply()
    }

    private func step(by amount: Int) {
        entry.step(by: amount)
        apply()
    }

    private func apply() {
        if number != entry.value { number = entry.value }
    }
}
