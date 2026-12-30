// In-process test rig: pretend mouse, pretend drags, pictures. Test builds only, never ship it.
//
//   Rig.start()                          first; from top-level code or @main, NOT inside a Task (see settle)
//   let mouse = Pointer(window: panel)
//   mouse.click(button); mouse.move(to: NSPoint(x: 40, y: 20)); film.shoot("Hover", panel)
//   Rig.finish()                         prints the summary and exits: 0 passed, 1 failed, 3 time limit
//
// REAL here: hit testing, NSWindow.sendEvent routing, gesture recognisers, controls, layout, drawing, animations.
// SIMULATED (AppKit or the WindowServer does these only for a physical mouse): hover and cursor events, moving the
// window, drags in and out, pop-up menus. Each place says how. To do so the rig replaces a few AppKit methods in this process.

import AppKit
import ObjectiveC
import Synchronization

// MARK: - Run, check, wait

private nonisolated let lastStep = Mutex("start")

enum Rig {
    /// Where the pretend pointer is, on screen. NSEvent.mouseLocation returns it while it is set.
    fileprivate(set) static var mouse: NSPoint?
    fileprivate(set) static var isPressed = false
    /// The cursor the app last set. The real one is never changed.
    fileprivate(set) static var cursor: NSCursor = .arrow
    /// The last pop-up menu the app opened. It is recorded, not shown.
    fileprivate(set) static var menu: NSMenu?
    /// The drag the app started, until it ends; `lastDragOut` stays afterwards.
    fileprivate(set) static var dragOut: DragOut?
    fileprivate(set) static var lastDragOut: DragOut?
    fileprivate static weak var pointer: Pointer?
    fileprivate static weak var dragIn: FakeDrag?
    fileprivate static var boards: [NSPasteboard] = []
    /// Kept to the end: AppKit logs an error when a session that never really ran goes away.
    fileprivate static var sessions: [NSDraggingSession] = []
    fileprivate static var wantedAlpha: [ObjectIdentifier: CGFloat] = [:]
    fileprivate static var cursorRects: [(NSRect, NSCursor)]?
    /// The drag whose promised files may be asked for now.
    fileprivate static var promising: FakeDrag?
    private static var passed = 0, failures: [String] = [], notes: [String] = [], hasStarted = false

    static func start(limit: Double = 45) {
        guard !hasStarted else { return }
        hasStarted = true
        setvbuf(stdout, nil, _IOLBF, 0)
        // Off the main thread, so that it also ends a run stuck in a nested event loop.
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + limit) { @Sendable in
            let text = "TIME LIMIT of \(limit) s, after: \(lastStep.withLock { $0 })\n"
            FileHandle.standardError.write(Data(text.utf8))
            _exit(3)
        }
        replaceAppKit()
        // An app that is prohibited from activating can still have windows, but can't take the focus. No Dock icon either.
        NSApplication.shared.setActivationPolicy(.prohibited)
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { NSApp.deactivate(); check(false, "the test app never activates", "", 0) }
        }
        NSApplication.shared.finishLaunching()
    }

    static func check(_ ok: Bool, _ what: String, _ detail: String, _ line: Int) {
        lastStep.withLock { $0 = what }
        if ok { passed += 1; print("  ok    \(what)") } else {
            failures.append(what)
            print("  FAIL  \(what) (line \(line))\(detail.isEmpty ? "" : ": \(detail)")")
        }
    }

    /// Something that would differ with a physical mouse. Printed once.
    static func note(_ text: String) {
        guard !notes.contains(text) else { return }
        notes.append(text)
        print("  note  \(text)")
    }

    static func finish() -> Never {
        checkUnseen()
        boards.forEach { $0.releaseGlobally() }
        print(failures.isEmpty ? "PASSED \(passed)" : "FAILED \(failures.count) of \(passed + failures.count): " + failures.joined(separator: "; "))
        exit(failures.isEmpty ? 0 : 1)
    }

    /// Asks the WindowServer whether any window of this process can be seen. Needs no permission.
    fileprivate static func checkUnseen() {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[CFString: Any]] ?? []
        for info in all where info[kCGWindowOwnerPID] as? Int32 == getpid() && (info[kCGWindowAlpha] as? Double ?? 1) > 0 {
            guard let box = info[kCGWindowBounds] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: box) else { continue }
            var count: UInt32 = 0
            CGGetDisplaysWithRect(rect, 0, nil, &count)
            // Menu bar items are the app's own business.
            if count > 0, info[kCGWindowLayer] as? Int != 25 { check(false, "the user sees nothing", "a window at \(rect) is visible", 0) }
        }
    }

    static func newBoard() -> NSPasteboard {
        let board = NSPasteboard.withUniqueName()
        boards.append(board)
        return board
    }

    /// Runs the main run loop, without telling the pointer.
    fileprivate static func pump(_ seconds: Double) {
        let end = Date(timeIntervalSinceNow: seconds)
        repeat {
            // Physical mouse events are thrown away: the rig's windows ignore them, and tests must not depend on them.
            let mouse: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .mouseMoved, .mouseEntered, .mouseExited, .cursorUpdate]
            if let event = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true), !mouse.contains(.init(type: event.type)) { NSApp.sendEvent(event) }
        } while Date.now < end
        CATransaction.flush()
    }
}

/// Records a pass or a fail and carries on.
@discardableResult func expect(_ ok: Bool, _ what: String, _ detail: @autoclosure () -> String = "", line: Int = #line) -> Bool {
    Rig.check(ok, what, ok ? "" : detail(), line)
    return ok
}

/// Runs the run loop so that animations, timers and Tasks go on, then looks again at what is under the resting pointer.
/// From inside a Task or a main-queue block the main queue can't run nested, so Tasks would stand still. That is reported.
func settle(_ seconds: Double = 0.05) {
    final class Flag { var isSet = false }
    let flag = Flag()
    DispatchQueue.main.async { flag.isSet = true }
    let end = Date(timeIntervalSinceNow: seconds)
    repeat {
        Rig.pump(min(0.05, max(0.002, end.timeIntervalSinceNow)))
        Rig.dragIn?.rest()
        Rig.pointer?.look()
    } while Date.now < end
    if !flag.isSet { Rig.check(false, "settle can run Tasks", "call the tests from top-level code, not from a Task or DispatchQueue.main", 0) }
    Rig.checkUnseen()
}

