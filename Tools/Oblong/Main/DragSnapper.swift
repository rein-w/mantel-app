import AppKit
import FamilyKit
import OblongCore

/// Places windows that are dragged to the edge of a display.
final class DragSnapper {
    private struct Drag {
        let window: AXWindow
        let start: CGRect
        let cursorStart: CGPoint
        var began: TimeInterval?
        var isMoving = false
        var lastCheck: TimeInterval = 0
        var target: SnapTarget?
    }

    var restoresSize = true
    var isIgnored: (pid_t) -> Bool = { _ in false }

    private let engine: Engine
    private let system: AXWindowSystem
    private let footprint = Footprint()
    private var monitor: Any?
    private var drag: Drag?
    /// Some apps can't say which window was clicked straight away, so ask again during the drag.
    private var search: (point: CGPoint, triesLeft: Int, last: TimeInterval)?

    init(engine: Engine, system: AXWindowSystem) {
        self.engine = engine
        self.system = system
    }

    var isRunning = false {
        didSet {
            guard isRunning != oldValue else { return }
            if isRunning {
                monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] in
                    self?.handle($0)
                }
            } else {
                monitor.map(NSEvent.removeMonitor)
                monitor = nil
                cancel()
            }
        }
    }

    private func handle(_ event: NSEvent) {
        // Where the event happened. By now the pointer may be somewhere else.
        guard let point = event.cgEvent?.location else { return }
        switch event.type {
        case .leftMouseDown: begin(at: point, time: event.timestamp)
        case .leftMouseDragged: update(at: point, time: event.timestamp)
        case .leftMouseUp: finish(at: point)
        default: break
        }
    }

    private func begin(at point: CGPoint, time: TimeInterval) {
        cancel()
        // Some apps are ignored because they misbehave when asked about their windows, so check before asking.
        if let front = NSWorkspace.shared.frontmostApplication, isIgnored(front.processIdentifier) { return }
        search = (point, 20, time)
        findWindow(at: point)
    }

    private func findWindow(at point: CGPoint) {
        let asked = ContinuousClock.now
        guard let window = system.window(at: point), let frame = window.frame else {
            // An app this slow would hold up everything else if it were asked again.
            if ContinuousClock.now - asked > .milliseconds(300) { search = nil }
            return
        }
        search = nil
        guard !isIgnored(window.processID), !window.isSheet, !window.isFullScreen else { return }
        drag = Drag(window: window, start: frame, cursorStart: cocoa(point))
    }

    private func cocoa(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: system.primaryHeight - point.y) }

    private func update(at point: CGPoint, time: TimeInterval) {
        if let search, search.triesLeft > 0, time - search.last > 0.1 {
            self.search = (search.point, search.triesLeft - 1, time)
            findWindow(at: search.point)
        }
        guard var current = drag else { return }
        let began = current.began ?? time
        current.began = began
        let cursor = cocoa(point)

        if !current.isMoving {
            // Reading a window's frame is a call to another app, so do it at most once per screen refresh.
            guard time - current.lastCheck > 0.008 else { return }
            current.lastCheck = time
            drag = current
            guard let frame = current.window.frame else { return drag = nil }
            if frame.size != current.start.size {
                engine.windowResizedByHand(current.window)
                return drag = nil
            }
            guard frame.origin != current.start.origin else {
                // If the window still hasn't followed, this is a text selection or similar. Windows report their
                // new position late, so a fast drag covers a lot of ground before this one shows any movement.
                let distance = hypot(cursor.x - current.cursorStart.x, cursor.y - current.cursorStart.y)
                if distance > 60, time - began > 1 { current.lastCheck = .infinity }
                return drag = current
            }
            current.isMoving = true
            engine.dragBegan(current.window, from: current.start, restoringSize: restoresSize)
        }

        let target = SnapZones.target(at: cursor, among: system.displays, previous: current.target)
        if target != current.target {
            current.target = target
            if let target, let outline = engine.preview(target.action, window: current.start, on: target.display) {
                footprint.show(at: outline)
            } else {
                footprint.hide()
            }
        }
        drag = current
    }

    private func finish(at point: CGPoint) {
        defer { cancel() }
        guard let drag else { return }
        if !drag.isMoving {
            // A quick flick can finish before the window reports that it moved.
            guard let frame = drag.window.frame, frame.size == drag.start.size, frame.origin != drag.start.origin else { return }
            engine.dragBegan(drag.window, from: drag.start, restoringSize: restoresSize)
        }
        let target = SnapZones.target(at: cocoa(point), among: system.displays, previous: drag.target)
        if let target { engine.perform(target.action, on: (drag.window, target.display)) }
    }

    func cancel() {
        drag = nil
        search = nil
        footprint.hide()
    }
}

/// The see-through outline of where a window will land.
private final class Footprint {
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .modalPanel
        panel.collectionBehavior = [.transient, .canJoinAllSpaces]
        panel.alphaValue = 0
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        view.layer?.borderColor = NSColor.lightGray.cgColor
        view.layer?.borderWidth = 2
        view.layer?.cornerRadius = Corner.panel
        view.layer?.cornerCurve = .continuous
        panel.contentView = view
        return panel
    }()
    private var isShown = false {
        didSet {
            guard isShown != oldValue else { return }
            watch?.cancel()
            watch = nil
            guard isShown else { return }
            // Never leave the outline behind if the release of the mouse button goes missing.
            watch = Task { [weak self] in
                while NSEvent.pressedMouseButtons & 1 != 0 {
                    try? await Task.sleep(for: .milliseconds(500))
                    if Task.isCancelled { return }
                }
                self?.hide()
            }
        }
    }
    private var watch: Task<Void, Never>?

    func show(at frame: CGRect) {
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        isShown = true
        fade(to: 0.3)
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        fade(to: 0)
    }

    private func fade(to alpha: CGFloat) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.alphaValue = alpha
            if alpha == 0 { panel.orderOut(nil) }
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = alpha == 0 ? Timing.vanish : Timing.appear
            panel.animator().alphaValue = alpha
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                if let self, !self.isShown { self.panel.orderOut(nil) }
            }
        }
    }
}
