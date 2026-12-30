import AppKit
import UniformTypeIdentifiers

/// Everything in the tray that can be touched. The black hole is drawn beneath it, in a window of its own.
final class Shelf: NSView, NSDraggingSource {
    static let round: CGFloat = 132, width: CGFloat = 256
    private static let gap: CGFloat = 6, head: CGFloat = 44, foot: CGFloat = 50

    let store: Store
    /// The size it wants changed.
    var resized: () -> Void = {}
    var close: () -> Void = {}
    /// Something was dropped in.
    var swallowed: () -> Void = {}
    /// How strongly and from where the hole is being pulled, 0 to 1, in this view's window.
    var pulled: (CGFloat, NSPoint?) -> Void = { _, _ in }
    var moveBegan: () -> Void = {}, moved: (NSPoint) -> Void = { _ in }, moveEnded: () -> Void = {}
    /// Tests put their own here, because a real drag needs a real pointer.
    lazy var startDrag: ([NSDraggingItem], NSEvent) -> NSDraggingSession? = { [weak self] in self?.beginDraggingSession(with: $0, event: $1, source: self!) }
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }
    var openItem: (Item) -> Void = { Shelf.open($0) }

    private(set) var tiles: [Item.ID: Tile] = [:]
    private(set) var leaving: [Item] = []
    private(set) var isOver = false
    let cross = RoundButton("xmark", size: 22, label: "Close")
    let title = Words(size: 13, weight: .semibold)
    let grip = Untouchable()
    let all = DragAll()
    let scroll = NSScrollView(), ground = Ground()
    private var notice: String?, noticeEnds: Task<Void, Never>?
    private var landing: NSPoint?
    /// The size it keeps while it closes, so what's inside can fall in without the walls moving.
    var held: NSSize?
    /// The hole's shape right now, in this view. Nothing shows or can be touched outside it. Nil when it has settled.
    var shape: NSBezierPath? {
        didSet {
            guard shape != nil || oldValue != nil else { return }
            needsDisplay = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.mask = shape.map { let mask = CAShapeLayer(); mask.path = $0.cgPath; return mask }
            CATransaction.commit()
        }
    }
    /// On its way out, so clicks go to what's behind.
    var isClosing = false { didSet { if isClosing != oldValue { needsDisplay = true } } }
    /// Shown when the tray was opened from the menu and is waiting for something.
    var hint = false { didSet { sync(animated: false) } }

    init(store: Store) {
        self.store = store
        super.init(frame: NSRect(x: 0, y: 0, width: Self.round, height: Self.round))
        wantsLayer = true
        registerForDraggedTypes(NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) } + [.fileURL, .URL, .string, .png, .tiff])
        grip.wantsLayer = true
        grip.layer?.cornerRadius = 2
        grip.layer?.backgroundColor = NSColor(white: 1, alpha: 0.35).cgColor
        title.alignment = .center
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.hasVerticalScroller = true
        scroll.verticalScroller?.knobStyle = .light
        scroll.horizontalScrollElasticity = .none
        scroll.documentView = ground
        scroll.contentView.postsBoundsChangedNotifications = true
        watching = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.fadeEdges() }
        }
        cross.press = { [weak self] in self?.close() }
        all.begin = { [weak self] in self?.dragOut(self?.store.items ?? [], $0) }
        all.clicked = { [weak self] in self?.all.explain() }
        [scroll, grip, title, cross, all].forEach(addSubview)
        store.changed = { [weak self] in self?.sync(animated: true) }
        store.said = { [weak self] in self?.say($0) }
        store.repeated = { [weak self] in self?.tiles[$0]?.pulse() }
        setAccessibilityElement(false)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        sync(animated: false)
    }
    required init?(coder: NSCoder) { nil }
    private var watching: (any NSObjectProtocol)?
    isolated deinit { watching.map(NotificationCenter.default.removeObserver) }
    override var isFlipped: Bool { true }

    // MARK: Layout

    var isEmpty: Bool { store.items.isEmpty }
    private var rows: Int { (store.items.count + 2) / 3 }
    var wanted: NSSize {
        if let held { return held }
        guard !isEmpty else { return NSSize(width: Self.round, height: Self.round) }
        // Part of the fourth row shows that there is more.
        let seen = rows > 3 ? 3.45 : CGFloat(rows)
        return NSSize(width: Self.width, height: Self.head + seen * (Tile.size.height + Self.gap) + (store.items.count > 1 ? Self.foot : 12))
    }

    func sync(animated: Bool) {
        let items = store.items, animated = animated && window?.isVisible == true
        if !isEmpty { held = nil; wasEmptied = false } else if !tiles.isEmpty { wasEmptied = true }
        if isEmpty, animated, !tiles.isEmpty, notice == nil { held = bounds.size }
        if held != nil {
            notice = nil
            [cross, grip, title, all].forEach { $0.isHidden = true }
            for tile in tiles.values { fall(tile, isTaken: tile.isLeaving) }
            tiles = [:]
            focus = nil
            isHovered = false
            resized()
            return
        }
        title.isHidden = false
        setFrameSize(wanted)
        cross.isHidden = isEmpty && !isHovered
        cross.frame.origin = isEmpty ? NSPoint(x: (bounds.width - 22) / 2, y: 92) : NSPoint(x: 13, y: 13)
        grip.isHidden = isEmpty
        grip.frame = NSRect(x: (bounds.width - 34) / 2, y: 7, width: 34, height: 4)
        title.stringValue = notice ?? (isEmpty ? (hint ? "Drop things here" : "") : Self.count(items))
        title.font = .systemFont(ofSize: notice != nil || isEmpty ? 12 : 13, weight: .semibold)
        title.maximumNumberOfLines = isEmpty ? 3 : 1
        title.frame = isEmpty ? NSRect(x: 18, y: 46, width: bounds.width - 36, height: 46) : NSRect(x: 38, y: 16, width: bounds.width - 76, height: 17)
        if isEmpty {
            let height = title.sizeThatFits(NSSize(width: title.frame.width, height: 60)).height
            title.frame = NSRect(x: 18, y: 49 - height / 2, width: bounds.width - 36, height: height)
        }
        all.isHidden = items.count < 2
        all.frame = NSRect(x: 14, y: bounds.height - 44, width: bounds.width - 28, height: 30)
        scroll.isHidden = isEmpty
        let end = items.count > 1 ? Self.foot : 12
        scroll.frame = NSRect(x: 0, y: Self.head, width: bounds.width, height: max(0, bounds.height - Self.head - end))
        ground.setFrameSize(NSSize(width: bounds.width, height: max(scroll.frame.height, CGFloat(rows) * (Tile.size.height + Self.gap))))
        scroll.verticalScrollElasticity = rows > 3 ? .allowed : .none

        for (id, tile) in tiles where !items.contains(where: { $0.id == id }) {
            tiles[id] = nil
            tile.isHovered = false
            if animated { fall(tile, isTaken: tile.isLeaving) } else { tile.removeFromSuperview() }
        }
        var new: [Tile] = []
        for (index, item) in items.enumerated() {
            let place = place(index, of: items.count)
            if let tile = tiles[item.id] {
                if tile.item != item { tile.update(item) }
                if animated, tile.frame != place, !Look.isCalm { NSAnimationContext.runAnimationGroup { $0.duration = 0.3; $0.timingFunction = .settle; tile.animator().frame = place } } else { tile.frame = place }
                continue
            }
            let tile = Tile(item)
            tile.frame = place
            tile.begin = { [weak self] in self?.dragOut([$0.item], $1) }
            tile.open = { [weak self] in self?.open($0) }
            tile.remove = { [weak self] in self?.store.remove([$0.item.id]) }
            tile.makeMenu = { [weak self] in self?.menu(for: $0) }
            tile.pictured = { [weak self] in self?.fan() }
            tiles[item.id] = tile
            ground.addSubview(tile)
            new.append(tile)
        }
        if animated, let last = new.last { ground.scrollToVisible(last.frame) }
        if !tiles.contains(where: { $0.key == focus }) { focus = nil }
        setAccessibilityChildren((title.stringValue.isEmpty ? [] : [title]) + [cross] + items.compactMap { tiles[$0.id] } + (all.isHidden ? [] : [all]))
        fan()
        needsDisplay = true
        fadeEdges()
        resized()
        // Once the window has its new size, so that they start from where they were let go.
        if animated { for (index, tile) in new.enumerated() { arrive(tile, after: Double(min(index, 6)) * 0.03) } }
    }

    private static func count(_ items: [Item]) -> String {
        let arriving = items.count { $0.thing == .arriving }
        return (items.count == 1 ? "1 item" : "\(items.count) items") + (arriving > 0 ? ", \(arriving) arriving" : "")
    }
    /// Drag All carries small copies of what it would take.
    private func fan() { all.pictures = store.items.compactMap { tiles[$0.id] }.filter { $0.item.thing != .arriving && !$0.isMissing }.prefix(3).compactMap(\.picture.image) }

    /// Rows fade out where there are more of them, instead of being cut.
    private func fadeEdges() {
        scroll.wantsLayer = true
        guard rows > 3 else { scroll.layer?.mask = nil; return }
        let fade = CAGradientLayer(), edge = 24 / scroll.frame.height, seen = scroll.documentVisibleRect
        let above = min(1, max(0, seen.minY / 24)), below = min(1, max(0, (ground.frame.height - seen.maxY) / 24))
        fade.frame = CGRect(origin: .zero, size: scroll.frame.size)
        fade.colors = [NSColor(white: 0, alpha: 1 - above).cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor(white: 0, alpha: 1 - below).cgColor]
        fade.locations = [0, edge as NSNumber, (1 - edge) as NSNumber, 1]
        scroll.layer?.mask = fade
    }

    /// A short single row sits in the middle, floating. Longer ones start from the left.
    private func place(_ index: Int, of count: Int) -> NSRect {
        let step = Tile.size.width + 4
        let across = (bounds.width - CGFloat(min(count, 3)) * step + 4) / 2
        return NSRect(x: across + CGFloat(index % 3) * step, y: CGFloat(index / 3) * (Tile.size.height + Self.gap), width: Tile.size.width, height: Tile.size.height)
    }

    /// Drawn in from where it was let go.
    private func arrive(_ tile: Tile, after delay: Double) {
        let start = landing.flatMap { point in window.map { ground.convert($0.convertPoint(fromScreen: point), from: nil) } }
            ?? NSPoint(x: ground.bounds.midX, y: scroll.documentVisibleRect.midY)
        let far = Look.isCalm ? nil : tile.about(scale: 0.25, turn: -0.5, by: NSPoint(x: start.x - tile.frame.midX, y: start.y - tile.frame.midY))
        tile.animate(fade: (0, 1), transform: far.map { ($0, CATransform3DIdentity) }, time: Look.isCalm ? 0.12 : 0.38, .settle, delay: delay)
    }
    /// Let go of: it spirals away into the dark. What was dropped elsewhere has already left, so it only fades.
    private func fall(_ tile: Tile, isTaken: Bool) {
        tile.isPressed = false
        tile.isHovered = false
        tile.isFocused = false
        tile.stopArriving()
        ground.addSubview(tile, positioned: .below, relativeTo: nil)
        let seen = scroll.documentVisibleRect
        var sink = NSPoint(x: seen.midX - tile.frame.midX, y: seen.midY - tile.frame.midY)
        // One removed by itself only leans towards the middle, or it would cross the others.
        let distance = hypot(sink.x, sink.y)
        if held == nil, distance > 24 { sink = NSPoint(x: sink.x * 24 / distance, y: sink.y * 24 / distance) }
        let far = Look.isCalm || isTaken ? nil : tile.about(scale: 0.1, turn: 1.6, by: sink)
        tile.animate(fade: (1, 0), transform: far.map { (CATransform3DIdentity, $0) }, time: 0.28, CAMediaTimingFunction(name: .easeIn))
        Task { try? await Task.sleep(for: .milliseconds(270)); tile.removeFromSuperview() }
    }

    var corner: CGFloat { wanted.width == Self.round ? Self.round / 2 : 28 }
    override func draw(_ dirtyRect: NSRect) {
        guard !isClosing else { return }
        // Nearly nothing, but enough for the pointer to land on. Fully clear pixels let clicks through.
        NSColor(white: 0, alpha: 0.12).setFill()
        (shape ?? NSBezierPath(roundedRect: bounds, xRadius: corner, yRadius: corner)).fill()
    }

    /// The message has been read.
    var quiet: () -> Void = {}
    /// It held something that has gone, so it closes once it has said why.
    private(set) var wasEmptied = false
    var isSpeaking: Bool { notice != nil }
    /// Closed, so the pointer is no longer over it, though nobody will say so.
    func rest() { isHovered = false; wasEmptied = false; hush() }
    func hush() { noticeEnds?.cancel(); if notice != nil { notice = nil; sync(animated: false) } }
    func say(_ text: String) {
        notice = text
        sync(animated: false)
        NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        noticeEnds?.cancel()
        noticeEnds = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.notice = nil
            self?.sync(animated: true)
            self?.quiet()
        }
    }

    // MARK: Moving

    private var isHovered = false { didSet { cross.isHidden = isEmpty && !isHovered } }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    /// Something that lands under a resting pointer, or scrolls there, is never told the pointer has entered.
    override func mouseMoved(with event: NSEvent) {
        isHovered = true
        let hit = hitTest(superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow)
        for tile in tiles.values { let isOver = hit?.isDescendant(of: tile) == true; if tile.isHovered != isOver { tile.isHovered = isOver } }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    private var grabbed: NSPoint?, isMoving = false
    override func mouseDown(with event: NSEvent) { grabbed = pointer(); isMoving = false }
    override func mouseDragged(with event: NSEvent) {
        guard let grabbed else { return }
        let now = pointer()
        if !isMoving {
            guard hypot(now.x - grabbed.x, now.y - grabbed.y) >= 3 else { return }
            isMoving = true
            moveBegan()
        }
        moved(NSPoint(x: now.x - grabbed.x, y: now.y - grabbed.y))
    }
    override func mouseUp(with event: NSEvent) {
        grabbed = nil
        if isMoving { isMoving = false; moveEnded() }
    }

    // MARK: Dropping in

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let operation = operation(sender)
        isOver = operation != []
        if isOver { pulled(1, sender.draggingLocation) }
        return operation
    }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let operation = operation(sender)
        if operation != [] { pulled(1, sender.draggingLocation) }
        return operation
    }
    private func operation(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard leaving.isEmpty else { return [] }
        let offered = sender.draggingSourceOperationMask
        // Generic first: nothing is copied, so no green plus.
        return [.generic, .copy, .link].first { offered.contains($0) } ?? []
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { letGo() }
    override func draggingEnded(_ sender: any NSDraggingInfo) { letGo() }
    private func letGo() { if isOver { isOver = false; pulled(0, nil) } }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        hush()
        landing = window?.convertPoint(toScreen: sender.draggingLocation)
        let isTaken = store.take(sender.draggingPasteboard)
        landing = nil
        letGo()
        if isTaken { swallowed() }
        return isTaken
    }

    // MARK: Dragging out

    private func dragOut(_ wanted: [Item], _ event: NSEvent) {
        for item in wanted { tiles[item.id]?.recheck() }
        let ready = wanted.compactMap { item in item.writer.map { (item, $0) } }
        guard !ready.isEmpty else { return say(wanted.first?.thing == .arriving ? "Still arriving" : "Can’t find this file") }
        hush()
        leaving = ready.map(\.0)
        let seen = scroll.documentVisibleRect
        let dragged = ready.map { item, writer in
            let new = NSDraggingItem(pasteboardWriter: writer)
            // From where its picture is, or from Drag All if it's scrolled out of sight.
            var from = all.frame.insetBy(dx: (all.frame.width - 48) / 2, dy: -9)
            if let tile = tiles[item.id], seen.intersects(tile.frame) { from = convert(tile.picture.frame, from: tile) }
            new.setDraggingFrame(from, contents: tiles[item.id]?.picture.image ?? NSImage())
            return new
        }
        for item in leaving { tiles[item.id]?.isLeaving = true }
        guard let session = startDrag(dragged, event) else { return }
        session.draggingFormation = ready.count > 1 ? .pile : .none
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Into Mantel's own windows too, such as a note in Abacus. The tray itself refuses what is leaving it.
        // The destination picks, as with a drag from Finder. What only the tray has can't be moved.
        return leaving.contains(where: \.isOurs) ? [.copy, .generic, .link] : [.copy, .move, .generic, .link]
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) { finishDrag(operation) }
    func finishDrag(_ operation: NSDragOperation) {
        let gone = leaving
        leaving = []
        if operation != [] {
            store.finish(Set(gone.map(\.id)))
            let lost = store.items.count { tiles[$0.id]?.isMissing == true }
            if gone.count > 1, lost > 0 { say(lost == 1 ? "1 file can’t be found" : "\(lost) files can’t be found") }
        } else { for item in gone { tiles[item.id]?.isLeaving = false; tiles[item.id]?.isHovered = false } }
    }

    // MARK: Acting on one

    static func open(_ item: Item) {
        switch item.thing {
        case .file: item.url.map { _ = NSWorkspace.shared.open($0) }
        case .link(let url): NSWorkspace.shared.open(url)
        default: break
        }
    }
    private func open(_ tile: Tile) {
        tile.recheck()
        if tile.isMissing { return say("Can’t find this file") }
        if case .text = tile.item.thing { return copy(tile.item) }
        openItem(tile.item)
    }
    private func copy(_ item: Item) {
        guard let writer = item.writer else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([writer])
        say("Copied")
    }
    func menu(for tile: Tile) -> NSMenu? {
        let menu = NSMenu(), item = tile.item
        func add(_ title: String, _ act: @escaping () -> Void) { menu.addItem(Action.item(title, act)) }
        if !tile.isMissing, item.thing != .arriving {
            if case .text = item.thing {} else { add("Open") { [weak self] in self?.open(tile) } }
            if let url = item.url { add("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
            add("Copy") { [weak self] in self?.copy(item) }
            menu.addItem(.separator())
        }
        add("Remove") { [weak self] in self?.store.remove([item.id]) }
        return menu
    }

    // MARK: Keyboard, only when opened from the menu

    override var acceptsFirstResponder: Bool { true }
    private(set) var focus: Item.ID? {
        didSet {
            oldValue.flatMap { tiles[$0] }?.isFocused = false
            guard let tile = focus.flatMap({ tiles[$0] }) else { return }
            tile.isFocused = true
            ground.scrollToVisible(tile.frame)
            NSAccessibility.post(element: tile, notification: .focusedUIElementChanged)
        }
    }
    func focusFirst() { focus = store.items.first?.id }
    func clearFocus() { focus = nil }
    override func keyDown(with event: NSEvent) {
        let items = store.items, index = items.firstIndex { $0.id == focus }, tile = focus.flatMap { tiles[$0] }
        func go(_ by: Int) {
            guard !items.isEmpty else { return }
            let next = index.map { $0 + by } ?? 0
            if items.indices.contains(next) { focus = items[next].id }
        }
        switch event.specialKey {
        case .leftArrow: go(-1)
        case .rightArrow, .tab: go(1)
        case .backTab: go(-1)
        case .upArrow: go(-3)
        case .downArrow: go(3)
        case .carriageReturn, .enter: tile.map(open)
        case .delete, .deleteForward, .backspace:
            guard let index, let tile else { return }
            store.remove([tile.item.id])
            focus = store.items.isEmpty ? nil : store.items[min(index, store.items.count - 1)].id
        default:
            if event.keyCode == 53 { close() } else { super.keyDown(with: event) }
        }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard (window as? TrayPanel)?.takesKeys == true, event.modifierFlags.contains(.command) else { return false }
        if event.modifierFlags.intersection([.shift, .option, .control]).isEmpty {
            if event.charactersIgnoringModifiers == "c" { focus.flatMap { tiles[$0] }.map { copy($0.item) } }
            if event.charactersIgnoringModifiers == "w" { close() }
        }
        // The rest stops here. Another app is in front, and ⌘Q meant for that one would quit Mantel.
        return true
    }
}

/// Holds the tiles. Presses between them reach the tray, which moves.
final class Ground: NSView {
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}

/// Only looked at. Presses go to what's behind.
final class Untouchable: NSView { override func hitTest(_ point: NSPoint) -> NSView? { nil } }

/// Text that never catches the pointer.
final class Words: NSTextField {
    init(size: CGFloat, weight: NSFont.Weight) {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        textColor = .white
        font = .systemFont(ofSize: size, weight: weight)
        cell?.wraps = true
        lineBreakMode = .byWordWrapping
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Picks up everything at once.
final class DragAll: NSView {
    var begin: (NSEvent) -> Void = { _ in }, clicked: () -> Void = {}
    private let words = Words(size: 12, weight: .medium)
    private var cards: [NSImageView] = [], explained: Task<Void, Never>?
    private var isHovered = false { didSet { show(); spread() } }
    private var isPressed = false { didSet { show() } }
    private var down: NSPoint?
    var pictures: [NSImage] = [] {
        didSet {
            guard pictures != oldValue else { return }
            cards.forEach { $0.removeFromSuperview() }
            // The first one on top.
            cards = pictures.reversed().map { image in
                let card = NSImageView(image: image)
                card.imageScaling = .scaleProportionallyUpOrDown
                card.unregisterDraggedTypes()
                addSubview(card)
                return card
            }
            needsLayout = true
        }
    }
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 15
        words.stringValue = "Drag All"
        words.alignment = .left
        addSubview(words)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Drag All")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        show()
    }
    required init?(coder: NSCoder) { nil }
    private static let fanWidth: CGFloat = 40
    override func layout() {
        super.layout()
        let wide = words.intrinsicContentSize.width, start = (bounds.width - wide - Self.fanWidth - 6) / 2
        words.frame = NSRect(x: start + Self.fanWidth + 6, y: 7.5, width: wide + 4, height: 16)
        spread()
    }
    /// Like a hand of cards, opening a little under the pointer.
    private func spread() {
        let middle = words.frame.minX - 6 - Self.fanWidth / 2, last = CGFloat(cards.count - 1)
        for (index, card) in cards.enumerated() {
            let place = last / 2 - CGFloat(index)
            let frame = NSRect(x: middle - 10 + place * (isHovered ? 11 : 8), y: 5, width: 20, height: 20)
            card.frameCenterRotation = 0
            card.frame = frame
            card.frameCenterRotation = -place * (isHovered ? 12 : 8)
        }
    }
    func explain() {
        words.stringValue = "Drag from here to take them all"
        cards.forEach { $0.isHidden = true }
        words.frame = NSRect(x: (bounds.width - words.intrinsicContentSize.width) / 2, y: 7.5, width: words.intrinsicContentSize.width + 4, height: 16)
        explained?.cancel()
        explained = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            words.stringValue = "Drag All"
            cards.forEach { $0.isHidden = false }
            needsLayout = true
        }
    }
    private func show() { layer?.backgroundColor = NSColor(white: 1, alpha: isPressed ? 0.26 : isHovered ? 0.2 : 0.12).cgColor }
    override func hitTest(_ point: NSPoint) -> NSView? { !isHidden && frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { down = event.locationInWindow; isPressed = true }
    override func mouseDragged(with event: NSEvent) {
        guard let down, hypot(event.locationInWindow.x - down.x, event.locationInWindow.y - down.y) > 4 else { return }
        self.down = nil
        isPressed = false
        begin(event)
    }
    override func mouseUp(with event: NSEvent) { isPressed = false; if down != nil { clicked() }; down = nil }
}

/// A menu item that runs a closure.
final class Action: NSObject {
    private let act: () -> Void
    private init(_ act: @escaping () -> Void) { self.act = act }
    static func item(_ title: String, key: String = "", _ act: @escaping () -> Void) -> NSMenuItem {
        let action = Action(act), item = NSMenuItem(title: title, action: #selector(run), keyEquivalent: key)
        item.target = action
        // The menu item holds on to it. A target alone isn't kept.
        item.representedObject = action
        return item
    }
    @objc private func run() { act() }
}

extension CAMediaTimingFunction {
    static let settle = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
}
