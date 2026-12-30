import AppKit
import Accessibility
import FamilyKit
import SwiftUI

/// A borderless SF Symbol button, 28 × 28, with the Mac's own hover and pressed looks and focus ring.
@MainActor
final class IconButton: NSButton {
    init(symbol: String, label: String, shortcut: String = "", pointSize: CGFloat = 13, weight: NSFont.Weight = .medium) {
        super.init(frame: .zero)
        bezelStyle = .accessoryBarAction
        showsBorderOnlyWhileMouseInside = true
        setButtonType(.momentaryPushIn)
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        title = ""
        contentTintColor = .secondaryLabelColor
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: pointSize, weight: weight))
        setLabel(label, shortcut: shortcut)
    }

    required init?(coder: NSCoder) {
        fatalError("IconButton is created in code")
    }

    func setLabel(_ label: String, shortcut: String = "") {
        toolTip = shortcut.isEmpty ? label : "\(label) \(shortcut)"
        setAccessibilityLabel(label)
    }
}

/// The strip at the top of the window: note title in the middle, new-note and sidebar buttons on
/// the right. It stands in for the title bar, so dragging it moves the window.
@MainActor
final class TopBarView: NSView {
    /// The Mac's own title bar height, so the window buttons stay where macOS puts them.
    static let height: CGFloat = 32

    let titleLabel = NSTextField(labelWithString: "")
    let newButton = IconButton(symbol: "plus", label: "New Note", shortcut: "⌘N")
    let sidebarButton = IconButton(symbol: "sidebar.left", label: "Show Sidebar", shortcut: "⌃⌘S")
    /// Room kept clear on the left for the window buttons when the sidebar is closed.
    var leadingReserve: CGFloat = 78 { didSet { needsLayout = true } }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setAccessibilityLabel("Note title")
        addSubview(titleLabel)
        addSubview(newButton)
        addSubview(sidebarButton)
    }

    required init?(coder: NSCoder) {
        fatalError("TopBarView is created in code")
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill(using: .sourceOver)
    }

    override func layout() {
        super.layout()
        let buttonSize = NSSize(width: Measure.hitArea, height: Measure.hitArea)
        let y = ((bounds.height - buttonSize.height) / 2).rounded()
        sidebarButton.frame = NSRect(x: bounds.width - Space.s - buttonSize.width, y: y, width: buttonSize.width, height: buttonSize.height)
        newButton.frame = NSRect(x: sidebarButton.frame.minX - Space.xs - buttonSize.width, y: y, width: buttonSize.width, height: buttonSize.height)
        // Keep the title centred: reserve the same room on both sides.
        let reserve = max(leadingReserve, bounds.width - newButton.frame.minX + Space.s)
        let titleHeight: CGFloat = 16
        titleLabel.frame = NSRect(x: reserve, y: ((bounds.height - titleHeight) / 2).rounded(), width: max(0, bounds.width - reserve * 2), height: titleHeight)
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        if event.clickCount == 2 {
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize": window.performMiniaturize(nil)
            case "None": break
            default: window.performZoom(nil)
            }
        } else {
            window.performDrag(with: event)
        }
    }
}

/// The strip under the editor: settings, the running statistic, export.
@MainActor
final class FooterView: NSView {
    static let height: CGFloat = 36

    let settingsButton = IconButton(symbol: "gearshape", label: "Settings", shortcut: "⌘,")
    let exportButton = IconButton(symbol: "square.and.arrow.up", label: "Export")
    let statButton = NSButton(title: "", target: nil, action: nil)
    let statMenuButton = IconButton(symbol: "chevron.down", label: "Choose Statistic", pointSize: 9, weight: .semibold)

