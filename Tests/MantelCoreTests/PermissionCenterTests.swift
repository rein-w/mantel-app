import Foundation
import Testing
@testable import MantelCore

/// A made-up macOS that writes down what it is asked.
final class PretendMac {
    var answers: [Need: PermissionAnswer] = [.accessibility: .refused, .screenRecording: .refused, .notifications: .notAsked, .automation: .notAsked]
    /// What a program that was already running still believes about the screen.
    var oldAnswer: Bool?
    var afterPrompt = PermissionAnswer.allowed
    /// How long an answer takes. Asking about the screen starts a program.
    var delay: Duration?
    /// Whether a slow answer is the one from when it was asked.
    var isOldWhenSlow = false
    private(set) var log: [String] = [], checks: [Need: Int] = [:]
    /// How often it was asked. None yet is possible on a busy Mac.
    func looks(_ need: Need) -> Int { checks[need, default: 0] }

    var permissions: MacPermissions {
        MacPermissions(
            now: { [self] need in
                switch need {
                case .accessibility: answers[need] == .allowed
                case .screenRecording: oldAnswer ?? (answers[need] == .allowed)
                default: nil
                }
            },
            check: { [self] need, afresh in
                checks[need, default: 0] += 1
                let asked = answers[need]
                if delay != nil, isOldWhenSlow { try? await Task.sleep(for: delay!); return asked }
                if let delay { try? await Task.sleep(for: delay) }
                // As when the program that looks at the screen is cut off before it can say yes.
                if Task.isCancelled { return .refused }
                if need == .screenRecording, !afresh, oldAnswer == true { return .allowed }
                return answers[need]
            },
            prompt: { [self] in log.append("prompt \($0.rawValue)"); answers[$0] = afterPrompt },
            openList: { [self] in log.append("open \($0.rawValue)") })
    }
}

func eventually(_ done: () -> Bool) async { for _ in 0..<300 where !done() { try? await Task.sleep(for: .milliseconds(10)) } }

@Suite struct PermissionCenterTests {
    let mac = PretendMac()
    private func center(asked: Set<Need> = []) -> PermissionCenter { PermissionCenter(mac: mac.permissions, asked: asked, pause: .milliseconds(20)) }

    @Test func macOSAsksTheFirstTimeAndTheListOpensAfterThat() async {
        mac.afterPrompt = .refused
        var remembered: Set<Need> = []
        let center = center()
        center.remember = { remembered = $0 }
        for need in Need.allCases {
            await center.request(need)
            await center.request(need)
        }
        #expect(mac.log == Need.allCases.flatMap { ["prompt \($0.rawValue)", "open \($0.rawValue)"] }, "Never both at once")
        #expect(remembered == [.accessibility, .screenRecording], "macOS remembers the others itself")
        let later = self.center(asked: remembered)
        await later.request(.accessibility)
        #expect(mac.log.last == "open accessibility")
    }

    @Test func screenRecordingRemovedThenAllowedAgain() async {
        mac.answers[.screenRecording] = .allowed
        let center = PermissionCenter(mac: mac.permissions, asked: [.screenRecording], pause: .milliseconds(200))
        center.follow([.screenRecording])
        await eventually { center.answer(.screenRecording) == .allowed }
        // Taken away. This process still believes it has it, and only Grab notices.
        mac.oldAnswer = true
        mac.answers[.screenRecording] = .refused
        center.lost(.screenRecording)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(center.answer(.screenRecording) == .refused && !center.isGranted(.screenRecording))
        // Allowed again, without any app coming to the front.
        mac.answers[.screenRecording] = .allowed
        await eventually { center.answer(.screenRecording) == .allowed }
        #expect(center.answer(.screenRecording) == .allowed && center.isGranted(.screenRecording))
    }

    @Test func anAnswerOnlyANewProgramHearsIsBelieved() async {
        mac.oldAnswer = false
        let center = center(asked: [.screenRecording])
        #expect(!center.isGranted(.screenRecording))
        center.follow([.screenRecording])
        mac.answers[.screenRecording] = .allowed
        await eventually { center.answer(.screenRecording) == .allowed }
        #expect(center.isGranted(.screenRecording))
    }

    @Test func losingItTwiceInARowWaits() async {
        mac.answers[.screenRecording] = .allowed
        let center = center()
        center.follow([.screenRecording])
        await eventually { center.answer(.screenRecording) == .allowed }
        center.lost(.screenRecording)
        await eventually { center.answer(.screenRecording) == .allowed }
        center.lost(.screenRecording)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(center.answer(.screenRecording) == .refused, "Or Grab would start and stop for ever")
        await center.request(.screenRecording)
        #expect(center.answer(.screenRecording) == .allowed, "Someone asking for it doesn't wait")
    }

