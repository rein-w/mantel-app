import AppKit

struct Spring {
    var value: CGFloat, target: CGFloat, speed: CGFloat = 0
    var response: CGFloat = 0.32, damping: CGFloat = 0.82
    /// How close counts as there: a fraction of a point for places and sizes, less for amounts from 0 to 1.
    let still: CGFloat
    init(_ value: CGFloat, response: CGFloat = 0.32, damping: CGFloat = 0.82, still: CGFloat = 0.1) {
        (self.value, target, self.response, self.damping, self.still) = (value, value, response, damping, still)
    }
    var isResting: Bool { abs(value - target) < still && abs(speed) < still * 10 }
    mutating func jump(_ to: CGFloat) { (value, target, speed) = (to, to, 0) }
    mutating func step(_ time: CGFloat) {
        let pull = 2 * .pi / response
        // Small steps, so a late frame can't throw it.
        for _ in 0..<4 {
            speed += (pull * pull * (target - value) - 2 * damping * pull * speed) * time / 4
            value += speed * time / 4
        }
        if isResting { jump(target) }
    }
}

/// The window that is touched. The hole is a second one beneath it that clicks pass through, glow included.
final class TrayPanel: NSPanel {
    var takesKeys = false
    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }

    init(_ content: NSView, name: String) {
        super.init(contentRect: content.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        contentView = content
        title = name
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        hidesOnDeactivate = false
        canHide = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        allowsToolTipsWhenApplicationIsInactive = true
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .ignoresCycle]
    }
}

final class Tray {
    let store: Store, shelf: Shelf, panel: TrayPanel, glow: TrayPanel, hole: HoleView
    /// The middle of the top edge, on screen. Growing and shrinking happen from here.
    private(set) var anchor = NSPoint.zero
    private(set) var isOpen = false
    /// Opened by a shake, so it leaves again if nothing is dropped.
    private(set) var isPassing = false
    var screens: () -> [NSRect] = { NSScreen.screens.map(\.visibleFrame) }
    var isCalm: () -> Bool = { Look.isCalm }

    private var wide = Spring(Shelf.round), high = Spring(Shelf.round), corner = Spring(Shelf.round / 2)
    private var open = Spring(0, response: 0.3, damping: 0.72, still: 0.002), pull = Spring(0, response: 0.25, damping: 1, still: 0.002), gulp = Spring(0, response: 0.5, damping: 1, still: 0.002)
    private var x = Spring(0, response: 0.3, damping: 0.95), y = Spring(0, response: 0.3, damping: 0.95)
    private var toward: NSPoint?
    /// Which closing this is, so that an earlier one doesn't finish a later one.
    private var closing = 0
    private var link: CADisplayLink?, last: CFTimeInterval = 0
    private static let room = NSSize(width: Shelf.width + HoleView.margin * 2, height: 420 + HoleView.margin * 2)

