import AppKit

/// One drag, from the overlay appearing to a selection or a cancel. It answers exactly once.
@MainActor final class SelectionSession {
    private var answer: ((Selection?) -> Void)?
    private var start: CGPoint?, display: CGDirectDisplayID = 0, size = CGSize.zero
    private(set) var rect = CGRect.zero
    private var observers: [(NotificationCenter, any NSObjectProtocol)] = []

    var isOpen: Bool { answer != nil }

    func begin(_ answer: @escaping (Selection?) -> Void) {
        cancel()
        self.answer = answer; start = nil; rect = .zero
        let workspace = NSWorkspace.shared.notificationCenter
        watch(.default, NSApplication.didChangeScreenParametersNotification)
        watch(workspace, NSWorkspace.willSleepNotification)
        watch(workspace, NSWorkspace.screensDidSleepNotification)
        watch(workspace, NSWorkspace.sessionDidResignActiveNotification)
    }

    /// Points are measured from the top left of the display where the drag began.
    func press(at point: CGPoint, display: CGDirectDisplayID, size: CGSize) {
        guard isOpen, start == nil else { return }
        start = point; self.display = display; self.size = size
    }
    func drag(to point: CGPoint) {
        guard let start else { return }
        rect = CGRect(x: min(start.x, point.x), y: min(start.y, point.y), width: abs(start.x - point.x), height: abs(start.y - point.y))
            .intersection(CGRect(origin: .zero, size: size))
    }
    func release() {
        guard start != nil else { return }
        finish(rect.width >= 4 && rect.height >= 4 ? Selection(displayID: display, rect: rect) : nil)
    }
    func cancel() { finish(nil) }

    private func finish(_ selection: Selection?) {
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []; start = nil
        let done = answer
        answer = nil
        done?(selection)
    }
    private func watch(_ center: NotificationCenter, _ name: Notification.Name) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }))
    }
}