/// Settles until something is true. Better than a fixed time: animations start late on a cold launch.
@discardableResult func settle(until isDone: () -> Bool, atMost seconds: Double = 2) -> Bool {
    let end = Date(timeIntervalSinceNow: seconds)
    while !isDone(), Date.now < end { settle(0.02) }
    return isDone()
}

// MARK: - Places

/// A point in window coordinates, or a view, meaning its centre.
protocol Spot { func point(in window: NSWindow) -> NSPoint }
extension NSPoint: Spot { func point(in window: NSWindow) -> NSPoint { self } }
extension NSView: Spot { func point(in window: NSWindow) -> NSPoint { convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil) } }

private extension NSWindow {
    /// Includes the frame view, whose coordinates are the window's.
    var root: NSView? { contentView?.superview ?? contentView }
    func hit(_ point: NSPoint) -> NSView? { NSRect(origin: .zero, size: frame.size).contains(point) ? root?.hitTest(point) : nil }
}

// MARK: - Pointer

/// Kept in screen coordinates, so a window that moves under it behaves as it should.
/// `to:` is read in window coordinates at the time of the call.
final class Pointer {
    let window: NSWindow
    var modifiers: NSEvent.ModifierFlags = []
    /// Time between the steps of a movement.
    var stepTime = 0.008
    /// After performDrag "a mouseUp may not get sent" (NSWindow.h). Try both: an app must not depend on it.
    var sendsUpAfterWindowDrag = false
    private(set) var isDown = false
    /// True while the window follows the pointer.
    var isMovingWindow: Bool { windowDrag != nil }

    private var at: NSPoint { didSet { Rig.mouse = at } }
    private var windowDrag: (mouse: NSPoint, origin: NSPoint, hasMoved: Bool)?
    private var known: Set<NSTrackingArea> = [], inside: Set<NSTrackingArea> = []
    private var number = 0, clicks = 1, isLooking = false

    init(window: NSWindow) {
        Rig.start()
        self.window = window
        at = NSPoint(x: window.frame.minX - 60, y: window.frame.minY - 60)
        Rig.mouse = at
        Rig.pointer = self
        Rig.pump(0.03)
        look()
    }

    /// In window coordinates.
    var location: NSPoint { window.convertPoint(fromScreen: at) }

    func move(to spot: any Spot, steps: Int = 6) { travel(to: spot, steps) }
    func leave() { travel(to: NSPoint(x: -60, y: -60), 6) }
    func drag(to spot: any Spot, steps: Int = 12) {
        if !isDown { Rig.check(false, "the button is down before drag(to:)", "", 0) }
        travel(to: spot, steps)
    }

    func down(at spot: (any Spot)? = nil) {
        if let spot { move(to: spot) }
        // A view that tracks the mouse in its own loop would never come back, so let go for it and say so.
        press(.leftMouseDown, path: [], isWhole: false)
    }

    /// `outside` is what another app would do with a drag that is let go outside the window; [] is a cancelled drag.
    func up(outside operation: NSDragOperation = []) {
        guard isDown else { return }
        if let drag = Rig.dragOut { isDown = false; Rig.isPressed = false; drag.letGo(outside: operation); look(); return }
        let wasMoving = windowDrag != nil
        windowDrag = nil
        isDown = false; Rig.isPressed = false
        if !wasMoving || sendsUpAfterWindowDrag { window.sendEvent(event(.leftMouseUp)) }
        Rig.pump(0.01)
        look()
    }

    func click(_ spot: (any Spot)? = nil) { if let spot { move(to: spot) }; clicks = 1; press(.leftMouseDown, path: [], isWhole: true) }
    func doubleClick(_ spot: (any Spot)? = nil) {
        click(spot)
        clicks = 2; press(.leftMouseDown, path: [], isWhole: true); clicks = 1
    }
    /// A whole press, drag and release. Use this for views with their own tracking loop (sliders, old mouseDown loops).
    func dragThrough(from spot: any Spot, _ path: [any Spot]) { move(to: spot); press(.leftMouseDown, path: path, isWhole: true) }

    /// SIMULATED: the menu is recorded in Rig.menu instead of shown. Returns it, updated as if about to open.
    @discardableResult func rightClick(_ spot: (any Spot)? = nil) -> NSMenu? {
        if let spot { move(to: spot) }
        Rig.menu = nil
        window.sendEvent(event(.rightMouseDown))
        if Rig.menu == nil { window.sendEvent(event(.rightMouseUp)) } // An open menu swallows it.
        Rig.pump(0.01)
        look()
        return Rig.menu
    }

    // MARK: Press

