import AppKit

/// The backup way to tint a display. A protocol so tests never open a window.
@MainActor protocol OverlayTinting {
    /// Returns false if the display has no screen to cover.
    func show(_ tint: OverlayTint, on display: DisplayInfo) -> Bool
    func remove(_ id: DisplayInfo.ID)
    func removeAll()
}

/// One click-through window per display, above the menu bar and full-screen apps, on every Space.
///
/// Multiplying with OTHER apps' windows relies on macOS honouring `compositingFilter` on the window's
/// root layer. Shipping apps depend on this, but Apple does not document it, and one of them notes that
/// macOS can drop it. `OverlayTint` is built to look acceptable when that happens.
@MainActor final class OverlayWindows: OverlayTinting {
    private var windows: [DisplayInfo.ID: NSWindow] = [:]

    func show(_ tint: OverlayTint, on display: DisplayInfo) -> Bool {
        guard let screen = NSScreen.with(displayID: display.displayID) else {
            remove(display.id)
            return false
        }
        let window = windows[display.id] ?? makeWindow()
        windows[display.id] = window
        if window.frame != screen.frame { window.setFrame(screen.frame, display: false) }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // In the screen's own colour space, so the numbers reach the panel unconverted.
        let space = screen.colorSpace?.cgColorSpace ?? CGColorSpaceCreateDeviceRGB()
        window.contentView?.layer?.backgroundColor = CGColor(
            colorSpace: space, components: [tint.color.red, tint.color.green, tint.color.blue, 1])
        CATransaction.commit()
        window.alphaValue = min(tint.opacity, OverlayTint.maximumOpacity)
        window.orderFrontRegardless()
        return true
    }

    func remove(_ id: DisplayInfo.ID) {
        windows.removeValue(forKey: id)?.close()
    }

    func removeAll() {
        windows.values.forEach { $0.close() }
        windows = [:]
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        window.canHide = false
        window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        window.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.setAccessibilityElement(false)

        let layer = CALayer()
        layer.compositingFilter = "multiplyBlendMode"
        let view = NSView()
        // Setting the layer first makes it ours, so AppKit leaves the filter alone.
        view.layer = layer
        view.wantsLayer = true
        window.contentView = view
        return window
    }
}
