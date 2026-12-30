import AppKit
import SwiftUI

/// A borderless window that floats above others and never takes the keyboard from the app being used.
final class WidgetPanel: NSPanel {
    /// Called when the person lets go after dragging.
    var onMoved: () -> Void = {}
    /// Called before a press acts, with 2 for the second of a double-click.
    var onPress: (Int) -> Void = { _ in }
    /// Where the pointer is on screen. Tests supply their own.
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }

    private static let dragThreshold: CGFloat = 4
    private var pressed: (pointer: NSPoint, origin: NSPoint)?
    private var isDragging = false

    init(content: NSView) {
        super.init(contentRect: content.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        contentView = content
        title = "Hourglass Widget"
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        // Hiding Mantel is about its windows, not the timer.
        canHide = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        allowsToolTipsWhenApplicationIsInactive = true
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func showOnAllSpaces(_ all: Bool) {
        collectionBehavior = all
            ? [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .transient, .ignoresCycle]
            : [.managed, .fullScreenNone, .ignoresCycle]
    }

    /// Dragging is handled here, before the content sees it, so it works from anywhere, buttons included,
    /// and its end is known. A drag never counts as a click on the button it started from.
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            isDragging = false
            onPress(event.clickCount)
            pressed = event.modifierFlags.contains(.control) ? nil : (pointer(), frame.origin)
        case .leftMouseDragged:
            guard let pressed else { break }
            let now = pointer()
            let moved = CGVector(dx: now.x - pressed.pointer.x, dy: now.y - pressed.pointer.y)
            if !isDragging, hypot(moved.dx, moved.dy) >= Self.dragThreshold { isDragging = true }
            guard isDragging else { break }
            setFrameOrigin(NSPoint(x: pressed.origin.x + moved.dx, y: pressed.origin.y + moved.dy))
            return
        case .leftMouseUp:
            pressed = nil
            guard isDragging else { break }
            isDragging = false
            if let outside = event.movedOutside { super.sendEvent(outside) }
            onMoved()
            return
        default:
            break
        }
        super.sendEvent(event)
    }
}

private extension NSEvent {
    /// The same event far from any control, so a pressed button lets go without acting.
    var movedOutside: NSEvent? {
        .mouseEvent(
            with: type, location: NSPoint(x: -10_000, y: -10_000), modifierFlags: modifierFlags, timestamp: timestamp,
            windowNumber: windowNumber, context: nil, eventNumber: eventNumber, clickCount: clickCount, pressure: pressure
        )
    }
}

/// The widget's background: system material, which goes solid by itself when Reduce Transparency is on.
/// AppKit's view is used because it is the one that blends with the windows behind.
final class WidgetBackdrop: NSVisualEffectView {
    var onHover: (Bool) -> Void = { _ in }

    init(content: NSView, size: CGSize, cornerRadius: CGFloat) {
        super.init(frame: NSRect(origin: .zero, size: size))
        material = .popover
        blendingMode = .behindWindow
        // The app is almost never active while the widget is in use.
        state = .active
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
        use(cornerRadius: cornerRadius)
        // SwiftUI's onHover is not promised in a window that is not key.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func use(cornerRadius radius: CGFloat) {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { @Sendable rect in
            // AppKit may draw this on any thread.
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        maskImage = image
    }

    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }
}

/// Lets the first click act, though the window is not key.
final class WidgetHostingView: NSHostingView<WidgetView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