    private func press(_ type: NSEvent.EventType, path: [any Spot], isWhole: Bool) {
        let point = location
        number += 1
        isDown = true; Rig.isPressed = true
        guard let hit = window.hit(point) else { return Rig.note("a press at \(point) hits nothing in the window: it would go to whatever is behind") }
        if !NSApp.isActive, !window.isKeyWindow, !hit.acceptsFirstMouse(for: event(type)) {
            Rig.note("\(Swift.type(of: hit)) doesn't accept the first mouse: with the app inactive, a real first click may be swallowed")
        }
        // SIMULATED: the WindowServer moves the window; synthesised events never do. Views aren't sent these events.
        if window.isMovable, window.isMovableByWindowBackground, hit.mouseDownCanMoveWindow {
            startWindowDrag()
            path.forEach { travel(to: $0, 12) }
            if isWhole { up() }
            return
        }
        var isInside = true, hasPosted = false, hasRescued = false
        var left = path.map { window.convertPoint(toScreen: $0.point(in: window)) }
        // Fires only if the view runs its own event loop inside mouseDown. It then reads from the app's queue.
        let timer = Timer(timeInterval: isWhole ? 0.03 : 0.5, repeats: true) { [self] _ in
            MainActor.assumeIsolated {
                guard isInside, !hasPosted else { return }
                if isWhole, !left.isEmpty {
                    at = left.removeFirst()
                    NSApp.postEvent(event(.leftMouseDragged), atStart: false)
                } else {
                    if !isWhole { hasRescued = true }
                    hasPosted = true
                    NSApp.postEvent(event(.leftMouseUp), atStart: false)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        window.sendEvent(event(type))
        isInside = false
        timer.invalidate()
        if hasRescued { Rig.check(false, "\(Swift.type(of: hit)) returns from mouseDown", "it runs its own event loop; use click or dragThrough", 0) }
        if hasPosted {
            isDown = false; Rig.isPressed = false
            if let rest = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) { window.sendEvent(rest) }
            Rig.pump(0.01)
            return look()
        }
        Rig.pump(0.01)
        guard isWhole else { return }
        for place in left { travel(toScreen: place, 12) }
        up()
    }

    fileprivate func forgetPress() { isDown = false; Rig.isPressed = false }
    fileprivate func startWindowDrag() { windowDrag = (at, window.frame.origin, false) }

    // MARK: Move

    private func travel(to spot: any Spot, _ steps: Int) { travel(toScreen: window.convertPoint(toScreen: spot.point(in: window)), steps) }
    private func travel(toScreen end: NSPoint, _ steps: Int) {
        let start = at, count = max(1, steps)
        for step in 1...count {
            let part = CGFloat(step) / CGFloat(count)
            learn()
            at = NSPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part)
            if let drag = Rig.dragOut {
                drag.move(to: at) // A drag session takes over: the view gets no more mouseDragged.
            } else if var moving = windowDrag {
                if !moving.hasMoved { NotificationCenter.default.post(name: NSWindow.willMoveNotification, object: window) }
                moving.hasMoved = true
                windowDrag = moving
                window.setFrameOrigin(NSPoint(x: moving.origin.x + at.x - moving.mouse.x, y: moving.origin.y + at.y - moving.mouse.y))
            } else if isDown {
                window.sendEvent(event(.leftMouseDragged))
            } else if window.acceptsMouseMovedEvents, window.hit(location) != nil {
                window.sendEvent(event(.mouseMoved))
            }
            look(hasMoved: true)
            Rig.pump(stepTime)
        }
        look()
    }

    private func event(_ type: NSEvent.EventType) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: location, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                           context: nil, eventNumber: number, clickCount: clicks, pressure: type == .leftMouseUp || type == .rightMouseUp || type == .mouseMoved ? 0 : 1)!
    }

    // MARK: Hover. SIMULATED: finds the tracking areas under the pointer and calls their owners.

    private func areas(in view: NSView) -> [NSTrackingArea] {
        view.isHidden ? [] : view.trackingAreas.filter { !String(describing: Swift.type(of: $0.owner as Any)).contains("ToolTip") } + view.subviews.flatMap(areas)
    }
    private func contains(_ area: NSTrackingArea, _ view: NSView) -> Bool {
        // Like AppKit, a view lying on top doesn't block the areas below it. visibleRect alone can be larger than the view, as views don't clip by default.
        let seen = view.visibleRect.intersection(view.bounds), rect = area.options.contains(.inVisibleRect) ? seen : area.rect.intersection(seen)
        return view.isMousePoint(view.convert(location, from: nil), in: rect)
    }
    private func isActive(_ area: NSTrackingArea, _ view: NSView) -> Bool {
        if area.options.contains(.activeAlways) { return true }
        if area.options.contains(.activeInKeyWindow), window.isKeyWindow { return true }
        if area.options.contains(.activeInActiveApp), NSApp.isActive { return true }
        if area.options.contains(.activeWhenFirstResponder), window.isKeyWindow, window.firstResponder === view { return true }
        Rig.note("\(Swift.type(of: view)) has a tracking area that sleeps while the app is inactive or the window isn't key; use .activeAlways")
        return false
    }
    private func eachArea(_ body: (NSTrackingArea, NSView) -> Void) {
        guard window.isVisible, let root = window.root else { return }
        for area in areas(in: root) { if let view = view(of: area, in: root) { body(area, view) } }
    }
    private func view(of area: NSTrackingArea, in root: NSView) -> NSView? {
        root.trackingAreas.contains(area) ? root : root.subviews.lazy.compactMap { self.view(of: area, in: $0) }.first
    }

    /// An area added under a resting pointer gets no mouseEntered, only a later mouseExited (NSTrackingArea's documentation).
    private func learn() {
        eachArea { area, view in
            guard known.insert(area).inserted else { return }
            if area.options.contains(.assumeInside) || contains(area, view) { inside.insert(area) }
        }
    }

    /// Sends what changed under the pointer, whether it or the views moved.
    fileprivate func look(hasMoved: Bool = false) {
        guard !isLooking, Rig.dragOut == nil, Rig.dragIn?.isInside != true, windowDrag == nil else { return }
        isLooking = true
        defer { isLooking = false }
        learn()
        var entered: [NSTrackingArea] = [], exited: [NSTrackingArea] = [], moved: [NSTrackingArea] = [], alive: Set<NSTrackingArea> = []
        eachArea { area, view in
            alive.insert(area)
            guard isActive(area, view), !isDown || area.options.contains(.enabledDuringMouseDrag) else { return }
            let isIn = contains(area, view), wasIn = inside.contains(area)
            if isIn && !wasIn { inside.insert(area); entered.append(area) }
            if !isIn && wasIn { inside.remove(area); exited.append(area) }
            if isIn && hasMoved { moved.append(area) }
        }
        known.formIntersection(alive); inside.formIntersection(alive)
        for area in exited where area.options.contains(.mouseEnteredAndExited) { tell(area, .mouseExited) }
        for area in entered {
            if area.options.contains(.mouseEnteredAndExited) { tell(area, .mouseEntered) }
            if area.options.contains(.cursorUpdate) { tell(area, .cursorUpdate) }
        }
        if !isDown { for area in moved where area.options.contains(.mouseMoved) { send(area, #selector(NSResponder.mouseMoved), event(.mouseMoved)) } }
        if hasMoved, !isDown { findCursor() }
    }
    private func tell(_ area: NSTrackingArea, _ type: NSEvent.EventType) {
        // trackingNumber is the area's address: that is how event.trackingArea finds it.
        let event = NSEvent.enterExitEvent(with: type, location: location, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, eventNumber: number, trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()), userData: nil)!
        send(area, type == .mouseEntered ? #selector(NSResponder.mouseEntered) : type == .mouseExited ? #selector(NSResponder.mouseExited) : #selector(NSResponder.cursorUpdate), event)
    }
    private func send(_ area: NSTrackingArea, _ selector: Selector, _ event: NSEvent) {
        guard let owner = area.owner as? NSObject, owner.responds(to: selector) else { return }
        _ = owner.perform(selector, with: event)
    }
    /// Cursor rects of the view under the pointer or its nearest parent that has one there.
    private func findCursor() {
        var view = window.hit(location)
        while let here = view {
            Rig.cursorRects = []
            here.resetCursorRects()
            let found = Rig.cursorRects ?? []
            Rig.cursorRects = nil
            let point = here.convert(location, from: nil)
            if let match = found.last(where: { $0.0.contains(point) }) { Rig.cursor = match.1; return }
            view = here.superview
        }
    }
}

extension NSMenu {
    /// Picks an item of a recorded menu, if it is enabled.
    @discardableResult func choose(_ title: String) -> Bool {
        guard let index = items.firstIndex(where: { $0.title == title }), items[index].isEnabled else { return false }
        performActionForItem(at: index)
        return true
    }
    fileprivate func pretendToOpen() {
        delegate?.menuNeedsUpdate?(self)
        update()
        delegate?.menuWillOpen?(self)
        Rig.menu = self
        delegate?.menuDidClose?(self)
    }
}

// MARK: - A drag coming in

/// SIMULATED: stands in for AppKit's side of a drag and calls the destination view in AppKit's order. Has its own pasteboard.
final class FakeDrag: NSObject, NSDraggingInfo {
    let window: NSWindow
    var mask: NSDragOperation
    let board: NSPasteboard
    /// Drawn under the pointer in pictures.
    var image: NSImage?
    private(set) var destination: NSView?
    /// What the destination last answered, limited to what the source allows. [] means refused.
    private(set) var operation: NSDragOperation = []
    /// The calls made, for checking their order.
    private(set) var calls: [String] = []
    var isInside: Bool { destination != nil }
    private let source: Any?, id: Int
    private var at: NSPoint, isOver = false
    private var promised: [(String, Data?)] = [], delay = 0.0
    private static var count = 0

    /// `source` is for a drag that began in this app. AppKit gives nil for one from another app.
    init(window: NSWindow, _ contents: [any NSPasteboardWriting], mask: NSDragOperation = [.copy, .generic, .link, .move], source: Any? = nil) {
        Rig.start()
        self.window = window; self.mask = mask; self.source = source
        board = Rig.newBoard()
        board.clearContents()
        board.writeObjects(contents)
        at = NSPoint(x: window.frame.minX - 60, y: window.frame.midY)
        Self.count += 1; id = Self.count
        super.init()
        image = (contents.first as? NSURL)?.path.map { NSWorkspace.shared.icon(forFile: $0) }
        Rig.dragIn = self
    }
    fileprivate init(window: NSWindow, board: NSPasteboard, mask: NSDragOperation, source: Any) {
        self.window = window; self.mask = mask; self.source = source; self.board = board
        at = .zero; Self.count += 1; id = Self.count
        super.init()
    }

    /// Files that don't exist yet, as from Mail or Photos. SIMULATED: the pasteboard is real, but the rig writes the files itself when
    /// the destination asks, `after` a delay; without `data` the promise fails. Real sources can also be slow, or call back twice.
    static func promising(_ files: [(name: String, type: String, data: Data?)], to window: NSWindow, after delay: Double = 0) -> FakeDrag {
        let drag = FakeDrag(window: window, files.map { NSFilePromiseProvider(fileType: $0.type, delegate: PromiseName.shared) })
        drag.promised = files.map { ($0.name, $0.data) }
        drag.delay = delay
        return drag
    }
    /// One receiver each, in order.
    fileprivate func deliver(to folder: URL, _ queue: OperationQueue, _ reader: @escaping @Sendable (URL, (any Error)?) -> Void) {
        guard !promised.isEmpty else { return }
        let (name, data) = promised.removeFirst(), url = folder.appending(path: name)
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { @Sendable in
            queue.addOperation {
                do { guard let data else { throw CocoaError(.fileWriteUnknown) }; try data.write(to: url); reader(url, nil) } catch { reader(url, error) }
            }
        }
    }

    /// In window coordinates.
    var location: NSPoint { window.convertPoint(fromScreen: at) }

    @discardableResult func enter(_ spot: any Spot) -> NSDragOperation { move(to: spot) }
    @discardableResult func move(to spot: any Spot, steps: Int = 8) -> NSDragOperation {
        let start = at, end = window.convertPoint(toScreen: spot.point(in: window))
        if source == nil { Rig.dragIn = self; Rig.isPressed = true }
        for step in 1...max(1, steps) {
            let part = CGFloat(step) / CGFloat(max(1, steps))
            at = NSPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part)
            Rig.mouse = at
            update()
            Rig.pump(0.008)
        }
        return operation
    }
    func exit() { move(to: NSPoint(x: -60, y: window.frame.height / 2)); finish() }

    /// Lets go here. Returns what was done, [] if it was refused.
    @discardableResult func drop() -> NSDragOperation {
        defer { finish() }
        guard let view = destination else { return [] }
        destination = nil; isOver = false
        var done: NSDragOperation = []
        Rig.promising = self
        defer { Rig.promising = nil }
        if operation == [] {
            calls.append("exited"); view.draggingExited(self)
        } else {
            calls.append("prepare")
            if view.prepareForDragOperation(self) {
                calls.append("perform")
                if view.performDragOperation(self) {
                    done = operation
                    calls.append("conclude"); view.concludeDragOperation(self)
                }
            }
        }
        calls.append("ended"); (view as any NSDraggingDestination).draggingEnded?(self)
        return done
    }

    fileprivate func hover(_ screen: NSPoint) { at = screen; update() }
    /// A resting drag still sends draggingUpdated, unless the view turns that off.
    fileprivate func rest() { if isInside { update(isResting: true) } }
    private func finish() { if source == nil { Rig.isPressed = false; if Rig.dragIn === self { Rig.dragIn = nil } } }

    private func update(isResting: Bool = false) {
        let new = window.isVisible ? window.root.flatMap { target(in: $0) } : nil
        if new !== destination {
            if let old = destination { calls.append("exited"); old.draggingExited(self) }
            destination = new
            operation = []
            if let new { calls.append("entered"); operation = limited(new.draggingEntered(self)) }
        } else if let new {
            if isResting, (new as any NSDraggingDestination).wantsPeriodicDraggingUpdates?() == false { return }
            // A view that doesn't implement it keeps its first answer.
            let mine = class_getMethodImplementation(type(of: new), #selector(NSView.draggingUpdated)), plain = class_getMethodImplementation(NSView.self, #selector(NSView.draggingUpdated))
            guard mine != plain else { return }
            if calls.last != "updated" { calls.append("updated") }
            operation = limited(new.draggingUpdated(self))
        }
    }
    private func limited(_ answer: NSDragOperation) -> NSDragOperation {
        if answer != [], answer.isDisjoint(with: mask) { Rig.note("the view answered operation \(answer.rawValue), which the source doesn't allow (\(mask.rawValue)): refused") }
        return answer.intersection(mask)
    }
    /// The frontmost, deepest view under the pointer registered for something on the pasteboard. hitTest is not asked.
    private func target(in view: NSView) -> NSView? {
        guard !view.isHidden, view.visibleRect.intersection(view.bounds).contains(view.convert(location, from: nil)) else { return nil }
        for child in view.subviews.reversed() { if let found = target(in: child) { return found } }
        return view.registeredDraggedTypes.isEmpty || board.availableType(from: view.registeredDraggedTypes) == nil ? nil : view
    }

    // MARK: NSDraggingInfo

    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { mask }
    var draggingLocation: NSPoint { location }
    var draggedImageLocation: NSPoint { NSPoint(x: location.x - 20, y: location.y - 20) }
    var draggedImage: NSImage? { image }
    var draggingPasteboard: NSPasteboard { board }
    var draggingSource: Any? { source }
    var draggingSequenceNumber: Int { id }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    /// Gives the items but not real images: changes made to them go nowhere.
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {
        var stop = ObjCBool(false)
        for (index, object) in (board.readObjects(forClasses: classes, options: searchOptions) ?? []).enumerated() where !stop.boolValue {
            guard let writer = object as? any NSPasteboardWriting else { continue }
            let item = NSDraggingItem(pasteboardWriter: writer), spot = view?.convert(location, from: nil) ?? at
            item.setDraggingFrame(NSRect(x: spot.x - 20, y: spot.y - 20, width: 40, height: 40), contents: image)
            block(item, index, &stop)
        }
    }

    /// Never asked to write; NSFilePromiseProvider only needs a delegate.
    private final class PromiseName: NSObject, NSFilePromiseProviderDelegate {
        static let shared = PromiseName()
        nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType type: String) -> String { "Promised" }
        nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) { completionHandler(CocoaError(.featureUnsupported)) }
    }
}

