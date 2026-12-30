import AppKit
import SwiftUI

/// Shows a shortcut and records a new one when clicked. The one recorder for every app.
public struct KeyRecorder: View {
    let name: String
    @Binding var keys: ShortcutKeys?
    let standard: ShortcutKeys?, allowsAny: Bool, canClear: Bool, problem: String?
    let userOf: (ShortcutKeys) -> String?
    let onRecording: (Bool) -> Void

    @State private var session = RecordingSession()
    @State private var refusal: String?
    @State private var isPointerOver = false
    @Environment(\.isEnabled) private var isEnabled

    /// The `problem` when macOS refuses a shortcut.
    public static let takenByAnotherApp = "Another app is using this shortcut."

    /// - Parameters:
    ///   - standard: the app's own default. It can always be recorded, even without Control or Command.
    ///   - problem: something wrong with the shortcut that is set, such as another app using it.
    ///   - userOf: the name of whatever in this app already uses a shortcut.
    ///   - onRecording: turn the app's own shortcuts off while true, or they fire instead of being recorded.
    public init(_ name: String, keys: Binding<ShortcutKeys?>, standard: ShortcutKeys? = nil, allowsAny: Bool = false, canClear: Bool = true, problem: String? = nil,
                userOf: @escaping (ShortcutKeys) -> String? = { _ in nil }, onRecording: @escaping (Bool) -> Void) {
        self.name = name
        _keys = keys
        self.standard = standard
        self.allowsAny = allowsAny
        self.canClear = canClear
        self.problem = problem
        self.userOf = userOf
        self.onRecording = onRecording
    }

    public var body: some View {
        VStack(alignment: .trailing, spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                Button { session.isRecording ? session.stop() : start() } label: {
                    Text(session.isRecording ? "Type shortcut…" : keys?.label ?? "Record Shortcut")
                        .foregroundStyle(session.isRecording || keys == nil ? .secondary : .primary)
                        .frame(maxWidth: .infinity)
                }
                .overlay {
                    if session.isRecording { RoundedRectangle(cornerRadius: Corner.small).strokeBorder(Palette.highlight.color, lineWidth: 2) }
                }
                .onHover { isPointerOver = $0 }
                .accessibilityLabel("\(name) shortcut")
                .accessibilityValue(session.isRecording ? "Recording" : keys?.label ?? "None")

                if canClear {
                    Button("Clear \(name) shortcut", systemImage: "xmark.circle.fill") { refusal = nil; keys = nil }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Clear")
                        .opacity(keys == nil ? 0 : isEnabled ? 1 : 0.4)
                        .disabled(keys == nil)
                        .accessibilityHidden(keys == nil)
                }
            }
            .frame(width: Measure.recorderWidth)
            if let message = refusal ?? problem {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Palette.danger.color)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 240, alignment: .trailing)
            }
        }
        .onDisappear { session.stop() }
    }

    private func start() {
        refusal = nil
        session.start(isPointerOver: { isPointerOver }, onKey: receive, onChange: onRecording)
    }

    private func receive(_ new: ShortcutKeys) {
        let decision = Self.decide(new, current: keys, standard: standard, allowsAny: allowsAny, userOf: userOf)
        session.stop()
        switch decision {
        case .cancel, .keep: break
        case .clear: if canClear { keys = nil }
        case .record: keys = new
        case .refuse(let reason):
            refusal = reason
            AccessibilityNotification.Announcement(reason).post()
        }
    }

    public nonisolated enum Decision: Equatable { case cancel, clear, keep, record(ShortcutKeys), refuse(String) }

    public static func decide(_ new: ShortcutKeys, current: ShortcutKeys?, standard: ShortcutKeys? = nil, allowsAny: Bool, userOf: (ShortcutKeys) -> String?) -> Decision {
        let escape = 53, delete = 51
        if new.modifiers.isEmpty, new.keyCode == escape { return .cancel }
        if new.modifiers.isEmpty, new.keyCode == delete { return .clear }
        if new == current { return .keep }
        if let user = userOf(new) { return .refuse("\(new.label) is already used for \(user).") }
        if allowsAny || new == standard { return .record(new) }
        if new.modifiers.isDisjoint(with: [.control, .command]), !new.isFunctionKey {
            // Option types characters: Option-L is @ on a German keyboard.
            return .refuse("Include Control or Command, so it doesn’t get in the way of typing.")
        }
        if new.isUsedInMostApps { return .refuse("\(new.label) is already used in most apps.") }
        if new.isUsedByMacOS { return .refuse("\(new.label) is already used by macOS.") }
        return .record(new)
    }
}

/// Listens for the next key. Only one listens at a time in an app.
@Observable final class RecordingSession {
    private(set) var isRecording = false
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var observer: (any NSObjectProtocol)?
    @ObservationIgnored private var onChange: (Bool) -> Void = { _ in }
    private static weak var current: RecordingSession?

    func start(isPointerOver: @escaping () -> Bool, onKey: @escaping (ShortcutKeys) -> Void, onChange: @escaping (Bool) -> Void) {
        Self.current?.stop()
        stop()
        Self.current = self
        self.onChange = onChange
        isRecording = true
        onChange(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            guard let self else { return event }
            guard event.type == .keyDown else {
                // A click on the button itself stops it there.
                if !isPointerOver() { stop() }
                return event
            }
            if event.isARepeat { return nil }
            let new = ShortcutKeys(event)
            // These should quit and close as usual, not be taken over in every app.
            if new.modifiers == .command, ["q", "w"].contains(event.charactersIgnoringModifiers?.lowercased()) {
                stop()
                return event
            }
            onKey(new)
            return nil
        }
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    func stop() {
        guard isRecording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        monitor = nil
        observer = nil
        isRecording = false
        onChange(false)
    }
}