    init(store: Store) {
        self.store = store
        shelf = Shelf(store: store)
        hole = HoleView(frame: NSRect(origin: .zero, size: Self.room))
        panel = TrayPanel(shelf, name: "Tray")
        glow = TrayPanel(hole, name: "Tray Glow")
        glow.ignoresMouseEvents = true
        glow.setAccessibilityElement(false)
        shelf.resized = { [weak self] in self?.resize() }
        shelf.close = { [weak self] in self?.close() }
        shelf.swallowed = { [weak self] in self?.swallow() }
        shelf.pulled = { [weak self] in self?.lean($0, $1) }
        shelf.quiet = { [weak self] in self?.leaveIfUnused() }
        shelf.moveBegan = { [weak self] in self?.moveBegan() }
        shelf.moved = { [weak self] in self?.move($0) }
        shelf.moveEnded = { [weak self] in self?.settleOnScreen() }
        watching.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settleOnScreen() }
        })
        watching.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.lostKeys() }
        })
        layOut()
    }

    private var watching: [any NSObjectProtocol] = []
    /// Gone at once, with everything it holds kept. For when the tool stops.
    func putAway() {
        leaving?.cancel()
        closing += 1
        isOpen = false
        shelf.hush()
        watching.forEach(NotificationCenter.default.removeObserver)
        watching = []
        panel.removeChildWindow(glow)
        glow.orderOut(nil)
        panel.orderOut(nil)
        // Last, because what comes before may have started it.
        stop()
        store.leave()
    }

    /// The body, at the size it is heading for.
    var frame: NSRect { body(at: NSPoint(x: x.target, y: y.target), shelf.wanted) }
    private func body(at top: NSPoint, _ size: NSSize) -> NSRect { NSRect(x: (top.x - size.width / 2).rounded(), y: (top.y - size.height).rounded(), width: size.width, height: size.height) }

    // MARK: Coming and going

    func open(beside point: NSPoint) { stay(); appear(Self.place(shelf.wanted, beside: point, in: screen(at: point)), isPassing: true) }
    func open(under point: NSPoint) {
        stay()
        let size = shelf.wanted
        appear(Self.clamp(NSRect(x: point.x - size.width / 2, y: point.y - 8 - size.height, width: size.width, height: size.height), in: screen(at: point)), isPassing: false)
        panel.takesKeys = true
        panel.makeKey()
        panel.makeFirstResponder(shelf)
        shelf.focusFirst()
    }

    /// Called back while it was closing: small again, and nothing left over from before.
    private func stay() {
        leaving?.cancel()
        if shelf.held != nil { shelf.held = nil; shelf.sync(animated: false) }
    }
    /// Another window took the keyboard, so typing must not reach the tray any more.
    private func lostKeys() { panel.takesKeys = false; shelf.clearFocus() }

    private func appear(_ place: NSRect, isPassing: Bool) {
        hole.isStill = isCalm()
        self.isPassing = isPassing
        let isNew = !isOpen
        isOpen = true
        shelf.hint = !isPassing
        if !panel.isVisible {
            x.jump(place.midX); y.jump(place.maxY)
            jumpToSize()
            open.jump(isCalm() ? 1 : 0)
            panel.alphaValue = 0
            layOut()
            glow.alphaValue = isCalm() ? 0 : 1
            glow.orderFrontRegardless()
            panel.orderFrontRegardless()
            if glow.parent == nil { panel.addChildWindow(glow, ordered: .below) }
        }
        if isNew { fade(to: 1, 0.14) }
        (open.response, open.damping) = (0.3, 0.72)
        open.target = 1
        glide(to: place)
    }

    /// Puts it all away. Bring Back returns it.
    func close() {
        shelf.hush()
        store.remove(Set(store.items.map(\.id)))
        vanish()
    }

    private func vanish() {
        guard isOpen else { return }
        isOpen = false
        shelf.clearFocus()
        let hadKeys = panel.isKeyWindow
        panel.takesKeys = false
        // The only way to give the keyboard back at once is to leave, so it leaves and returns without it.
        if hadKeys { panel.orderOut(nil); panel.orderFrontRegardless(); if glow.parent == nil { panel.addChildWindow(glow, ordered: .below) } }
        // With movement, the closing walls hide what's inside.
        if isCalm() { fade(to: 0, 0.22) }
        // Slower than it opened, so what's inside is seen falling in.
        (open.response, open.damping) = (0.5, 1)
        lean(0, nil)
        run()
        closing += 1
        let id = closing
        // What's inside starts falling first, then the walls follow.
        if !isCalm() { Task { try? await Task.sleep(for: .milliseconds(60)); if !isOpen, closing == id { open.target = 0; run() } } }
        Task {
            try? await Task.sleep(for: .milliseconds(isCalm() ? 240 : 460))
            guard !isOpen, closing == id else { return }
            stop()
            panel.removeChildWindow(glow)
            glow.orderOut(nil)
            panel.orderOut(nil)
            shelf.held = nil
            shelf.rest()
            shelf.sync(animated: false)
            jumpToSize()
        }
    }

    private func fade(to value: CGFloat, _ time: TimeInterval) {
        NSAnimationContext.runAnimationGroup {
            $0.duration = time
            panel.animator().alphaValue = value
            if isCalm() { glow.animator().alphaValue = value }
        }
    }

    /// The button was let go after a shake.
    func dragEnded() {
        lean(0, nil)
        guard isPassing else { return }
        // The drop itself comes a moment later.
        leaving?.cancel()
        leaving = Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { leaveIfUnused() }
        }
    }
    private var leaving: Task<Void, Never>?
    private func leaveIfUnused() { if isOpen, isPassing || shelf.wasEmptied, shelf.isEmpty, !shelf.isOver, !shelf.isSpeaking { vanish() } }

    /// Shaken again while it's open: it comes over, unless it's already there.
    func call(to point: NSPoint) {
        leaving?.cancel()
        guard isOpen else { return open(beside: point) }
        guard !frame.insetBy(dx: -40, dy: -40).contains(point) else { return }
        glide(to: Self.place(shelf.wanted, beside: point, in: screen(at: point)))
    }

    // MARK: Size

    private func resize() {
        guard panel.isVisible else { return }
        if shelf.held != nil { return vanish() }
        let size = shelf.wanted
        // The touchable window takes its new size at once. The hole flows after it.
        (wide.target, high.target, corner.target) = (size.width, size.height, shelf.corner)
        if isCalm() { jumpToSize() }
        settleOnScreen()
        layOut()
        run()
    }
    private func jumpToSize() {
        let size = shelf.wanted
        wide.jump(size.width); high.jump(size.height); corner.jump(shelf.corner)
    }
    private func swallow() { gulp.value = isCalm() ? 0 : 1; gulp.target = 0; gulp.speed = 0; isPassing = false; run(); if !isOpen { stay(); appear(frame, isPassing: false); shelf.hint = false } }

    /// Something dragged nearby. The hole reaches for it before it arrives.
    func near(_ point: NSPoint) {
        guard isOpen, !shelf.isOver, shelf.leaving.isEmpty else { return }
        leaving?.cancel()
        let body = frame, dx = max(body.minX - point.x, 0, point.x - body.maxX), dy = max(body.minY - point.y, 0, point.y - body.maxY)
        lean(0.7 * max(0, 1 - hypot(dx, dy) / 180), panel.convertPoint(fromScreen: point))
    }
    private func lean(_ much: CGFloat, _ from: NSPoint?) {
        // Leaning is movement, so with Reduce Motion it only brightens a little.
        pull.target = isCalm() ? much * 0.25 : much
        if let from { toward = panel.convertPoint(toScreen: from) }
        run()
    }

    // MARK: Place

    private var movedFrom = NSPoint.zero
    private func moveBegan() {
        movedFrom = NSPoint(x: x.value, y: y.value)
        x.jump(x.value); y.jump(y.value)
        leaving?.cancel()
        isPassing = false
    }
    private func move(_ by: NSPoint) {
        x.jump(movedFrom.x + by.x); y.jump(movedFrom.y + by.y)
        layOut()
    }
    private func settleOnScreen() {
        guard panel.isVisible else { return }
        let now = frame
        glide(to: Self.clamp(now, in: screen(at: NSPoint(x: now.midX, y: now.midY))))
    }
    private func glide(to place: NSRect) {
        x.target = place.midX; y.target = place.maxY
        if isCalm() { x.jump(x.target); y.jump(y.target); layOut() }
        run()
    }

    /// The display under a point, or the nearest one.
    private func screen(at point: NSPoint) -> NSRect {
        let far = { (r: NSRect) in hypot(max(r.minX - point.x, 0, point.x - r.maxX), max(r.minY - point.y, 0, point.y - r.maxY)) }
        return screens().min { far($0) < far($1) } ?? .zero
    }
    static let edge: CGFloat = 8
    static func clamp(_ rect: NSRect, in screen: NSRect) -> NSRect {
        let s = screen.insetBy(dx: edge, dy: edge)
        return NSRect(x: max(s.minX, min(rect.minX, s.maxX - rect.width)), y: min(s.maxY - rect.height, max(rect.minY, s.minY)), width: rect.width, height: rect.height)
    }
    /// Beside the pointer, on whichever side has room.
    static func place(_ size: NSSize, beside point: NSPoint, in screen: NSRect) -> NSRect {
        let right = point.x + 36
        let left = right + size.width <= screen.maxX - edge ? right : point.x - 36 - size.width
        return clamp(NSRect(x: left, y: point.y - size.height / 2, width: size.width, height: size.height), in: screen)
    }

    // MARK: Frames

    private func layOut() {
        let top = NSPoint(x: x.value, y: y.value), touch = body(at: top, shelf.wanted)
        if panel.frame != touch { panel.setFrame(touch, display: true) }
        let room = NSRect(x: (top.x - Self.room.width / 2).rounded(), y: (top.y + HoleView.margin - Self.room.height).rounded(), width: Self.room.width, height: Self.room.height)
        if glow.frame != room { glow.setFrame(room, display: false) }
        // While it grows or closes, what's inside shows only as far as the hole reaches.
        let scale = min(1, max(0, open.value)), size = NSSize(width: wide.value * scale, height: high.value * scale)
        let isWhole = [wide, high, open].allSatisfy(\.isResting) && open.value == 1
        if isWhole { shelf.shape = nil; shelf.isClosing = false } else {
            let seen = NSRect(x: (touch.width - size.width) / 2, y: (high.value - size.height) / 2, width: size.width, height: size.height)
            // The hole rounds off as it shrinks.
            let most = min(size.width, size.height) / 2, round = min(corner.value * scale + (1 - scale) * most, most)
            shelf.isClosing = !isOpen
            shelf.shape = NSBezierPath(roundedRect: seen, xRadius: round, yRadius: round)
        }
        let shown = CGRect(x: (Self.room.width - wide.value) / 2, y: Self.room.height - HoleView.margin - high.value, width: wide.value, height: high.value)
        hole.state = HoleState(body: shown, corner: min(corner.value, min(wide.value, high.value) / 2), open: max(0, open.value), pull: max(0, pull.value),
                               toward: toward.map { CGPoint(x: $0.x - room.minX, y: $0.y - room.minY) }, gulp: max(0, gulp.value))
    }
    private func run() {
        guard link == nil, panel.isVisible else { return }
        last = 0
        link = shelf.displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }
    private func stop() { link?.invalidate(); link = nil }
    @objc private func tick(_ link: CADisplayLink) {
        defer { last = link.timestamp }
        guard last > 0 else { return }
        step(min(link.timestamp - last, 1.0 / 30))
        if isResting { stop() }
    }
    var isResting: Bool { [wide, high, corner, open, pull, gulp, x, y].allSatisfy(\.isResting) }
    func step(_ time: CGFloat) {
        wide.step(time); high.step(time); corner.step(time); open.step(time); pull.step(time); gulp.step(time); x.step(time); y.step(time)
        layOut()
    }
}