// MARK: - A drag going out

/// SIMULATED: made when a view calls beginDraggingSession, which the rig catches. Nothing reaches the real drag pasteboard.
final class DragOut {
    struct Piece {
        let writer: Any, types: [NSPasteboard.PasteboardType]
        /// In window coordinates, when the drag began.
        let frame: NSRect
        let image: NSImage?
    }
    let view: NSView, source: any NSDraggingSource, session: NSDraggingSession, pieces: [Piece]
    /// What was put on the drag's own pasteboard.
    let board: NSPasteboard
    /// What the source allows, asked at the start.
    private(set) var outside: NSDragOperation = [], within: NSDragOperation = []
    /// How it ended; nil while it goes on.
    private(set) var result: NSDragOperation?
    fileprivate let start: NSPoint
    fileprivate(set) var at: NSPoint
    private let home: FakeDrag, window: NSWindow
    private var hasBegun = false

    fileprivate init(_ view: NSView, _ items: [NSDraggingItem], _ event: NSEvent, _ source: any NSDraggingSource) {
        self.view = view; self.source = source
        window = view.window!
        at = window.convertPoint(toScreen: event.locationInWindow)
        start = at
        board = Rig.newBoard()
        board.clearContents()
        let writers = items.compactMap { $0.item as? any NSPasteboardWriting }
        board.writeObjects(writers)
        let board = board
        pieces = items.map { item in
            let parts = item.imageComponents ?? [], size = item.draggingFrame.size
            let image = parts.isEmpty ? nil : NSImage(size: size, flipped: false) { _ in
                for part in parts {
                    if let picture = part.contents as? NSImage { picture.draw(in: part.frame) }
                    else if CFGetTypeID(part.contents as CFTypeRef) == CGImage.typeID { NSGraphicsContext.current?.cgContext.draw(part.contents as! CGImage, in: part.frame) }
                }
                return true
            }
            return Piece(writer: item.item, types: (item.item as? any NSPasteboardWriting)?.writableTypes(for: board) ?? [], frame: view.convert(item.draggingFrame, to: nil), image: image)
        }
        let session = FakeSession()
        session.board = board; session.items = items; session.spot = at
        self.session = session
        Rig.sessions.append(session)
        home = FakeDrag(window: window, board: board, mask: [], source: source)
        outside = source.draggingSession(session, sourceOperationMaskFor: .outsideApplication)
        within = source.draggingSession(session, sourceOperationMaskFor: .withinApplication)
        home.mask = within
    }
    /// The source hears willBegin after beginDraggingSession has returned.
    fileprivate func begin() {
        guard !hasBegun else { return }
        hasBegun = true
        source.draggingSession?(session, willBeginAt: start)
    }
    fileprivate func move(to screen: NSPoint) {
        begin()
        at = screen
        (session as! FakeSession).spot = screen
        source.draggingSession?(session, movedTo: screen)
        home.hover(screen) // The app's own window is a destination too.
    }
    /// Where the picture of a piece is now, in screen coordinates.
    fileprivate func place(_ piece: Piece) -> NSRect {
        let from = window.convertPoint(fromScreen: start)
        return piece.frame.offsetBy(dx: at.x - from.x, dy: at.y - from.y)
    }
    fileprivate func letGo(outside operation: NSDragOperation) {
        if window.isVisible, window.frame.contains(at) { end(home.drop()) } else { end(operation) }
    }
    /// Ends it as if the destination chose `operation`. [] is refused or Escape.
    func end(_ operation: NSDragOperation) {
        guard result == nil else { return }
        begin()
        let isOut = !window.frame.contains(at), allowed = isOut ? outside : within
        if operation != [], operation.isDisjoint(with: allowed) { Rig.note("operation \(operation.rawValue) isn't allowed by the source (\(allowed.rawValue)), so the drag is refused") }
        if home.isInside { home.hover(NSPoint(x: -100_000, y: -100_000)) }
        let final = operation.intersection(allowed)
        result = final
        Rig.dragOut = nil
        source.draggingSession?(session, endedAt: at, operation: final)
        Rig.pointer?.forgetPress() // The view that began it never hears mouseUp: the session took it.
    }
}

