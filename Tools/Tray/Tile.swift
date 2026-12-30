import AppKit
import QuickLookThumbnailing

/// One waiting thing: its picture, its name, and a cross when the pointer is over it.
final class Tile: NSView {
    static let size = NSSize(width: 78, height: 84)
    private(set) var item: Item
    var begin: (Tile, NSEvent) -> Void = { _, _ in }
    var open: (Tile) -> Void = { _ in }
    var remove: (Tile) -> Void = { _ in }
    /// Its picture is ready.
    var pictured: () -> Void = {}
    var makeMenu: (Tile) -> NSMenu? = { _ in nil }

    let picture = NSImageView(frame: NSRect(x: 15, y: 5, width: 48, height: 48))
    private let label = NSTextField(wrappingLabelWithString: "")
    private let cross = RoundButton("xmark", size: 18, label: "Remove")
    private let badge = NSImageView(frame: NSRect(x: 49, y: 39, width: 17, height: 17))
    private var hasPicture = false
    private(set) var isMissing = false

    var isHovered = false { didSet { show() } }
    var isPressed = false { didSet { show() } }
    /// On its way out, held by the pointer.
    var isLeaving = false { didSet { show() } }
    var isFocused = false { didSet { show() } }

    override var isFlipped: Bool { true }

    init(_ item: Item) {
        self.item = item
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.imageAlignment = .alignBottom
        picture.unregisterDraggedTypes()
        label.font = .systemFont(ofSize: 11)
        label.alignment = .center
        label.maximumNumberOfLines = 2
        label.lineBreakMode = .byClipping
        label.isSelectable = false
        label.frame = NSRect(x: 0, y: 56, width: Self.size.width, height: 28)
        badge.image = NSImage(systemSymbolName: "questionmark.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold).applying(.init(paletteColors: [.black, NSColor(srgbRed: 0.949, green: 0.757, blue: 0.306, alpha: 1)])))
        cross.frame.origin = NSPoint(x: Self.size.width - 20, y: 2)
        cross.press = { [weak self] in self.map { $0.remove($0) } }
        [picture, label, badge, cross].forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: "Remove") { [weak self] in self.map { $0.remove($0) }; return true },
            NSAccessibilityCustomAction(name: "Show Menu") { [weak self] in self?.showMenu(); return true },
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        update(item)
    }
    required init?(coder: NSCoder) { nil }

    func update(_ new: Item) {
        let isNew = !hasPicture || new != item
        item = new
        isMissing = new.isMissing
        let isText = if case .text = new.thing { true } else { false }
        label.stringValue = Self.fitted(new.name, width: label.frame.width - 8, font: label.font!, keepsEnd: !isText)
        if isMissing {
            // One line for the name, one for what's wrong.
            let lines = label.stringValue.split(separator: "\n")
            label.stringValue = (lines.count > 1 ? lines[0] + "…" : lines[0]) + "\nNot found"
        }
        toolTip = isMissing ? "Can’t find “\(new.name)”" : new.name
        setAccessibilityLabel(isMissing ? "\(new.name), can’t be found" : new.name)
        if isNew { loadPicture() }
        show()
    }

    /// Looks for the file again. It may have been deleted, or its disk plugged back in.
    func recheck() { if case .file = item.thing, item.isMissing != isMissing { hasPicture = false; update(item) } }

