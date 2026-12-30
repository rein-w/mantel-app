import AppKit

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

/// One hidden panel per display, built ahead of time so that it can appear at once.
@MainActor final class Overlay {
    private var panels: [CGDirectDisplayID: (panel: OverlayPanel, view: OverlayView)] = [:]
    private let session = SelectionSession()
    private var observer: (any NSObjectProtocol)?

    var isOpen: Bool { session.isOpen }

    func prepare() {
        build()
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.build() }
        }
    }

    /// Shows the overlay straight away and calls back once with the dragged area, or nothing if cancelled.
    func begin(_ done: @escaping (Selection?) -> Void) {
        session.begin { [weak self] selection in self?.hide(); done(selection) }
        for (_, view) in panels.values { view.reset() }
        for (panel, _) in panels.values { panel.orderFrontRegardless() }
        let mouse = NSEvent.mouseLocation
        (panels.values.first { $0.panel.frame.contains(mouse) } ?? panels.values.first)?.panel.makeKey()
        for (panel, _) in panels.values { panel.displayIfNeeded() }
        CATransaction.flush()
        NSCursor.crosshair.set()
    }

    /// Swaps the live screen for a still picture, so moving content holds still during the drag.
    func show(_ image: CGImage, on display: CGDirectDisplayID) {
        guard session.isOpen else { return }
        panels[display]?.view.freeze(image)
    }

    func cancel() { session.cancel() }

    /// For the self-test.
    func simulateDrag(over rect: CGRect, on screen: NSScreen) {
        session.press(at: rect.origin, display: screen.displayID, size: screen.frame.size)
        session.drag(to: CGPoint(x: rect.maxX, y: rect.maxY))
        session.release()
    }

    private func hide() {
        for (panel, view) in panels.values { panel.orderOut(nil); view.reset() }
        NSCursor.arrow.set()
    }

    private func build() {
        for (panel, _) in panels.values { panel.close() }
        panels = [:]
        for screen in NSScreen.screens {
            let panel = OverlayPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
            panel.animationBehavior = .none; panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false
            let view = OverlayView(session: session, display: screen.displayID, size: screen.frame.size)
            panel.contentView = view
            panel.setFrame(screen.frame, display: true)
            panels[screen.displayID] = (panel, view)
        }
    }
}

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Dims the display and draws the selection with layers, so dragging never redraws the whole screen.
final class OverlayView: NSView {
    private let session: SelectionSession, display: CGDirectDisplayID
    private let picture = CALayer(), dim = CAShapeLayer(), dark = CAShapeLayer(), light = CAShapeLayer()

    init(session: SelectionSession, display: CGDirectDisplayID, size: CGSize) {
        self.session = session; self.display = display
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        dim.fillColor = CGColor(gray: 0, alpha: 0.25); dim.fillRule = .evenOdd
        for (line, color, width) in [(dark, CGColor(gray: 0, alpha: 0.6), 3.0), (light, CGColor(gray: 1, alpha: 1), 1.0)] {
            line.fillColor = nil; line.strokeColor = color; line.lineWidth = width
        }
        for sub in [picture, dim, dark, light] { sub.frame = bounds; layer?.addSublayer(sub) }
        reset()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    func reset() { picture.contents = nil; outline(.zero) }
    func freeze(_ image: CGImage) { withoutAnimation { picture.contents = image } }

    func outline(_ rect: CGRect) {
        withoutAnimation {
            let path = CGMutablePath(); path.addRect(bounds)
            if !rect.isEmpty { path.addRect(rect) }
            dim.path = path
            let line = rect.isEmpty ? nil : CGPath(rect: rect.insetBy(dx: -0.5, dy: -0.5), transform: nil)
            dark.path = line; light.path = line
        }
    }
    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin(); CATransaction.setDisableActions(true); change(); CATransaction.commit()
    }

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
    override func mouseDown(with event: NSEvent) { session.press(at: point(event), display: display, size: bounds.size) }
    override func mouseDragged(with event: NSEvent) { session.drag(to: point(event)); outline(session.rect) }
    override func mouseUp(with event: NSEvent) { session.release() }
    override func rightMouseDown(with event: NSEvent) { session.cancel() }
    override func cancelOperation(_ sender: Any?) { session.cancel() }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { session.cancel() } }
}
