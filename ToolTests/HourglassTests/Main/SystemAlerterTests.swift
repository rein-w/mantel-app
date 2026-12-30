import Foundation
import HourglassCore
import Testing
@testable import Hourglass

@MainActor
final class FakeSender: NotificationSender {
    var onStart: (UUID) -> Void = { _ in }
    var isCurrent: (UUID) -> Bool = { _ in false }

    var status = NotificationPermission.allowed
    var answer = NotificationPermission.allowed
    var sendFails = false
    var holdsChecks = false
    var holdsSends = false
    private(set) var checks = 0
    private(set) var requests = 0
    private(set) var attempts: [NotificationMessage] = []
    /// What the person can see.
    private(set) var showing: [NotificationMessage] = []

    func permission() async -> NotificationPermission {
        checks += 1
        let result = status
        while holdsChecks { await Task.yield() }
        return result
    }

    func requestPermission() async throws { requests += 1; status = answer }

    func send(_ message: NotificationMessage) async throws {
        attempts.append(message)
        while holdsSends { await Task.yield() }
        struct Failed: Error {}
        if sendFails { throw Failed() }
        showing.append(message)
    }

    func remove(_ id: UUID) { showing.removeAll { $0.id == id } }
    func removeAll(except kept: UUID?) { showing.removeAll { $0.id != kept } }
}

@MainActor @Suite(.timeLimit(.minutes(1)))
struct SystemAlerterTests {
    private let sender = FakeSender()
    private let output = FakeSoundOutput()
    private let store = PreferencesStore(file: nil)
    private let alerter: SystemAlerter
    private let end = PeriodEnd(finished: .session, next: .shortBreak, nextLength: .seconds(60))

    init() {
        alerter = SystemAlerter(store: store, sounds: SoundPlayer(output: output), makeSender: { [sender] in sender })
    }

    /// Lets everything already under way finish.
    private func settle() async { for _ in 0..<200 { await Task.yield() } }