/// NSDraggingSession isn't bound to the main actor; only the main thread uses this one.
private nonisolated final class FakeSession: NSDraggingSession {
    nonisolated(unsafe) var board: NSPasteboard!, items: [NSDraggingItem] = [], spot = NSPoint.zero
    nonisolated(unsafe) private var formation = NSDraggingFormation.none, animates = true, leader = 0
    override var draggingPasteboard: NSPasteboard { board }
    override var draggingSequenceNumber: Int { 1 }
    override var draggingLocation: NSPoint { spot }
    override var draggingFormation: NSDraggingFormation { get { formation } set { formation = newValue } }
    override var animatesToStartingPositionsOnCancelOrFail: Bool { get { animates } set { animates = newValue } }
    override var draggingLeaderIndex: Int { get { leader } set { leader = newValue } }
    override func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                         using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {
        var stop = ObjCBool(false)
        for (index, item) in items.enumerated() where !stop.boolValue { block(item, index, &stop) }
    }
}

// MARK: - Pictures

enum Backdrop {
    case light, dark, peach
    fileprivate func draw(_ context: CGContext, _ rect: CGRect) {
        let colors: [CGColor] = switch self {
        case .light: [CGColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1), CGColor(srgbRed: 0.86, green: 0.88, blue: 0.91, alpha: 1)]
        case .dark: [CGColor(srgbRed: 0.16, green: 0.17, blue: 0.20, alpha: 1), CGColor(srgbRed: 0.07, green: 0.07, blue: 0.09, alpha: 1)]
        case .peach: [CGColor(srgbRed: 0.27, green: 0.47, blue: 0.80, alpha: 1), CGColor(srgbRed: 0.98, green: 0.74, blue: 0.60, alpha: 1)]
        }
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)!
        context.drawLinearGradient(gradient, start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
}

