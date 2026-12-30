import Foundation
import HourglassCore
import MantelCore
import UserNotifications

enum NotificationPermission: Sendable { case notAsked, refused, allowed }

struct NotificationMessage: Sendable, Equatable {
    let id: UUID
    let title: String
    let body: String
    let startTitle: String?
    let hasSound: Bool
}

/// The parts of macOS notifications the app uses. Tests use a fake.
@MainActor
protocol NotificationSender: AnyObject {
    /// The Start button was pressed on the notification with this id.
    var onStart: (UUID) -> Void { get set }
    /// Whether a notification about to appear is still current.
    var isCurrent: (UUID) -> Bool { get set }

    func permission() async -> NotificationPermission
    func requestPermission() async throws
    func send(_ message: NotificationMessage) async throws
    func remove(_ id: UUID)
    /// Takes away every one of Hourglass’s, but not the one of the other timer.
    func removeAll(except kept: UUID?)
}

@MainActor
final class SystemNotificationSender: NSObject, NotificationSender {
    var onStart: (UUID) -> Void = { _ in }
    var isCurrent: (UUID) -> Bool = { _ in false }

    private let permissions: PermissionCenter
    private let center = UNUserNotificationCenter.current()
    /// Hourglass’s own. Other tools’ notifications are left alone.
    private var sent: Set<String> = []
    private nonisolated static let startAction = "start"

    /// Nil in a process that is not an app, where asking macOS for the center crashes.
    static func make(_ permissions: PermissionCenter) -> SystemNotificationSender? {
        Bundle.isRunningAsApp ? SystemNotificationSender(permissions) : nil
    }

    private init(_ permissions: PermissionCenter) {
        self.permissions = permissions
        super.init()
        center.delegate = self
        // Some may be left from last time. Only Hourglass uses such ids.
        Task { [weak self] in
            let left = await UNUserNotificationCenter.current().deliveredNotifications().map(\.request.identifier).filter { UUID(uuidString: $0) != nil }
            self?.sent.formUnion(left)
        }
        // Every possible button is registered up front, because a category added just before sending may be missed.
        let titles = Set(Period.allCases.compactMap { PeriodEnd(finished: .session, next: $0, nextLength: .zero).startTitle })
        center.setNotificationCategories(Set(titles.map { title in
            UNNotificationCategory(
                identifier: title, actions: [UNNotificationAction(identifier: Self.startAction, title: title)], intentIdentifiers: []
            )
        }))
    }

    func permission() async -> NotificationPermission {
        await permissions.check(.notifications)
        return switch permissions.answer(.notifications) {
        case .allowed: .allowed
        case .refused: .refused
        case .notAsked, nil: .notAsked
        }
    }

    func requestPermission() async throws {
        await permissions.ask(.notifications)
    }

    func send(_ message: NotificationMessage) async throws {
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        content.sound = message.hasSound ? .default : nil
        if let startTitle = message.startTitle { content.categoryIdentifier = startTitle }
        sent.insert(message.id.uuidString)
        try await center.add(UNNotificationRequest(identifier: message.id.uuidString, content: content, trigger: nil))
    }

    func remove(_ id: UUID) {
        sent.remove(id.uuidString)
        center.removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        center.removeDeliveredNotifications(withIdentifiers: [id.uuidString])
    }

    func removeAll(except kept: UUID?) {
        let kept = sent.intersection([kept?.uuidString].compactMap(\.self)), gone = Array(sent.subtracting(kept))
        center.removePendingNotificationRequests(withIdentifiers: gone)
        center.removeDeliveredNotifications(withIdentifiers: gone)
        sent = kept
    }
}

/// macOS may call these off the main thread. The handlers are called back on the main thread, as AppKit expects.
extension SystemNotificationSender: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        let id = UUID(uuidString: notification.request.identifier)
        Task { @MainActor in
            // Without this the banner is hidden while the app is active.
            // Without an id like Hourglass’s it is another tool’s.
            completionHandler(id.map(isCurrent) != false ? [.banner, .list, .sound] : [])
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let id = UUID(uuidString: response.notification.request.identifier)
        let isStart = response.actionIdentifier == Self.startAction
        Task { @MainActor in
            if isStart, let id { onStart(id) }
            completionHandler()
        }
    }
}
