import AppKit
import Carbon.HIToolbox
import FamilyKit
import MantelCore
import Observation
import SwiftUI

/// Mantel's one menu bar icon and its panel. AppKit, because VoiceOver can't open SwiftUI's version on macOS 27.0.
final class StatusItem: NSObject, NSPopoverDelegate {
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private let switcher: Switcher
    private var model: PanelModel!
    private var keys: Any?
    /// The app that was in front before the panel opened. Oblong moves its window.
    private(set) var frontApp: NSRunningApplication?

    init(switcher: Switcher, go: Destinations) {
        self.switcher = switcher
        super.init()
        var go = go
        go.close = { [weak self] in self?.close() }
        model = PanelModel(switcher: switcher, go: go)
        popover.behavior = .transient
        popover.delegate = self
        follow()
    }

    private var isVisible: Bool {
        get { item != nil }
        set {
            guard newValue != isVisible else { return }
            if newValue {
                let new = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                new.button?.target = self
                new.button?.action = #selector(clicked)
                new.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
                new.button?.imagePosition = .imageLeading
                new.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
                item = new
                draw()
            } else if let item {
                close()
                NSStatusBar.system.removeStatusItem(item)
                self.item = nil
            }
        }
    }

    /// Where something of a tool's own can hang from.
    var iconPlace: NSPoint? { item?.button?.window.map { NSPoint(x: $0.frame.midX, y: $0.frame.minY) } }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true { showMenu() } else { toggle(animated: true) }
    }

    func toggle(animated: Bool = false) {
        if popover.isShown { close() } else { show(nil, animated: animated) }
    }

    /// Opens the panel, or turns it to a tool's own page.
    func show(_ page: ToolID?, animated: Bool = false) {
        self.page = page
        if popover.isShown { return turn() }
        guard item == nil else { return open(animated: animated) }
        // The icon is hidden, but the panel needs somewhere to hang from.
        isBorrowed = true
        place()
        Task {
            // The menu bar has to make room first.
            try? await Task.sleep(for: .milliseconds(100))
            open(animated: animated)
        }
    }
    private var isBorrowed = false
    /// The page to open at, if it isn't the list.
    private var page: ToolID?

    private func turn() {
        if let page { model.press(page) }
        page = nil
    }
    private var isMenuOpen = false

    private func open(animated: Bool) {
        guard let button = item?.button, !popover.isShown else { return }
        let front = NSWorkspace.shared.frontmostApplication
        if front != .current { frontApp = front } else if hasWindow { frontApp = nil }
        model.reset()
        turn()
        // Built on opening and dropped on closing, so a closed panel costs nothing.
        let host = NSHostingController(rootView: PanelView(model: model))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.animates = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        host.view.window?.makeKey()
        if let window = button.window {
            hangsAt = window.convertPoint(toScreen: button.convert(NSPoint(x: button.bounds.midX, y: 0), to: nil)).x
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(iconMoved), name: name, object: window)
            }
        }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === popover.contentViewController?.view.window else { return event }
            return Self.key(event).map(model.handle) == true ? nil : event
        }
    }

    /// Where on the screen the open panel hangs, from the left.
    private var hangsAt: CGFloat = 0

    /// The icon grows and shrinks with what tools show there. The panel stays where it opened, so nothing moves under the pointer.
    @objc private func iconMoved() {
        guard popover.isShown, let button = item?.button, let window = button.window else { return }
        let x = button.convert(window.convertPoint(fromScreen: NSPoint(x: hangsAt, y: 0)), from: nil).x
        popover.positioningRect = NSRect(x: x - 0.5, y: button.bounds.minY, width: 1, height: button.bounds.height)
    }

    func close() { if popover.isShown { popover.performClose(nil); if popover.isShown { popover.close() } } }

    /// Closes the panel, and waits until the app that was in front before it is in front again, even if Mantel has a window open.
    func leave() async {
        close()
        guard let frontApp, !frontApp.isTerminated else { return }
        giveBack(to: frontApp)
        let limit = ContinuousClock.now + .seconds(1)
        while NSWorkspace.shared.frontmostApplication == .current, !frontApp.isTerminated, ContinuousClock.now < limit {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private var hasWindow: Bool { NSApp.windows.contains { $0.isVisible && $0.canBecomeMain } }

    private func giveBack(to app: NSRunningApplication) {
        guard NSApp.isActive else { return }
        NSApp.yieldActivation(to: app)
        app.activate(from: .current)
    }

    func popoverDidClose(_ notification: Notification) {
        if let keys { NSEvent.removeMonitor(keys) }
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] { NotificationCenter.default.removeObserver(self, name: name, object: nil) }
        keys = nil
        popover.contentViewController = nil
        model.reset()
        Task {
            guard !popover.isShown else { return }
            isBorrowed = false
            place()
            // With no window of its own, Mantel hands the keyboard back to the app that had it. Later, because one may be about to open.
            if !hasWindow, let frontApp, !frontApp.isTerminated { giveBack(to: frontApp) }
        }
    }

    static func key(_ event: NSEvent) -> PanelModel.Key? {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return nil }
        return switch Int(event.keyCode) {
        case kVK_Escape: .escape
        case kVK_UpArrow: .up
        case kVK_DownArrow: .down
        case kVK_Return, kVK_ANSI_KeypadEnter: .enter
        default: event.charactersIgnoringModifiers?.first.flatMap { $0.isLetter ? .letter($0) : nil }
        }
    }

    /// The icon's own menu, on a right click.
    private func showMenu() {
        guard let button = item?.button else { return }
        let menu = NSMenu()
        for (title, key, action) in [("Settings…", ",", #selector(settings)), ("About Mantel", "", #selector(about)), ("-", "", #selector(about)), ("Quit Mantel", "q", #selector(quit))] {
            if title == "-" { menu.addItem(.separator()); continue }
            menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = self
        }
        close()
        // The icon stays for as long as its menu is open.
        isMenuOpen = true
        defer { isMenuOpen = false; place() }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 5), in: button)
    }
    @objc private func settings() { model.go.settings() }
    @objc private func about() { model.go.about() }
    @objc private func quit() { model.go.quit() }

    // MARK: Icon

    struct Face: Equatable { let text: String?, warning: ToolID?, spoken: String; var sign: ToolID? }

    static func face(_ switcher: Switcher) -> Face {
        let text = ToolID.allCases.lazy.compactMap { switcher.board.tool($0)?.menuBarText }.first
        let sign = ToolID.allCases.first { switcher.board.tool($0)?.menuBarSign != nil }, awake = sign.flatMap { switcher.board.tool($0)?.menuBarSign?.spoken }
        guard let id = switcher.needsAttention else { return Face(text: text, warning: nil, spoken: ["Mantel", text, awake].compactMap(\.self).joined(separator: ", "), sign: sign) }
        return Face(text: text, warning: id, spoken: ["Mantel, \(id.name): \(switcher.status(id).text)", awake].compactMap(\.self).joined(separator: ", "), sign: sign)
    }

    private func follow() {
        withObservationTracking { _ = (Self.face(switcher), switcher.showsIcon) } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        place()
        draw()
    }

    /// Never takes the icon away from under an open panel or menu.
    private func place() { isVisible = switcher.showsIcon || isBorrowed || isMenuOpen || popover.isShown }

    private func draw() {
        guard let button = item?.button else { return }
        let face = Self.face(switcher)
        let sign = face.sign.flatMap { switcher.board.tool($0)?.menuBarSign }
        button.image = if let sign { Glyph.icon(isWarning: face.warning != nil, with: sign) } else if face.warning == nil { Glyph.shelf } else { NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil) }
        button.title = face.text.map { " " + $0 } ?? ""
        button.setAccessibilityLabel(face.spoken)
        button.toolTip = face.spoken
    }
}
