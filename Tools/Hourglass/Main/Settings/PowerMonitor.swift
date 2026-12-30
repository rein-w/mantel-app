import AppKit

/// Holds a request to keep the Mac awake, so tests can count requests without making any.
@MainActor
protocol AwakeRequesting: AnyObject {
    func begin() -> any NSObjectProtocol
    func end(_ request: any NSObjectProtocol)
}

@MainActor
final class SystemAwakeRequester: AwakeRequesting {
    func begin() -> any NSObjectProtocol {
        ProcessInfo.processInfo.beginActivity(
            options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled], reason: "The timer is running"
        )
    }

    func end(_ request: any NSObjectProtocol) { ProcessInfo.processInfo.endActivity(request) }
}

/// Tells the timer about sleep and wake, and keeps the Mac awake while a period runs, if asked to.
@MainActor
final class PowerMonitor {
    private let notifications: NotificationCenter
    private let awake: any AwakeRequesting
    private var observers: [any NSObjectProtocol] = []
    private var request: (any NSObjectProtocol)?

    init(
        model: TimerModel, countdown: CountdownModel? = nil, notifications: NotificationCenter = NSWorkspace.shared.notificationCenter,
        awake: any AwakeRequesting = SystemAwakeRequester()
    ) {
        self.notifications = notifications
        self.awake = awake
        // Observers and not async sequences: the timer has to be paused before this returns and the Mac sleeps.
        observe(NSWorkspace.willSleepNotification) { [weak model, weak countdown] in model?.systemWillSleep(); countdown?.systemWillSleep() }
        observe(NSWorkspace.didWakeNotification) { [weak model, weak countdown] in model?.systemDidWake(); countdown?.systemDidWake() }
        // A second sign of waking, in case the first is missed. The display stays off in background wakes.
        observe(NSWorkspace.screensDidWakeNotification) { [weak model, weak countdown] in model?.systemDidWake(); countdown?.systemDidWake() }
    }

    isolated deinit {
        observers.forEach(notifications.removeObserver)
        if let request { awake.end(request) }
    }

    func update(isRunning: Bool, keepAwake: Bool) {
        if isRunning && keepAwake {
            if request == nil { request = awake.begin() }
        } else if let held = request {
            request = nil
            awake.end(held)
        }
    }

    private func observe(_ name: Notification.Name, _ action: @escaping @MainActor () -> Void) {
        observers.append(notifications.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated(action)
        })
    }
}