enum Capture {
    /// NSView.cacheDisplay: the finished state, whatever is animating.
    case views
    /// CALayer.render of the layers as they are on screen this instant. For animations: settle a little, shoot, settle, shoot.
    /// Masks, filters, 3D transforms and Metal content are left out by render(in:).
    case moment
}

/// The window's views at 2x over a pretend desktop. `region` is in screen coordinates; the default is the window plus a margin.
/// `underlay(size in points, scale)` is drawn under the views: use it for a Metal layer rendered by the app itself.
/// Not captured: Metal and video, blur and glass (nothing behind the window shows through them), and the true shadow, which is
/// replaced by a similar one if the window has a shadow. The appearance is forced for the picture, then put back.
func snapshot(of window: NSWindow, over backdrop: Backdrop = .light, underlay: ((CGSize, CGFloat) -> CGImage?)? = nil,
              dark: Bool? = nil, capture: Capture = .views, region: NSRect? = nil, behind: [(NSRect, CGImage)] = []) -> CGImage {
    let scale: CGFloat = 2, area = region ?? window.frame.insetBy(dx: -28, dy: -28), size = window.frame.size
    let before = window.appearance
    window.appearance = NSAppearance(named: dark ?? (backdrop == .dark) ? .darkAqua : .aqua)
    defer { window.appearance = before }
    window.layoutIfNeeded(); window.displayIfNeeded(); CATransaction.flush()

    let context = bitmap(Int((area.width * scale).rounded()), Int((area.height * scale).rounded()))
    context.scaleBy(x: scale, y: scale)
    context.translateBy(x: -area.minX, y: -area.minY)
    backdrop.draw(context, area)
    for (place, image) in behind { context.draw(image, in: place) }
    guard window.isVisible, let root = window.root else { return context.makeImage()! }

    let inner = bitmap(Int((size.width * scale).rounded(.up)), Int((size.height * scale).rounded(.up)))
    let whole = CGRect(origin: .zero, size: size)
    inner.scaleBy(x: scale, y: scale)
    if window.backgroundColor != .clear, window.backgroundColor.alphaComponent > 0 {
        window.effectiveAppearance.performAsCurrentDrawingAppearance { inner.setFillColor(window.backgroundColor.cgColor); inner.fill(whole) }
    }
    if let image = underlay?(size, scale) { inner.draw(image, in: whole) }
    switch capture {
    case .views:
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: inner.width, pixelsHigh: inner.height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
        rep.size = size
        root.cacheDisplay(in: root.bounds, to: rep)
        if let image = rep.cgImage { inner.draw(image, in: whole) }
    case .moment:
        if let layer = root.layer?.presentation() ?? root.layer { layer.render(in: inner) } else { Rig.note("the window has no layers: .moment shows nothing") }
    }
    context.saveGState()
    if window.hasShadow { context.setShadow(offset: CGSize(width: 0, height: -8 * scale / 2), blur: 22 * scale / 2, color: CGColor(gray: 0, alpha: 0.35)) }
    context.setAlpha(window.alphaValue) // What the app asked for; the rig keeps the real one at 0.
    context.draw(inner.makeImage()!, in: window.frame)
    context.restoreGState()
    return context.makeImage()!
}

