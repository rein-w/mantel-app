import AppKit
import AbacusEngine
import FamilyKit

/// The quick-calculation box: one line and its answer, opened from any app with a shortcut.
/// Return copies the answer and closes the box; ⌥Return copies the bare number; Esc closes.
@MainActor
final class QuickPanelController: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    static let size = NSSize(width: 600, height: 86)

    private let settings: AppSettings
    private let panel: QuickPanel
    private let field = NSTextField()
    private let answerLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "")
    private(set) var result: OneOffResult = .nothing
    /// The sound for "nothing to copy"; the self-checks replace it.
    var beep: () -> Void = { NSSound.beep() }
    /// Says what was copied, where the box was; the self-checks replace it.
    var confirm: (String, NSRect) -> Void = { Pill.shared.show($0, .success, near: $1) }

    /// What was calculated before, oldest first; the arrow keys step through it.
    private(set) var history: [String] = []
    private var historyIndex: Int?
    private var draft = ""

    init(settings: AppSettings) {
        self.settings = settings
        panel = QuickPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        buildPanel()
        refresh()
    }

    /// The view a snapshot draws.
    var contentView: NSView? { panel.contentView }
    var isVisible: Bool { panel.isVisible }
    var isKey: Bool { panel.isKeyWindow }
    var text: String { field.stringValue }
    var answerText: String { answerLabel.stringValue }
    var hintText: String { hintLabel.stringValue }

    // MARK: Showing and hiding

    func toggle() {
        if panel.isVisible { close() } else { show() }
    }

    /// Opens the box on the screen the pointer is on, without bringing Abacus's other windows forward.
    func show() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            let origin = NSPoint(x: (visible.midX - Self.size.width / 2).rounded(),
                                 y: (visible.maxY - visible.height * 0.26 - Self.size.height).rounded())
            panel.setFrame(NSRect(origin: origin, size: Self.size), display: false)
        }
        historyIndex = nil
        // Its theme is Abacus’s own, not all of Mantel’s.
        panel.appearance = settings.theme.appearance
        refresh()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        // What was typed last time is selected, so typing replaces it and Return repeats it.
        field.currentEditor()?.selectAll(nil)
    }

    func close() {
        panel.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    // MARK: Calculating

    func setText(_ text: String) {
        field.stringValue = text
        refresh()
    }

    /// Works the line out again: after typing, and when a setting or the exchange rates change.
    func refresh() {
        result = Engine.answer(to: field.stringValue, settings: settings.engineSettings)
        switch result {
        case .answer(let answer):
            answerLabel.stringValue = answer.display
            hintLabel.stringValue = "Return copies the answer"
            hintLabel.textColor = Palette.quietText.ns
        case .error(let message):
            answerLabel.stringValue = ""
            hintLabel.stringValue = message
            hintLabel.textColor = Palette.danger.ns
        case .nothing:
            answerLabel.stringValue = ""
            hintLabel.stringValue = "Type a sum, a conversion or a date. Esc closes."
            hintLabel.textColor = Palette.quietText.ns
        }
    }

    /// Return: copies the answer (the bare number with `plain`) and closes. False when there is none.
    @discardableResult
    func accept(plain: Bool) -> Bool {
        guard case .answer(let answer) = result else {
            beep()
            return false
        }
        let copied = plain && !answer.plain.isEmpty ? answer.plain : answer.display
        Clipboard.copy(copied)
        remember(field.stringValue)
        close()
        confirm("Copied \(copied)", panel.frame)
        return true
    }

    private func remember(_ line: String) {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return }
        history.removeAll { $0 == line }
        history.append(line)
        if history.count > 50 { history.removeFirst(history.count - 50) }
        historyIndex = nil
    }

    /// ↑ and ↓: earlier calculations, and back to what was being typed.
    func stepHistory(_ step: Int) {
        guard !history.isEmpty else { return }
        if historyIndex == nil {
            guard step < 0 else { return }
            draft = field.stringValue
            // The newest entry is already in the box when it is the line just used.
            historyIndex = history.count
            if history.last == draft.trimmingCharacters(in: .whitespaces), history.count > 1 { historyIndex = history.count - 1 }
        }
        let next = (historyIndex ?? history.count) + step
        if next >= history.count {
            historyIndex = nil
            field.stringValue = draft
        } else {
            historyIndex = max(0, next)
            field.stringValue = history[max(0, next)]
        }
        field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
        refresh()
    }

    // MARK: Text field

    func controlTextDidChange(_ notification: Notification) {
        historyIndex = nil
        refresh()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            accept(plain: false)
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            accept(plain: true)
        case #selector(NSResponder.cancelOperation(_:)):
            close()
        case #selector(NSResponder.moveUp(_:)):
            stepHistory(-1)
        case #selector(NSResponder.moveDown(_:)):
            stepHistory(1)
        default:
            return false
        }
        return true
    }

    // MARK: Layout

    private func buildPanel() {
        panel.delegate = self
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        // Opened by a shortcut, so it is just there.
        panel.animationBehavior = .none
        panel.onCancel = { [weak self] in self?.close() }

        let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: Self.size))
        glass.cornerRadius = Corner.panel
        let content = NSView(frame: glass.bounds)
        glass.contentView = content
        panel.contentView = glass

        field.delegate = self
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.monospacedSystemFont(ofSize: 19, weight: .regular)
        field.textColor = .labelColor
        field.placeholderAttributedString = NSAttributedString(
            string: "Quick sum",
            attributes: [.font: NSFont.monospacedSystemFont(ofSize: 19, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor])
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.setAccessibilityLabel("Quick sum")

        answerLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 19, weight: .semibold)
        answerLabel.textColor = .labelColor
        answerLabel.alignment = .right
        answerLabel.lineBreakMode = .byTruncatingMiddle
        answerLabel.setAccessibilityLabel("Answer")

        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = Palette.quietText.ns
        hintLabel.lineBreakMode = .byTruncatingTail

        for view in [field, answerLabel, hintLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        answerLabel.setContentHuggingPriority(.required, for: .horizontal)
        answerLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Space.l),
            field.topAnchor.constraint(equalTo: content.topAnchor, constant: Space.l),
            answerLabel.leadingAnchor.constraint(equalTo: field.trailingAnchor, constant: Space.l),
            answerLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Space.l),
            answerLabel.firstBaselineAnchor.constraint(equalTo: field.firstBaselineAnchor),
            answerLabel.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor, multiplier: 0.5),
            hintLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Space.l),
            hintLabel.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -Space.l),
            hintLabel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -Space.l),
        ])
    }
}

/// A borderless panel that takes typing without making Abacus the front app, so closing it
/// leaves you in the app you were using.
final class QuickPanel: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    /// ⌘V, ⌘C, ⌘X, ⌘A and ⌘Z must work here even though Abacus's menu bar is not the one showing.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command || flags == [.command, .shift], let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        let action: Selector?
        switch (key, flags.contains(.shift)) {
        case ("v", false): action = #selector(NSText.paste(_:))
        case ("c", false): action = #selector(NSText.copy(_:))
        case ("x", false): action = #selector(NSText.cut(_:))
        case ("a", false): action = #selector(NSText.selectAll(_:))
        case ("z", false): action = Selector(("undo:"))
        case ("z", true): action = Selector(("redo:"))
        default: action = nil
        }
        guard let action else { return false }
        return NSApp.sendAction(action, to: nil, from: self)
    }
}