    /// Two lines, broken between words. The second keeps its end, which holds
    /// the number, the time or the kind.
    static func fitted(_ name: String, width: CGFloat, font: NSFont, keepsEnd: Bool = true) -> String {
        func fits(_ text: some StringProtocol) -> Bool { (String(text) as NSString).size(withAttributes: [.font: font]).width <= width }
        if fits(name) { return name }
        var most = name.startIndex
        while most < name.endIndex, fits(name[...most]) { most = name.index(after: most) }
        // After the last space or mark that fits, or wherever it runs out if that would leave the line nearly empty.
        var cut = most
        if name[most] != " ", let mark = name[..<most].lastIndex(where: { " -_".contains($0) }), name.distance(from: name.startIndex, to: mark) >= 4 { cut = name.index(after: mark) }
        let first = name[..<cut].trimmingCharacters(in: .whitespaces), rest = Array(name[cut...].trimmingCharacters(in: .whitespaces))
        if fits(String(rest)) { return first + "\n" + String(rest) }
        var keep = rest.count - 1
        guard keepsEnd else {
            while keep > 2, !fits(String(rest.prefix(keep)) + "…") { keep -= 1 }
            return first + "\n" + String(rest.prefix(keep)).trimmingCharacters(in: .whitespaces) + "…"
        }
        while keep > 2, !fits("…" + String(rest.suffix(keep))) { keep -= 1 }
        return first + "\n…" + String(rest.suffix(keep)).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
    }

    private func loadPicture() {
        hasPicture = true
        if let symbol = item.symbol {
            picture.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 26, weight: .regular).applying(.init(paletteColors: [.white])))
            if item.thing == .arriving, !Look.isCalm { picture.addSymbolEffect(.pulse, options: .repeating) } else { picture.removeAllSymbolEffects() }
            return
        }
        picture.removeAllSymbolEffects()
        guard let url = item.url else {
            if picture.image == nil { picture.image = NSWorkspace.shared.icon(for: .data) }
            return
        }
        picture.image = NSWorkspace.shared.icon(forFile: url.path)
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 48, height: 48), scale: 2, representationTypes: .thumbnail)
        let id = item.id
        Task { [weak self] in
            guard let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request), let self, item.id == id else { return }
            let whole = made.cgImage, size = NSSize(width: CGFloat(whole.width) / 2, height: CGFloat(whole.height) / 2)
            picture.image = NSImage(size: size, flipped: false) { @Sendable rect in
                NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).addClip()
                NSGraphicsContext.current?.cgContext.draw(whole, in: rect)
                return true
            }
            pictured()
        }
    }

    private func show() {
        let fill: CGFloat = isPressed ? 0.2 : isHovered || isFocused ? 0.12 : 0
        CATransaction.begin()
        // Answers at once, leaves softly.
        CATransaction.setAnimationDuration(fill > 0 ? 0 : 0.1)
        layer?.backgroundColor = NSColor(white: 1, alpha: isLeaving ? 0 : fill).cgColor
        layer?.borderWidth = isFocused ? 2 : 0
        layer?.borderColor = Look.orange.cgColor
        CATransaction.commit()
        cross.isHidden = !isHovered || isLeaving || isPressed
        badge.isHidden = !isMissing
        picture.alphaValue = isLeaving ? 0.3 : isMissing ? 0.4 : 1
        label.alphaValue = isLeaving ? 0.3 : isMissing || item.thing == .arriving ? 0.65 : 1
        label.textColor = .white
    }

    /// Briefly larger, to say it's already here.
    func pulse() {
        if !Look.isCalm, let layer {
            let grow = CAKeyframeAnimation(keyPath: "transform")
            grow.values = [CATransform3DIdentity, about(scale: 1.12), CATransform3DIdentity]
            grow.duration = 0.3
            layer.add(grow, forKey: "pulse")
        }
        isHovered = true
        Task { try? await Task.sleep(for: .milliseconds(450)); isHovered = false }
    }

    // MARK: Pointer

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === cross && !cross.isHidden ? cross : self
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseEntered(with event: NSEvent) { recheck(); isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    private var down: NSPoint?
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { return showMenu(event) }
        down = event.locationInWindow
        isPressed = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let down, hypot(event.locationInWindow.x - down.x, event.locationInWindow.y - down.y) > 4 else { return }
        self.down = nil
        isPressed = false
        recheck()
        begin(self, event)
    }
    override func mouseUp(with event: NSEvent) {
        isPressed = false
        guard down != nil else { return }
        down = nil
        if event.clickCount == 2 { open(self) }
    }
    override func rightMouseDown(with event: NSEvent) { showMenu(event) }
    private func showMenu(_ event: NSEvent? = nil) {
        recheck()
        guard let menu = makeMenu(self) else { return }
        isPressed = true
        if let event { NSMenu.popUpContextMenu(menu, with: event, for: self) } else { menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.maxY), in: self) }
        isPressed = false
    }
    override func accessibilityPerformPress() -> Bool { open(self); return true }
}