    @Test func onlyWhatIsUsedIsChecked() async {
        let center = center(asked: [.accessibility])
        try? await Task.sleep(for: .milliseconds(60))
        #expect(mac.checks.isEmpty)
        center.follow([.accessibility, .automation])
        await eventually { mac.looks(.accessibility) >= 4 }
        #expect(mac.checks[.automation] == 1, "Every check starts System Events, so it isn't repeated by itself")
        #expect(mac.checks[.screenRecording] == nil && mac.checks[.notifications] == nil)
        center.follow([])
        try? await Task.sleep(for: .milliseconds(60))
        let before = mac.checks
        try? await Task.sleep(for: .milliseconds(100))
        #expect(mac.checks == before && center.answer(.accessibility) == nil && mac.log.isEmpty)
    }

    @Test func whatWasNeverAskedForIsCheckedSlowly() async {
        mac.answers[.notifications] = .notAsked
        let slow = PermissionCenter(mac: mac.permissions, pause: .milliseconds(200))
        slow.follow([.accessibility, .notifications])
        try? await Task.sleep(for: .milliseconds(850))
        #expect(mac.looks(.notifications) <= 2 && mac.looks(.accessibility) <= 2, "Slowly, not every 200 ms")
        // The person says yes in System Settings, a moment after macOS asked.
        mac.afterPrompt = .refused
        await slow.request(.accessibility)
        mac.answers[.accessibility] = .allowed
        let start = ContinuousClock.now
        await eventually { slow.answer(.accessibility) == .allowed }
        #expect(ContinuousClock.now - start < .milliseconds(700), "Now someone is waiting")
    }

    /// Each look at Screen Recording starts a program, so a no that stays a no must not cost much.
    @Test func aRefusalIsWatchedCloselyOnlyForAWhile() async {
        let center = PermissionCenter(mac: mac.permissions, asked: [.screenRecording], pause: .milliseconds(20))
        center.follow([.screenRecording])
        try? await Task.sleep(for: .milliseconds(300))
        #expect(mac.looks(.screenRecording) <= 2, "Nobody asked for it since Mantel opened")
        await center.request(.screenRecording)
        let asked = mac.looks(.screenRecording)
        await eventually { mac.looks(.screenRecording) >= asked + 6 }
        #expect(mac.looks(.screenRecording) >= asked + 6)
        // Close for 60 looks, which is two minutes in the app.
        try? await Task.sleep(for: .milliseconds(1800))
        let later = mac.looks(.screenRecording)
        try? await Task.sleep(for: .milliseconds(500))
        #expect(mac.looks(.screenRecording) <= later + 1)
    }

    @Test func aRefusalIsWatchedCloselyWhileItIsOnScreen() async {
        let center = PermissionCenter(mac: mac.permissions, asked: [.accessibility], pause: .milliseconds(200))
        center.follow([.accessibility])
        await eventually { center.answer(.accessibility) == .refused }
        let window = NSObject(), before = mac.looks(.accessibility)
        center.shown(true, in: window)
        await eventually { mac.looks(.accessibility) >= before + 6 }
        #expect(mac.looks(.accessibility) >= before + 6 && center.isShown)
        center.shown(false, in: window)
        try? await Task.sleep(for: .milliseconds(60))
        let after = mac.looks(.accessibility)
        try? await Task.sleep(for: .milliseconds(900))
        #expect(mac.looks(.accessibility) <= after + 1 && !center.isShown)
    }

    @Test func comingToTheFrontLooksAtOnce() async {
        let center = PermissionCenter(mac: mac.permissions, asked: [.accessibility], pause: .seconds(60))
        center.follow([.accessibility, .automation])
        await eventually { center.answer(.accessibility) == .refused && mac.checks[.automation] == 1 }
        mac.answers[.accessibility] = .allowed
        center.look()
        await eventually { center.answer(.accessibility) == .allowed }
        #expect(center.answer(.accessibility) == .allowed && mac.checks[.automation] == 1)
    }

    @Test func aCheckCountsEvenIfAnotherHasBegun() async {
        let center = PermissionCenter(mac: mac.permissions, asked: [.accessibility], pause: .seconds(60))
        center.follow([.accessibility])
        await eventually { center.answer(.accessibility) == .refused }
        mac.answers[.accessibility] = .allowed
        mac.delay = .milliseconds(100)
        let before = mac.looks(.accessibility), click = Task { await center.request(.accessibility) }
        await eventually { mac.looks(.accessibility) > before }
        mac.delay = .seconds(2)
        center.look()
        await click.value
        #expect(center.answer(.accessibility) == .allowed && mac.log.isEmpty, "System Settings isn't opened for nothing")
    }