private func bitmap(_ width: Int, _ height: Int) -> CGContext {
    CGContext(data: nil, width: max(1, width), height: max(1, height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

/// Draws with AppKit into a bitmap of `scale` pixels per point.
private func drawing(_ context: CGContext, _ body: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    body()
    NSGraphicsContext.restoreGraphicsState()
}

/// Captioned frames on one sheet, 1600 pixels wide.
final class Film {
    private var frames: [(caption: String, image: CGImage)] = []
    let columns: Int, backdrop: Backdrop
    /// Fix this, in screen coordinates, to see the window move from frame to frame.
    var region: NSRect?
    /// Pictures drawn under the window, with their places on screen.
    var behind: () -> [(NSRect, CGImage)] = { [] }
    init(columns: Int = 4, over backdrop: Backdrop = .light) { self.columns = columns; self.backdrop = backdrop }

    /// Any image, such as a crop.
    func add(_ caption: String, _ image: CGImage) { frames.append((caption, image)) }

    /// A picture of the window, with the pointer, what it is dragging, and a ring while the button is down.
    func shoot(_ caption: String, _ window: NSWindow, over: Backdrop? = nil, underlay: ((CGSize, CGFloat) -> CGImage?)? = nil, dark: Bool? = nil, capture: Capture = .views) {
        let area = region ?? window.frame.insetBy(dx: -28, dy: -28)
        let image = snapshot(of: window, over: over ?? backdrop, underlay: underlay, dark: dark, capture: capture, region: area, behind: behind())
        let context = bitmap(image.width, image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.scaleBy(x: 2, y: 2)
        context.translateBy(x: -area.minX, y: -area.minY)
        drawing(context) {
            if let drag = Rig.dragOut {
                for piece in drag.pieces { piece.image?.draw(in: drag.place(piece), from: .zero, operation: .sourceOver, fraction: 0.8) }
            } else if let drag = Rig.dragIn, let mouse = Rig.mouse {
                drag.image?.draw(in: NSRect(x: mouse.x - 20, y: mouse.y - 20, width: 40, height: 40), from: .zero, operation: .sourceOver, fraction: 0.8)
            }
            if let mouse = Rig.mouse { Self.arrow(at: mouse) }
        }
        add(caption, context.makeImage()!)
    }

    private static func arrow(at tip: NSPoint) {
        if Rig.isPressed {
            let ring = NSBezierPath(ovalIn: NSRect(x: tip.x - 11, y: tip.y - 11, width: 22, height: 22))
            NSColor.systemPink.withAlphaComponent(0.25).setFill(); ring.fill()
            NSColor.systemPink.setStroke(); ring.lineWidth = 2; ring.stroke()
        }
        let path = NSBezierPath()
        let points: [(CGFloat, CGFloat)] = [(0, 0), (0, -19), (4.4, -15), (7.4, -22), (10.4, -20.7), (7.5, -13.8), (13.5, -13.5)]
        path.move(to: tip)
        for point in points.dropFirst() { path.line(to: NSPoint(x: tip.x + point.0, y: tip.y + point.1)) }
        path.close()
        path.lineJoinStyle = .round
        path.lineWidth = 2.5
        NSColor.white.setStroke(); path.stroke()
        NSColor.black.setFill(); path.fill()
    }

    @discardableResult func write(to url: URL) -> Bool {
        guard !frames.isEmpty else { return false }
        let width: CGFloat = 1600, gap: CGFloat = 16, columns = min(columns, frames.count)
        let cell = (width - gap * CGFloat(columns + 1)) / CGFloat(columns)
        // One scale for all, so sizes can be compared.
        let scale = min(1, cell / CGFloat(frames.map(\.image.width).max()!))
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 18, weight: .medium), .foregroundColor: NSColor.black]
        let texts = frames.enumerated().map { NSAttributedString(string: "\($0 + 1). \($1.caption)", attributes: style) }
        let textHeights = texts.map { ceil($0.boundingRect(with: NSSize(width: cell, height: 400), options: .usesLineFragmentOrigin).height) }
        let rows = stride(from: 0, to: frames.count, by: columns).map { start -> (range: Range<Int>, text: CGFloat, image: CGFloat) in
            let range = start..<min(start + columns, frames.count)
            return (range, range.map { textHeights[$0] }.max()!, range.map { CGFloat(frames[$0].image.height) * scale }.max()!)
        }
        let height = rows.reduce(gap) { $0 + $1.text + 6 + $1.image + gap }
        let context = bitmap(Int(width), Int(height.rounded(.up)))
        context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height + 1))
        context.interpolationQuality = .high
        var top = height - gap
        drawing(context) {
            for row in rows {
                for index in row.range {
                    let x = gap + CGFloat(index - row.range.lowerBound) * (cell + gap), image = frames[index].image
                    texts[index].draw(with: NSRect(x: x, y: top - row.text, width: cell, height: row.text), options: .usesLineFragmentOrigin)
                    let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
                    context.draw(image, in: CGRect(x: x, y: top - row.text - 6 - size.height, width: size.width, height: size.height))
                }
                top -= row.text + 6 + row.image + gap
            }
        }
        guard let data = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: url)) != nil
    }
}

// MARK: - AppKit methods replaced in this process

private func selector(_ name: String) -> Selector { NSSelectorFromString(name) }

/// Swaps a method's code. `make` gets the old code and returns a block taking the object first.
private func replace(_ owner: AnyClass?, _ name: String, _ make: (IMP) -> Any) {
    guard let owner, let method = class_getInstanceMethod(owner, selector(name)) else { return print("  note  rig: AppKit has no \(name) here") }
    let old = method_getImplementation(method)
    // Adds it to this class if it was inherited, so that a parent class isn't changed.
    class_replaceMethod(owner, selector(name), imp_implementationWithBlock(make(old)), method_getTypeEncoding(method))
}

/// Keeps a window unseen and unable to take the keyboard. The app still reads back the alphaValue it set.
private func cloak(_ window: NSWindow) {
    if Rig.wantedAlpha[ObjectIdentifier(window)] == nil {
        Rig.wantedAlpha[ObjectIdentifier(window)] = window.alphaValue
        objc_setAssociatedObject(window, &cloakKey, Uncloak(window), .OBJC_ASSOCIATION_RETAIN)
        for name in ["canBecomeKeyWindow", "canBecomeMainWindow"] {
            replace(object_getClass(window), name) { _ in { _ in false } as @convention(block) (NSWindow) -> Bool }
        }
    }
    window.alphaValue = window.alphaValue
    window.ignoresMouseEvents = true
}
private var cloakKey: UInt8 = 0
/// Forgets a window when it goes away, since its address may be used again.
private final class Uncloak {
    let id: ObjectIdentifier
    init(_ window: NSWindow) { id = ObjectIdentifier(window) }
    isolated deinit { Rig.wantedAlpha[id] = nil }
}

