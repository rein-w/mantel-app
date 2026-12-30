import AppKit
import SwiftUI

public nonisolated enum MessageKind: Sendable {
    case success, warning, failure, info

    public var symbol: String {
        switch self {
        case .success: "checkmark"
        case .warning: "exclamationmark.triangle.fill"
        case .failure: "exclamationmark.octagon.fill"
        case .info: "info.circle"
        }
    }

    public var tint: Tint {
        switch self {
        case .success: Palette.success
        case .warning: Palette.warning
        case .failure: Palette.danger
        case .info: Palette.quietText
        }
    }
}

/// A line above the thing it is about, with at most two buttons. Pass `onClose` only if it's safe to ignore.
public struct NoticeBar<Actions: View>: View {
    let kind: MessageKind, title: String, detail: String?, onClose: (() -> Void)?
    @ViewBuilder let actions: Actions

    public init(_ title: String, detail: String? = nil, kind: MessageKind = .info,
                @ViewBuilder actions: () -> Actions = { EmptyView() }, onClose: (() -> Void)? = nil) {
        self.title = title
        self.detail = detail
        self.kind = kind
        self.onClose = onClose
        self.actions = actions()
    }

    public var body: some View {
        // Buttons move below when there isn't room beside the words.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s) { words(fits: true); Spacer(minLength: Space.s); buttons }
            VStack(alignment: .leading, spacing: Space.s) {
                words(fits: false).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: Space.s) { Spacer(minLength: 0); buttons }
            }
        }
        .padding(Space.m)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: Corner.card))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var buttons: some View {
        actions
        if let onClose { Button("Close", systemImage: "xmark", action: onClose).labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary).help("Close") }
    }

    private func words(fits: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Image(systemName: kind.symbol).foregroundStyle(kind.tint.color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
            }
            .lineLimit(fits ? 1 : 3)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Picture, one line and one button.
public struct EmptyState: View {
    let picture: String?, title: String, button: String?, action: () -> Void

    public init(_ title: String, picture: String? = nil, button: String? = nil, action: @escaping () -> Void = {}) {
        self.title = title
        self.picture = picture
        self.button = button
        self.action = action
    }

    public var body: some View {
        VStack(spacing: Space.l) {
            if let picture, let image = Bundle.main.image(forResource: picture) {
                Image(nsImage: image).resizable().scaledToFit().frame(width: 104, height: 104).accessibilityHidden(true)
            }
            Text(title).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let button { MainButton(button, returnKey: false, action: action) }
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A short message that floats over everything, ignores the pointer and never takes focus.
public final class Pill {
    public static let shared = Pill()

    let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let success: Duration, failure: Duration
    private var hiding: Task<Void, Never>?
    public private(set) var text: String?
    private(set) var windowCount = 0
    private static let height: CGFloat = 36

    public init(success: Duration = Timing.success, failure: Duration = Timing.failure) {
        self.success = success
        self.failure = failure
    }

    /// Success stays 1.5 seconds and everything else 4. `area` is what it's about, in screen coordinates.
    public func show(_ text: String, _ kind: MessageKind, near area: CGRect? = nil, on screen: NSScreen? = nil) {
        guard let screen = screen ?? .main ?? .screens.first else { return }
        hiding?.cancel()
        if windowCount == 0 { prepare() }
        self.text = text

        let view = NSHostingView(rootView: PillLabel(text: text, kind: kind).frame(height: Self.height))
        let glass = NSGlassEffectView()
        glass.cornerRadius = Self.height / 2
        glass.contentView = view
        let size = CGSize(width: min(ceil(view.fittingSize.width), screen.visibleFrame.width - 48), height: Self.height)
        panel.contentView = glass
        panel.setFrame(CGRect(origin: Self.origin(for: size, near: area, in: screen.visibleFrame), size: size), display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        AccessibilityNotification.Announcement(text).post()

        let stays = kind == .success ? success : failure
        hiding = Task { [weak self] in
            try? await Task.sleep(for: stays)
            if !Task.isCancelled { self?.fadeOut() }
        }
    }

    public func hide() {
        hiding?.cancel()
        text = nil
        panel.orderOut(nil)
    }

    private func prepare() {
        windowCount += 1
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle, .canJoinAllApplications]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
    }

    private func fadeOut() {
        text = nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Timing.vanish
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            // A new message may have come while this one was fading.
            MainActor.assumeIsolated { if let self, self.text == nil { self.panel.orderOut(nil) } }
        }
    }

    /// Below what it's about, else above, else inside. With nothing to be near, 24 above the bottom.
    static func origin(for pill: CGSize, near area: CGRect?, in screen: CGRect) -> CGPoint {
        guard let area else { return CGPoint(x: screen.midX - pill.width / 2, y: screen.minY + Space.xl) }
        let edge = Space.m
        let x = max(screen.minX + edge, min(area.midX - pill.width / 2, screen.maxX - edge - pill.width))
        let below = area.minY - Space.s - pill.height, above = area.maxY + Space.s
        if below >= screen.minY + edge { return CGPoint(x: x, y: below) }
        if above + pill.height <= screen.maxY - edge { return CGPoint(x: x, y: above) }
        return CGPoint(x: x, y: max(area.minY, screen.minY) + edge)
    }
}

struct PillLabel: View {
    let text: String, kind: MessageKind
    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: kind.symbol).fontWeight(.semibold).foregroundStyle(kind.tint.color)
            Text(text).fontWeight(.medium).lineLimit(1)
        }
        .padding(.horizontal, 14)
    }
}