extension NSView {
    /// Scaled and turned about the middle, then moved. AppKit keeps a layer's anchor in its corner and puts it back if changed.
    func about(scale: CGFloat, turn: CGFloat = 0, by move: NSPoint = .zero) -> CATransform3D {
        var made = CATransform3DMakeTranslation(-bounds.midX, -bounds.midY, 0)
        made = CATransform3DConcat(made, CATransform3DMakeRotation(turn, 0, 0, 1))
        made = CATransform3DConcat(made, CATransform3DMakeScale(scale, scale, 1))
        return CATransform3DConcat(made, CATransform3DMakeTranslation(bounds.midX + move.x, bounds.midY + move.y, 0))
    }
    func animate(fade: (CGFloat, CGFloat), transform: (CATransform3D, CATransform3D)?, time: Double, _ timing: CAMediaTimingFunction, delay: Double = 0) {
        let dim = CAKeyframeAnimation(keyPath: "opacity"), group = CAAnimationGroup()
        // Falling in, it's seen most of the way.
        dim.values = [fade.0, fade.0, fade.1]
        dim.keyTimes = [0, fade.1 > 0 || transform == nil ? 0 : 0.6, 1]
        group.animations = [dim]
        if let transform {
            let move = CABasicAnimation(keyPath: "transform")
            (move.fromValue, move.toValue) = (transform.0, transform.1)
            group.animations?.append(move)
        }
        group.duration = time
        group.timingFunction = timing
        group.beginTime = CACurrentMediaTime() + delay
        group.fillMode = .both
        // One that ends invisible stays so until the view is taken away.
        group.isRemovedOnCompletion = fade.1 > 0
        layer?.add(group, forKey: "travel")
    }
    func stopArriving() { layer?.removeAnimation(forKey: "travel") }
}

enum Look {
    static let orange = NSColor(srgbRed: 0.949, green: 0.416, blue: 0.247, alpha: 1)
    static var isCalm: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var hasMoreContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
}

/// A small round button that works in a window without the keyboard.
final class RoundButton: NSView {
    var press: () -> Void = {}
    private let symbol = NSImageView()
    private var isHovered = false { didSet { show() } }
    private var isPressed = false { didSet { show() } }

    init(_ name: String, size: CGFloat, label: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        layer?.cornerRadius = size / 2
        symbol.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size * 0.42, weight: .bold))
        symbol.contentTintColor = .white
        symbol.frame = bounds
        addSubview(symbol)
        toolTip = label
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        show()
    }
    required init?(coder: NSCoder) { nil }
    private func show() {
        layer?.backgroundColor = NSColor(white: isPressed ? 0.6 : isHovered ? 0.48 : 0.3, alpha: 1).cgColor
        layer?.borderWidth = Look.hasMoreContrast ? 1 : 0
        layer?.borderColor = .white
    }
    override func hitTest(_ point: NSPoint) -> NSView? { !isHidden && frame.insetBy(dx: -4, dy: -4).contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { isPressed = true }
    override func mouseDragged(with event: NSEvent) { isPressed = isInside(event) }
    override func mouseUp(with event: NSEvent) {
        let acts = isPressed && isInside(event)
        isPressed = false
        if acts { press() }
    }
    private func isInside(_ event: NSEvent) -> Bool { bounds.insetBy(dx: -4, dy: -4).contains(convert(event.locationInWindow, from: nil)) }
    override func accessibilityPerformPress() -> Bool { press(); return true }
}