private func replaceAppKit() {
    typealias Plain = @convention(c) (AnyObject, Selector) -> Void
    typealias WithObject = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
    let window: AnyClass = NSWindow.self

    // Unseen, and never key or active.
    replace(window, "setAlphaValue:") { old in
        let call = unsafeBitCast(old, to: (@convention(c) (AnyObject, Selector, CGFloat) -> Void).self)
        return { window, value in
            if Rig.wantedAlpha[ObjectIdentifier(window)] != nil { Rig.wantedAlpha[ObjectIdentifier(window)] = value; call(window, selector("setAlphaValue:"), 0) }
            else { call(window, selector("setAlphaValue:"), value) }
        } as @convention(block) (NSWindow, CGFloat) -> Void
    }
    replace(window, "alphaValue") { old in
        let call = unsafeBitCast(old, to: (@convention(c) (AnyObject, Selector) -> CGFloat).self)
        return { Rig.wantedAlpha[ObjectIdentifier($0)] ?? call($0, selector("alphaValue")) } as @convention(block) (NSWindow) -> CGFloat
    }
    replace(window, "setIgnoresMouseEvents:") { old in
        let call = unsafeBitCast(old, to: (@convention(c) (AnyObject, Selector, Bool) -> Void).self)
        return { window, value in call(window, selector("setIgnoresMouseEvents:"), value || Rig.wantedAlpha[ObjectIdentifier(window)] != nil) } as @convention(block) (NSWindow, Bool) -> Void
    }
    replace(window, "orderWindow:relativeTo:") { old in
        let call = unsafeBitCast(old, to: (@convention(c) (AnyObject, Selector, Int, Int) -> Void).self)
        return { cloak($0); call($0, selector("orderWindow:relativeTo:"), $1, $2) } as @convention(block) (NSWindow, Int, Int) -> Void
    }
    replace(window, "orderFrontRegardless") { old in
        let call = unsafeBitCast(old, to: Plain.self)
        return { cloak($0); call($0, selector("orderFrontRegardless")) } as @convention(block) (NSWindow) -> Void
    }
    for name in ["orderFront:", "orderBack:"] {
        replace(window, name) { old in
            let call = unsafeBitCast(old, to: WithObject.self)
            return { cloak($0); call($0, selector(name), $1) } as @convention(block) (NSWindow, AnyObject?) -> Void
        }
    }
    replace(window, "makeKeyAndOrderFront:") { _ in { window, _ in window.orderFrontRegardless() } as @convention(block) (NSWindow, AnyObject?) -> Void }
    replace(window, "makeKeyWindow") { _ in { _ in } as @convention(block) (NSWindow) -> Void }
    replace(NSApplication.self, "setActivationPolicy:") { old in
        let call = unsafeBitCast(old, to: (@convention(c) (AnyObject, Selector, Int) -> Bool).self)
        return { app, _ in call(app, selector("setActivationPolicy:"), NSApplication.ActivationPolicy.prohibited.rawValue) } as @convention(block) (NSApplication, Int) -> Bool
    }
    replace(NSApplication.self, "activate") { _ in { _ in } as @convention(block) (NSApplication) -> Void }
    replace(NSApplication.self, "activateIgnoringOtherApps:") { _ in { _, _ in } as @convention(block) (NSApplication, Bool) -> Void }

    // The pretend pointer, wherever the app asks for it.
    replace(object_getClass(NSEvent.self), "mouseLocation") { old in
        let call = unsafeBitCast(old, to: (@convention(c) (AnyObject, Selector) -> NSPoint).self)
        return { Rig.mouse ?? call($0, selector("mouseLocation")) } as @convention(block) (AnyObject) -> NSPoint
    }
    replace(object_getClass(NSEvent.self), "pressedMouseButtons") { _ in { _ in Rig.isPressed ? 1 : 0 } as @convention(block) (AnyObject) -> UInt }
    replace(window, "mouseLocationOutsideOfEventStream") { old in
        let call = unsafeBitCast(old, to: (@convention(c) (AnyObject, Selector) -> NSPoint).self)
        return { window in Rig.mouse.map { window.convertPoint(fromScreen: $0) } ?? call(window, selector("mouseLocationOutsideOfEventStream")) } as @convention(block) (NSWindow) -> NSPoint
    }
    replace(NSCursor.self, "set") { _ in { Rig.cursor = $0 } as @convention(block) (NSCursor) -> Void }
    replace(NSView.self, "addCursorRect:cursor:") { old in
        let call = unsafeBitCast(old, to: (@convention(c) (AnyObject, Selector, NSRect, NSCursor) -> Void).self)
        return { view, rect, cursor in
            if Rig.cursorRects != nil { Rig.cursorRects?.append((rect, cursor)) } else { call(view, selector("addCursorRect:cursor:"), rect, cursor) }
        } as @convention(block) (NSView, NSRect, NSCursor) -> Void
    }

    // Window drags, drags out and menus belong to the WindowServer or to nested loops.
    replace(window, "performWindowDragWithEvent:") { _ in { _, _ in Rig.pointer?.startWindowDrag() } as @convention(block) (NSWindow, NSEvent) -> Void }
    replace(NSView.self, "beginDraggingSessionWithItems:event:source:") { _ in
        { view, items, event, source in
            let drag = DragOut(view, items as! [NSDraggingItem], event, source as! any NSDraggingSource)
            if Rig.dragOut != nil { Rig.check(false, "one drag at a time", "a second beginDraggingSession during a drag", 0) }
            Rig.dragOut = drag; Rig.lastDragOut = drag
            return drag.session
        } as @convention(block) (NSView, NSArray, NSEvent, AnyObject) -> NSDraggingSession
    }
    // Every way to pop up a menu, private ones too: NSView's own right-click uses _popUpContextMenu…. Extra arguments are ignored.
    replaceAll(object_getClass(NSMenu.self)!, ["popUpContextMenu:", "_popUpContextMenu:"], { _, menu in menu.pretendToOpen() } as @convention(block) (AnyObject, NSMenu) -> Void)
    replaceAll(NSMenu.self, ["popUpMenu", "_popUpMenu"], { menu in menu.pretendToOpen(); return false } as @convention(block) (NSMenu) -> Bool)
    if let own = NSClassFromString("NSCocoaMenuImpl") { // Pop-up buttons.
        replaceAll(own, ["popUpMenu:"], { _, menu in menu.pretendToOpen() } as @convention(block) (AnyObject, NSMenu) -> Void)
    }
    // Should one get through all the same, close it: it would be on the user's screen and block the run. Cancelling at once is too early, so repeat.
    NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
        nonisolated(unsafe) let menu = note.object as? NSMenu
        MainActor.assumeIsolated {
            Rig.menu = menu
            Rig.check(false, "no real menu opens", "one was shown for an instant", 0)
            var tries = 0
            let timer = Timer(timeInterval: 0.005, repeats: true) { timer in
                nonisolated(unsafe) let timer = timer
                MainActor.assumeIsolated { menu?.cancelTrackingWithoutAnimation(); tries += 1; if tries > 20 { timer.invalidate() } }
            }
            RunLoop.main.add(timer, forMode: .common)
            RunLoop.main.add(timer, forMode: .eventTracking)
        }
    }

    // SIMULATED: AppKit refuses to receive promised files outside a real drag, so the rig writes them, off the main thread as AppKit does.
    replace(NSFilePromiseReceiver.self, "receivePromisedFilesAtDestination:options:operationQueue:reader:") { _ in
        { _, folder, _, queue, reader in
            guard let drag = Rig.promising else { return Rig.check(false, "promised files are received during the drop", "", 0) }
            drag.deliver(to: folder as URL, queue, reader)
        } as @convention(block) (NSFilePromiseReceiver, NSURL, NSDictionary, OperationQueue, @escaping @Sendable (URL, (any Error)?) -> Void) -> Void
    }
}

private func replaceAll<Block>(_ owner: AnyClass, _ starts: [String], _ block: Block) {
    var count: UInt32 = 0
    guard let list = class_copyMethodList(owner, &count) else { return }
    defer { free(list) }
    for index in 0..<Int(count) where starts.contains(where: NSStringFromSelector(method_getName(list[index])).hasPrefix) {
        method_setImplementation(list[index], imp_implementationWithBlock(block))
    }
}
