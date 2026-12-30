import AppKit
import HourglassCore
import MantelCore
import Observation

/// Shows a notification when a period runs out, or plays a sound if notifications are off.
@MainActor @Observable
final class SystemAlerter: Alerting {
    /// What the person has allowed, as of the last check.
    private(set) var permission = NotificationPermission.notAsked
    /// The person has refused notifications or turned them off.
    var notificationsAreOff: Bool { permission == .refused && permissions.answer(.notifications) != .allowed }
    /// Called with the ending's id when the notification's Start button is pressed.
    @ObservationIgnored var onStart: (PeriodEnd.ID) -> Void = { _ in }

    /// Mantel's, for the button that allows notifications.
    var permissions = PermissionCenter()

    @ObservationIgnored private let store: PreferencesStore
    @ObservationIgnored private let sounds: SoundPlayer
    @ObservationIgnored private let makeSender: () -> (any NotificationSender)?
    @ObservationIgnored private lazy var sender = connectedSender()
    /// The ending that is still news. Work for any other one is out of date.
    @ObservationIgnored private var current: PeriodEnd.ID?
    /// The same for the simple timer. Neither takes the other's notification away.
    @ObservationIgnored private var countdown: UUID?
    @ObservationIgnored private var isAsking = false
    @ObservationIgnored private var lastCheck = 0

    /// `makeSender` is not called until notifications are first needed, and gives nil where there are none.
    init(
        store: PreferencesStore, sounds: SoundPlayer = SoundPlayer(),
        makeSender: @escaping () -> (any NotificationSender)? = { nil }
    ) {
        self.store = store
        self.sounds = sounds
        self.makeSender = makeSender
    }

    func prepare() {
        guard !isAsking, let sender else { return }
        isAsking = true
        Task {
            defer { isAsking = false }
            guard await checkPermission(with: sender) == .notAsked else { return }
            // A failure leaves the permission as it was, and the next ending plays a sound.
            try? await sender.requestPermission()
            await checkPermission(with: sender)
        }
    }

    func periodEnded(_ end: PeriodEnd) {
        clear()
        current = end.id
        announce(NotificationMessage(id: end.id, title: end.title, body: end.message, startTitle: end.startTitle, hasSound: true))
    }

    /// Plays the chosen sound and shows the notification.
    private func announce(_ message: NotificationMessage) {
        let preferences = store.current
        // The app's own sound needs no permission, so it need not wait for the notification.
        let played = preferences.alertSound != .system && sounds.play(preferences.alertSound, volume: preferences.alertVolume)
        let message = NotificationMessage(id: message.id, title: message.title, body: message.body, startTitle: message.startTitle, hasSound: !played)
        Task {
            let sent = await send(message)
            if !sent, !played, isNews(message.id) { sounds.beep() }
        }
    }

    func clear() {
        current = nil
        sender?.removeAll(except: countdown)
    }

    private func isNews(_ id: UUID) -> Bool { id == current || id == countdown }

    /// Checks the permission again, for example when the popover opens.
    func refreshPermission() {
        guard let sender else { return }
        Task { await checkPermission(with: sender) }
    }

    /// False if the notification was not shown.
    private func send(_ message: NotificationMessage) async -> Bool {
        guard let sender, await checkPermission(with: sender) == .allowed, isNews(message.id) else { return false }
        do { try await sender.send(message) } catch { return false }
        // The person may have moved on while it was being sent, after `clear` had already run.
        if !isNews(message.id) { sender.remove(message.id) }
        return true
    }

    @discardableResult
    private func checkPermission(with sender: any NotificationSender) async -> NotificationPermission {
        lastCheck += 1
        let check = lastCheck
        let answer = await sender.permission()
        // Answers can arrive out of order; only the newest counts.
        if check == lastCheck, permission != answer { permission = answer }
        return answer
    }

    private func connectedSender() -> (any NotificationSender)? {
        let sender = makeSender()
        sender?.onStart = { [weak self] in self?.onStart($0) }
        sender?.isCurrent = { [weak self] in self?.isNews($0) == true }
        return sender
    }
}

extension SystemAlerter: CountdownAlerting {
    /// For when Hourglass closes.
    func clearAll() {
        countdown = nil
        clear()
    }

    func countdownEnded(_ id: UUID, title: String, message: String) {
        if let countdown { clearCountdown(countdown) }
        countdown = id
        announce(NotificationMessage(id: id, title: title, body: message, startTitle: nil, hasSound: true))
    }

    func clearCountdown(_ id: UUID) {
        guard countdown == id else { return }
        countdown = nil
        sender?.remove(id)
    }
}
