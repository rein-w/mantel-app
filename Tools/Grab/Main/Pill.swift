import AppKit
import FamilyKit

/// The small message beside the selection. It ignores clicks and never takes focus.
@MainActor final class Pill {
    let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let icon = NSImageView(), spinner = NSProgressIndicator()
    private let title = NSTextField(labelWithString: ""), quote = NSTextField(labelWithString: "")
    private let stack = NSStackView(), glass = NSGlassEffectView()
    private var hiding: Task<Void, any Error>?
    private var isShown = false
    private static let height: CGFloat = 36, padding: CGFloat = 14

    /// Built at launch, because the first glass panel takes a tenth of a second.
    func prepare() {
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle, .canJoinAllApplications]
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.ignoresMouseEvents = true; panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false; panel.animationBehavior = .none

        icon.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        spinner.style = .spinning; spinner.controlSize = .small; spinner.isDisplayedWhenStopped = false
        for label in [title, quote] { label.font = .systemFont(ofSize: 13); label.lineBreakMode = .byTruncatingTail; label.maximumNumberOfLines = 1 }
        title.font = .systemFont(ofSize: 13, weight: .medium)
        quote.textColor = Palette.quietText.ns
        quote.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.setContentCompressionResistancePriority(.required, for: .horizontal)

        stack.orientation = .horizontal; stack.spacing = Space.s; stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 0, left: Self.padding, bottom: 0, right: Self.padding)
        for view in [spinner, icon, title, quote] { stack.addArrangedSubview(view) }
        glass.cornerRadius = Self.height / 2
        glass.contentView = stack
        panel.contentView = glass
        fill(.reading); layout(); panel.displayIfNeeded()
    }

    func show(_ message: Message, near area: CGRect?, on screen: NSScreen) {
        hiding?.cancel()
        fill(message)
        let size = layout()
        let frame = screen.visibleFrame
        panel.setFrame(CGRect(origin: Self.origin(for: size, below: area, in: frame), size: size), display: true)
        fade(to: 1)
        speak(message)
        guard let stays = message.stays else { return }
        hiding = Task { try await Task.sleep(for: stays); try Task.checkCancellation(); fade(to: 0) }
    }

    func hide() { hiding?.cancel(); isShown = false; panel.alphaValue = 0; panel.orderOut(nil) }

    /// Below the selection, else above it, else inside its bottom edge. With no selection, near the bottom of the screen. Rectangles have their origin at the bottom left.
    nonisolated static func origin(for pill: CGSize, below area: CGRect?, in screen: CGRect) -> CGPoint {
        guard let area else { return CGPoint(x: screen.midX - pill.width / 2, y: screen.minY + Space.xl) }
        let gap = Space.s, edge = Space.m
        let x = min(max(area.midX - pill.width / 2, screen.minX + edge), screen.maxX - edge - pill.width)
        let below = area.minY - gap - pill.height, above = area.maxY + gap
        let y = if below >= screen.minY + edge { below } else if above + pill.height <= screen.maxY - edge { above } else { max(area.minY, screen.minY) + edge }
        return CGPoint(x: x, y: y)
    }

    func fill(_ message: Message) {
        let reading = message == .reading
        icon.isHidden = reading; spinner.isHidden = !reading
        if reading { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        icon.image = NSImage(systemSymbolName: message.symbol, accessibilityDescription: nil)
        icon.contentTintColor = message.kind.tint.ns
        title.stringValue = message.title
        quote.stringValue = message.quote ?? ""; quote.isHidden = message.quote == nil
    }

    @discardableResult func layout() -> CGSize {
        // Long messages may be wider than 360 points, but a quote is shortened to fit.
        let first = spinner.isHidden ? icon.intrinsicContentSize.width : spinner.intrinsicContentSize.width
        let rest = 2 * Self.padding + first + stack.spacing + title.intrinsicContentSize.width
        let full = rest + (quote.isHidden ? 0 : stack.spacing + quote.intrinsicContentSize.width)
        return CGSize(width: ceil(max(rest, quote.isHidden ? full : min(full, 360))) + 1, height: Self.height)
    }

    private func fade(to alpha: CGFloat) {
        isShown = alpha > 0
        if alpha > 0 { panel.orderFrontRegardless() }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = alpha > 0 ? Timing.appear : Timing.vanish
            panel.animator().alphaValue = alpha
        } completionHandler: { [weak self] in
            // A new message may have arrived while the old one was fading out.
            MainActor.assumeIsolated { if let self, !self.isShown { self.panel.orderOut(nil) } }
        }
    }

    private func speak(_ message: Message) {
        guard NSWorkspace.shared.isVoiceOverEnabled, message != .reading else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: [message.title, message.quote].compactMap(\.self).joined(separator: " "),
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}