    private var statLabel = ""
    private var statValue = ""
    private var flashMessage: (text: String, kind: MessageKind)?
    private var flashTask: Task<Void, Never>?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        statButton.isBordered = false
        statButton.setButtonType(.momentaryChange)
        statButton.toolTip = "Copy"
        (statButton.cell as? NSButtonCell)?.lineBreakMode = .byTruncatingMiddle
        addSubview(settingsButton)
        addSubview(statButton)
        addSubview(statMenuButton)
        addSubview(exportButton)
        refresh()
    }

    required init?(coder: NSCoder) {
        fatalError("FooterView is created in code")
    }

    /// e.g. label "Total", value "1,259.3". An empty value shows a dash.
    func setStat(label: String, value: String) {
        guard label != statLabel || value != statValue else { return }
        statLabel = label
        statValue = value
        refresh()
    }

    /// The statistic as plain text, e.g. "Total: 1,259.3"; nil when there is nothing to total.
    var statText: String? { statValue.isEmpty ? nil : "\(statLabel): \(statValue)" }
    var statValueText: String { statValue }

    /// Briefly replaces the statistic with a message such as “Copied 42”. VoiceOver hears it too.
    func flash(_ message: String, _ kind: MessageKind = .success) {
        flashMessage = (message, kind)
        refresh()
        AccessibilityNotification.Announcement(message).post()
        flashTask?.cancel()
        flashTask = Task { [weak self] in
            try? await Task.sleep(for: kind == .success ? Timing.success : Timing.failure)
            guard !Task.isCancelled else { return }
            self?.endFlash()
        }
    }

    private func endFlash() {
        flashMessage = nil
        flashTask = nil
        refresh()
    }

    private func refresh() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingMiddle
        let title = NSMutableAttributedString()
        if let flashMessage {
            let symbol = NSTextAttachment()
            symbol.image = NSImage(systemSymbolName: flashMessage.kind.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold).applying(.init(paletteColors: [flashMessage.kind.tint.ns])))
            title.append(NSAttributedString(attachment: symbol))
            title.append(NSAttributedString(string: "  " + flashMessage.text, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor]))
        } else {
            title.append(NSAttributedString(string: statLabel + ":  ", attributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor]))
            title.append(NSAttributedString(string: statValue.isEmpty ? "–" : statValue, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium),
                .foregroundColor: statValue.isEmpty ? NSColor.secondaryLabelColor : NSColor.labelColor]))
        }
        title.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: title.length))
        statButton.attributedTitle = title
        statButton.setAccessibilityLabel(flashMessage?.text ?? "\(statLabel): \(statValue.isEmpty ? "nothing to total" : statValue)")
        statButton.setAccessibilityHelp("Copies it")
        statMenuButton.isHidden = flashMessage != nil
        needsLayout = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill(using: .sourceOver)
    }

    override func layout() {
        super.layout()
        let buttonSize = NSSize(width: Measure.hitArea, height: Measure.hitArea)
        let y = ((bounds.height - buttonSize.height) / 2).rounded()
        settingsButton.frame = NSRect(x: Space.s, y: y, width: buttonSize.width, height: buttonSize.height)
        exportButton.frame = NSRect(x: bounds.width - Space.s - buttonSize.width, y: y, width: buttonSize.width, height: buttonSize.height)

        let chevronWidth: CGFloat = statMenuButton.isHidden ? 0 : 20
        let available = max(40, bounds.width - 2 * (buttonSize.width + 22) - chevronWidth)
        let wanted = ceil(statButton.attributedTitle.size().width) + 12
        let width = min(wanted, available)
        let x = ((bounds.width - width - chevronWidth) / 2).rounded()
        statButton.frame = NSRect(x: x, y: y, width: width, height: buttonSize.height)
        statMenuButton.frame = NSRect(x: x + width - 2, y: y + 4, width: 20, height: 20)
    }
}

/// Lays out the window: optional sidebar on the left; top strip, editor and footer on the right.
@MainActor
final class RootView: NSView {
    static let sidebarWidth: CGFloat = 210

    let sidebar: NSView
    let topBar: TopBarView
    let editor: NSView
    let footer: FooterView
    /// A notice between the page and the footer, so the text above it does not move.
    private(set) var notice: NSHostingController<AnyView>?
    var sidebarVisible = false {
        didSet {
            sidebar.isHidden = !sidebarVisible
            topBar.leadingReserve = sidebarVisible ? Space.l : 78
            needsLayout = true
        }
    }

    override var isFlipped: Bool { true }

    init(sidebar: NSView, topBar: TopBarView, editor: NSView, footer: FooterView) {
        self.sidebar = sidebar
        self.topBar = topBar
        self.editor = editor
        self.footer = footer
        super.init(frame: .zero)
        addSubview(editor)
        addSubview(topBar)
        addSubview(footer)
        addSubview(sidebar)
        sidebar.isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("RootView is created in code")
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
    }

    func setNotice(_ view: (some View)?) {
        notice?.view.removeFromSuperview()
        notice = view.map { NSHostingController(rootView: AnyView($0.padding(Space.s).familyTint())) }
        if let notice {
            notice.sizingOptions = []
            notice.safeAreaRegions = []
            addSubview(notice.view)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // Full width in a roomy window; in a narrow one the sidebar gives way to the editor.
        let side = sidebarVisible ? min(Self.sidebarWidth, max(150, (bounds.width * 0.4).rounded())) : 0
        sidebar.frame = NSRect(x: 0, y: 0, width: side, height: bounds.height)
        let width = bounds.width - side
        topBar.frame = NSRect(x: side, y: 0, width: width, height: TopBarView.height)
        footer.frame = NSRect(x: side, y: bounds.height - FooterView.height, width: width, height: FooterView.height)
        let noticeHeight = notice.map { ceil($0.sizeThatFits(in: NSSize(width: width, height: 200)).height) } ?? 0
        notice?.view.frame = NSRect(x: side, y: footer.frame.minY - noticeHeight, width: width, height: noticeHeight)
        editor.frame = NSRect(x: side, y: TopBarView.height, width: width,
                              height: max(0, bounds.height - TopBarView.height - FooterView.height - noticeHeight))
    }
}
