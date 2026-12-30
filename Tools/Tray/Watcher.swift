import AppKit

/// Notices something being dragged anywhere, and a shake while it is.
final class Watcher {
    /// The tray, made the first time it could be needed.
    private let tray: () -> Tray
    private var monitors: [Any] = [], following: Timer?
    private var before = 0, isContent = false, shake = Shake()
    /// Tests put their own here.
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }, isDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    var count: () -> Int = { NSPasteboard(name: .drag).changeCount }

    init(tray: @escaping () -> Tray) { self.tray = tray }

    func start() {
        guard monitors.isEmpty else { return }
        monitors = [NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] in
            guard let self else { return }
            handle($0.type, at: pointer(), time: $0.timestamp, count: count())
        }, NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] in
            // The tray's own files are on their way out of it, so they don't call it.
            if !($0.window is TrayPanel) { self?.follow() }
            return $0
        }].compactMap(\.self)
    }
    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        following?.invalidate()
        following = nil
    }

    /// Mantel isn't told of drags that start in its own windows, so it looks where the pointer is until the button is let go.
    func follow() {
        following?.invalidate()
        handle(.leftMouseDown, at: pointer(), time: ProcessInfo.processInfo.systemUptime, count: count())
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        // Also while a drag or a menu has the run loop.
        RunLoop.main.add(timer, forMode: .common)
        following = timer
    }
    private func look() {
        let time = ProcessInfo.processInfo.systemUptime
        if isDown() { return handle(.leftMouseDragged, at: pointer(), time: time, count: count()) }
        following?.invalidate()
        following = nil
        handle(.leftMouseUp, at: pointer(), time: time, count: count())
    }
    isolated deinit { stop() }

    /// `count` changes when a drag picks something up. Moving a window or selecting text leaves it alone.
    func handle(_ type: NSEvent.EventType, at point: NSPoint, time: TimeInterval, count: Int) {
        switch type {
        case .leftMouseDown:
            before = count
            (isContent, shake) = (false, Shake())
        case .leftMouseDragged:
            if !isContent, count != before {
                isContent = true
                shake = Shake()
            }
            guard isContent else { return }
            let tray = tray()
            tray.near(point)
            if shake.add(point, at: time) { tray.call(to: point) }
        case .leftMouseUp:
            guard isContent else { return }
            isContent = false
            tray().dragEnded()
        default: break
        }
    }
}