    @Test func anOldAnswerNeverReplacesANewerOne() async {
        let center = PermissionCenter(mac: mac.permissions, asked: [.accessibility], pause: .seconds(60))
        center.follow([.accessibility])
        await eventually { center.answer(.accessibility) == .refused }
        mac.isOldWhenSlow = true
        mac.delay = .milliseconds(300)
        let before = mac.looks(.accessibility), old = Task { await center.check(.accessibility) }
        await eventually { mac.looks(.accessibility) > before }
        mac.delay = nil
        mac.answers[.accessibility] = .allowed
        #expect(await center.check(.accessibility))
        _ = await old.value
        #expect(center.answer(.accessibility) == .allowed)
    }

    @Test func whatIsNoLongerUsedIsLeftOutOfTheRoundToo() async {
        // Accessibility and notifications are looked at one after the other. The set decides the order, so each is tried as the one that goes.
        for gone in [Need.accessibility, .notifications] {
            let mac = PretendMac(), kept: Need = gone == .accessibility ? .notifications : .accessibility
            mac.answers = [.accessibility: .refused, .notifications: .refused]
            let center = PermissionCenter(mac: mac.permissions, asked: [.accessibility], pause: .milliseconds(100))
            center.follow([.accessibility, .notifications])
            await eventually { center.answer(.accessibility) == .refused && center.answer(.notifications) == .refused }
            mac.delay = .milliseconds(150)
            let window = NSObject()
            center.shown(true, in: window)
            let before = mac.looks(kept) + mac.looks(gone)
            // Partway through a round of the watcher.
            await eventually { mac.looks(kept) + mac.looks(gone) >= before + 3 }
            center.follow([kept])
            let after = mac.looks(gone)
            try? await Task.sleep(for: .milliseconds(400))
            #expect(mac.looks(gone) == after && center.answer(gone) == nil, "\(gone)")
        }
    }

    @Test func aCheckIsNeverCutShort() async {
        mac.answers[.screenRecording] = .allowed
        mac.oldAnswer = false
        let center = center(asked: [.screenRecording])
        center.follow([.screenRecording])
        await eventually { center.answer(.screenRecording) == .allowed }
        var changes = 0
        center.onChange = { changes += 1 }
        // Another tool is switched on during a look.
        mac.delay = .milliseconds(150)
        let before = mac.looks(.screenRecording)
        await eventually { mac.looks(.screenRecording) > before }
        center.follow([.screenRecording, .notifications])
        try? await Task.sleep(for: .milliseconds(60))
        #expect(center.answer(.screenRecording) == .allowed && changes == 0)
        await eventually { center.answer(.notifications) != nil }
        #expect(center.answer(.screenRecording) == .allowed)
    }

    @Test func aRefusalFoundOnOpeningSettingsIsWatchedClosely() async {
        mac.answers[.accessibility] = .allowed
        // Every 200 ms when watched closely, and every 6 s when not.
        let center = PermissionCenter(mac: mac.permissions, asked: [.accessibility], pause: .milliseconds(200))
        center.follow([.accessibility])
        await eventually { center.answer(.accessibility) == .allowed }
        mac.answers[.accessibility] = .refused
        mac.delay = .milliseconds(5)
        center.shown(true, in: self.mac)
        await eventually { center.answer(.accessibility) == .refused }
        let began = ContinuousClock.now
        mac.answers[.accessibility] = .allowed
        await eventually { center.answer(.accessibility) == .allowed }
        #expect(center.answer(.accessibility) == .allowed && .now - began < .seconds(4))
    }

    @Test func namesFollowTheVersion() {
        func version(_ minor: Int) -> OperatingSystemVersion { .init(majorVersion: 27, minorVersion: minor, patchVersion: 0) }
        #expect(Need.accessibility.name(on: version(0)) == "Device Control and Data Access")
        #expect(Need.accessibility.name(on: version(3)) == "System & App Protection Override")
        #expect(Need.accessibility.name(on: .init(majorVersion: 28, minorVersion: 0, patchVersion: 0)) == "System & App Protection Override")
        #expect(Need.screenRecording.name(on: version(3)) == "Screen & System Audio Recording")
    }

    @Test func whatWasAskedIsKept() throws {
        let folder = temporaryFolder()
        SettingsFile(folder: folder).current.asked = [.accessibility]
        #expect(SettingsFile(folder: folder).current.asked == [.accessibility])
    }
}