    @Test func sendsOneNotificationWithTheSystemSound() async {
        alerter.periodEnded(end)
        await settle()
        #expect(sender.showing == [NotificationMessage(
            id: end.id, title: end.title, body: end.message, startTitle: "Start Break", hasSound: true
        )])
        #expect(output.beeps == 0 && output.played.isEmpty)
    }

    @Test func hasNoButtonWhenTheNextPeriodStartedItself() async {
        alerter.periodEnded(PeriodEnd(finished: .session, next: .shortBreak, nextLength: .seconds(60), nextStartsByItself: true))
        await settle()
        #expect(sender.showing.count == 1 && sender.showing[0].startTitle == nil)
    }

    @Test func playsAChosenSoundOnceAndSendsASilentNotification() async {
        store.current.alertSound = .glass
        store.current.alertVolume = 0.4
        alerter.periodEnded(end)
        await settle()
        #expect(sender.showing.map(\.hasSound) == [false])
        #expect(output.played.map(\.volume) == [0.4])
        #expect(output.played.first?.samples == SoundSamples.alert(.glass))
        #expect(output.beeps == 0)
    }

    @Test(arguments: [NotificationPermission.refused, .notAsked]) func beepsWithoutPermission(status: NotificationPermission) async {
        sender.status = status
        alerter.periodEnded(end)
        await settle()
        #expect(sender.attempts.isEmpty)
        #expect(output.beeps == 1)
        #expect(sender.requests == 0)
    }

    @Test func playsAChosenSoundOnceWithoutPermission() async {
        sender.status = .refused
        store.current.alertSound = .bell
        alerter.periodEnded(end)
        await settle()
        #expect(output.played.count == 1 && output.beeps == 0)
    }

    @Test func beepsWhenSendingFails() async {
        sender.sendFails = true
        alerter.periodEnded(end)
        await settle()
        #expect(output.beeps == 1)
    }

    @Test func usesTheSystemSoundWhenAChosenOneCannotPlay() async {
        store.current.alertSound = .bell
        output.fails = true
        alerter.periodEnded(end)
        await settle()
        #expect(sender.showing.map(\.hasSound) == [true])
    }

    @Test func beepsWhereThereAreNoNotifications() async {
        let alerter = SystemAlerter(store: store, sounds: SoundPlayer(output: output), makeSender: { nil })
        alerter.prepare(); alerter.clear(); alerter.refreshPermission()
        alerter.periodEnded(end)
        await settle()
        #expect(output.beeps == 1)
        #expect(!alerter.notificationsAreOff)
    }

    // MARK: Out-of-date alerts

    @Test func clearRemovesWhatIsShowing() async {
        alerter.periodEnded(end)
        await settle()
        alerter.clear()
        #expect(sender.showing.isEmpty)
    }

    @Test(arguments: [NotificationPermission.allowed, .refused])
    func nothingAppearsAfterClearDuringTheCheck(status: NotificationPermission) async {
        sender.status = status
        sender.holdsChecks = true
        alerter.periodEnded(end)
        await eventually { sender.checks == 1 }
        alerter.clear()
        sender.holdsChecks = false
        await settle()
        #expect(sender.attempts.isEmpty && output.beeps == 0)
    }

    @Test(arguments: [false, true]) func nothingRemainsAfterClearDuringTheSend(fails: Bool) async {
        sender.holdsSends = true
        sender.sendFails = fails
        alerter.periodEnded(end)
        await eventually { sender.attempts.count == 1 }
        alerter.clear()
        #expect(!sender.isCurrent(end.id))
        sender.holdsSends = false
        await settle()
        #expect(sender.showing.isEmpty && output.beeps == 0)
    }

    @Test func onlyTheNewestEndingRemains() async {
        let newer = PeriodEnd(finished: .shortBreak, next: .session, nextLength: .seconds(1200))
        sender.holdsSends = true
        alerter.periodEnded(end)
        await eventually { sender.attempts.count == 1 }
        alerter.periodEnded(newer)
        await eventually { sender.attempts.count == 2 }
        sender.holdsSends = false
        await settle()
        #expect(sender.showing.map(\.id) == [newer.id])
        #expect(sender.isCurrent(newer.id) && !sender.isCurrent(end.id))
    }

    // MARK: Permission and the button

    @Test func asksOnlyOnce() async {
        sender.status = .notAsked
        sender.answer = .refused
        alerter.prepare(); alerter.prepare()
        #expect(!alerter.notificationsAreOff)
        await settle()
        #expect(sender.requests == 1)
        #expect(alerter.notificationsAreOff)
        alerter.prepare()
        await settle()
        #expect(sender.requests == 1)
    }

    @Test func refreshFollowsTheSetting() async {
        for (status, isOff) in [(NotificationPermission.notAsked, false), (.refused, true), (.allowed, false)] {
            sender.status = status
            alerter.refreshPermission()
            await settle()
            #expect(alerter.notificationsAreOff == isOff)
        }
        #expect(sender.requests == 0)
    }

    @Test func anOlderCheckDoesNotReplaceANewerOne() async {
        sender.status = .refused
        sender.holdsChecks = true
        alerter.refreshPermission()
        await eventually { sender.checks == 1 }
        sender.status = .allowed
        alerter.refreshPermission()
        await eventually { sender.checks == 2 }
        sender.holdsChecks = false
        await settle()
        #expect(!alerter.notificationsAreOff)
    }

    @Test func theButtonPassesOnTheEnding() {
        var started: [UUID] = []
        alerter.onStart = { started.append($0) }
        alerter.clear()   // connects to the sender
        sender.onStart(end.id)
        #expect(started == [end.id])
    }

    @Test func usesNoNotificationCenterUntilNeeded() {
        var made = 0
        let alerter = SystemAlerter(store: store, sounds: SoundPlayer(output: output), makeSender: { made += 1; return nil })
        #expect(made == 0)
        alerter.clear()
        #expect(made == 1)
    }

    /// The whole app, as other tests create it, must not reach macOS notifications.
    @Test func theAppsOwnAlerterIsSafeOutsideAnApp() {
        #expect(!Bundle.isRunningAsApp)
        let app = AppModel(folder: nil)
        app.timer.send(.start)
        app.alerter.refreshPermission()
        app.timer.send(.stop)
    }
}
