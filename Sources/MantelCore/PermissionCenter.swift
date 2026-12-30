import FamilyKit
import Foundation
import Observation
import SwiftUI

/// What macOS has to allow, in the order it is listed. Each is allowed once, for Mantel, whichever tools use it.
public nonisolated enum Need: String, CaseIterable, Codable, Sendable {
    case accessibility, screenRecording, notifications, automation

    /// What System Settings calls it.
    public var name: String { name(on: ProcessInfo.processInfo.operatingSystemVersion) }

    func name(on version: OperatingSystemVersion) -> String {
        switch self {
        // macOS 27.3 split this list in two, and kept the old word for apps that help people with disabilities.
        case .accessibility: (version.majorVersion, version.minorVersion) >= (27, 3) ? "System & App Protection Override" : "Device Control and Data Access"
        case .screenRecording: "Screen & System Audio Recording"
        case .notifications: "Notifications"
        case .automation: "Automation"
        }
    }

    /// macOS only says whether these are allowed, not whether it has asked. Mantel remembers that itself.
    var asksOnlyOnce: Bool { self == .accessibility || self == .screenRecording }
}

public nonisolated enum PermissionAnswer: Sendable { case allowed, refused, notAsked }

/// The questions to macOS. Tests make up the answers.
public struct MacPermissions {
    /// An answer that needs no waiting, where there is one.
    public var now: (Need) -> Bool?
    /// Never makes macOS ask. `afresh` doesn't trust what this process already believes. Nil if macOS can't say.
    public var check: (_ need: Need, _ afresh: Bool) async -> PermissionAnswer?
    /// Has macOS ask, which it does once.
    public var prompt: (Need) async -> Void
    /// Opens the right list in System Settings.
    public var openList: (Need) -> Void

    public init(now: @escaping (Need) -> Bool?, check: @escaping (Need, Bool) async -> PermissionAnswer?, prompt: @escaping (Need) async -> Void,
                openList: @escaping (Need) -> Void) {
        self.now = now
        self.check = check
        self.prompt = prompt
        self.openList = openList
    }

    /// Everything is allowed and nothing is asked. For the Dev build and tests.
    public static var allowed: MacPermissions { .init(now: { _ in true }, check: { _, _ in .allowed }, prompt: { _ in }, openList: { _ in }) }
}

/// The one place that asks for, checks and watches permissions.
@Observable public final class PermissionCenter {
    private var answers: [Need: PermissionAnswer] = [:]
    /// Those of Accessibility and Screen Recording that macOS has asked about.
    private var asked: Set<Need>
    /// What switched-on tools use. Nothing else is checked.
    public private(set) var followed: Set<Need> = []

    /// Called when an answer changes.
    @ObservationIgnored public var onChange: () -> Void = {}
    /// Called with what has been asked, to save it.
    @ObservationIgnored public var remember: (Set<Need>) -> Void = { _ in }

    @ObservationIgnored private let mac: MacPermissions
    @ObservationIgnored private let pause: Duration
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var closeUntil = ContinuousClock.now
    @ObservationIgnored private var windows: Set<ObjectIdentifier> = []
    /// Newest check of each, and the newest that has counted. Answers can arrive out of order.
    @ObservationIgnored private var checks: [Need: Int] = [:]
    @ObservationIgnored private var settled: [Need: Int] = [:]
    @ObservationIgnored private var asking: Set<Need> = []
    /// Taken away while this process may still believe it has them.
    @ObservationIgnored private var distrusted: Set<Need> = []
    @ObservationIgnored private var losses: [Need: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var quietUntil: [Need: ContinuousClock.Instant] = [:]

    /// - Parameter pause: between two looks while someone may be allowing something, which is for 60 looks after asking and while a window
    ///   shows permissions. Thirty times that otherwise.
    public init(mac: MacPermissions = .allowed, asked: Set<Need> = [], pause: Duration = .seconds(2)) {
        self.mac = mac
        self.asked = asked
        self.pause = pause
    }

    /// Nil until macOS has been asked, and while no tool uses it.
    public func answer(_ need: Need) -> PermissionAnswer? {
        guard let answer = answers[need] else { return nil }
        return answer == .refused && need.asksOnlyOnce && !asked.contains(need) ? .notAsked : answer
    }

    /// Known not to be allowed.
    public func isBlocked(_ need: Need) -> Bool { answers[need].map { $0 != .allowed } ?? false }

    /// For starting a tool: answers at once.
    public func isGranted(_ need: Need) -> Bool {
        if let now = mac.now(need), !distrusted.contains(need) {
            // A process that was already running may not hear that it may now see the screen, so its no only counts if nothing better is known.
            if now || need != .screenRecording || !followed.contains(need) || answers[need] == nil { set(now ? .allowed : .refused, for: need) }
        }
        return answers[need] == .allowed
    }

    /// Watches these and forgets the rest.
    public func follow(_ needs: Set<Need>) {
        guard needs != followed else { return }
        let new = needs.subtracting(followed)
        for need in followed.subtracting(needs) {
            answers[need] = nil
            settled[need] = checks[need]
        }
        followed = needs
        for need in new { Task { await check(need) } }
        watch()
    }

    /// Whether a window that shows permissions is open.
    public var isShown: Bool { !windows.isEmpty }
    public func shown(_ isOpen: Bool, in window: AnyObject) {
        if isOpen { windows.insert(ObjectIdentifier(window)); look() } else { windows.remove(ObjectIdentifier(window)) }
    }

    /// Looks at once, such as when the person comes back from System Settings.
    public func look() {
        for need in followed.subtracting([.automation]) { Task { await check(need) } }
        watch()
    }

    /// Someone is about to answer.
    private func watchClosely() {
        closeUntil = .now + pause * 60
        watch()
    }

    /// Starts looking again and again, at a pace that suits what is known now.
    private func watch() {
        watching?.cancel()
        watching = nil
        // Checking Automation starts System Events, so that is only done when someone is looking.
        let repeated = followed.subtracting([.automation])
        guard !repeated.isEmpty else { return }
        watching = Task { [weak self, pause] in
            while !Task.isCancelled {
                // Nobody is waiting for what macOS hasn't been asked about. A no may be meant, and each look at the screen starts a program.
                let isClose = self.map { $0.isShown || .now < $0.closeUntil } ?? false
                let isWaiting = isClose && repeated.contains { [nil, .refused].contains(self?.answer($0)) }
                try? await Task.sleep(for: isWaiting ? pause : pause * 30)
                guard !Task.isCancelled, let self else { return }
                for need in repeated where followed.contains(need) { await check(need) }
            }
        }
    }

    /// Looks again, without making macOS ask. True if it is allowed.
    @discardableResult public func check(_ need: Need) async -> Bool {
        guard !asking.contains(need), quietUntil[need].map({ $0 < .now }) ?? true else { return answers[need] == .allowed }
        checks[need, default: 0] += 1
        let number = checks[need]!
        // In a task of its own, as a check that is cut short would come back as a no.
        let answer = await Task { await mac.check(need, distrusted.contains(need)) }.value
        if let answer, number > settled[need, default: 0] {
            settled[need] = number
            learn(answer, about: need)
        }
        return answers[need] == .allowed
    }

    /// A tool found out that it no longer has this.
    public func lost(_ need: Need) {
        distrusted.insert(need)
        // It was allowed before, so the list is the place to go.
        markAsked(need)
        settled[need] = checks[need]
        // Told yes and then no twice within a minute, the answer isn't worth much. Without a pause the tool would start and stop for ever.
        if let last = losses[need], ContinuousClock.now - last < .seconds(60) { quietUntil[need] = .now + .seconds(60) }
        losses[need] = .now
        learn(.refused, about: need)
        watchClosely()
    }

    /// Has macOS ask if it hasn't yet. For when someone turns on an option that uses it.
    @discardableResult public func ask(_ need: Need) async -> Bool {
        quietUntil[need] = nil
        if await check(need) { return true }
        guard answer(need) == .notAsked, !asking.contains(need) else { return false }
        asking.insert(need)
        await mac.prompt(need)
        markAsked(need)
        asking.remove(need)
        defer { watchClosely() }
        return await check(need)
    }

    /// For a button: macOS asks the first time, and the right list opens after that.
    public func request(_ need: Need) async {
        quietUntil[need] = nil
        guard await !check(need), !asking.contains(need) else { return }
        if answer(need) == .notAsked { await ask(need) } else { mac.openList(need); watchClosely() }
    }

    public func markAsked(_ need: Need) {
        guard need.asksOnlyOnce, !asked.contains(need) else { return }
        asked.insert(need)
        remember(asked)
    }

    private func set(_ answer: PermissionAnswer, for need: Need) {
        if answer == .allowed { distrusted.remove(need) }
        if answers[need] != answer { answers[need] = answer }
    }

    private func learn(_ answer: PermissionAnswer, about need: Need) {
        let old = answers[need]
        set(answer, for: need)
        guard old != answer else { return }
        // At a pace that suits the new answer.
        if followed.contains(need) { watch() }
        onChange()
    }
}

/// macOS asks the first time. After that only System Settings can change the answer.
public struct AllowButton: View {
    let need: Need, permissions: PermissionCenter

    public init(need: Need, permissions: PermissionCenter) {
        self.need = need
        self.permissions = permissions
    }

    public var body: some View {
        Button(permissions.answer(need) == .refused ? "Open System Settings" : "Allow…") { Task { await permissions.request(need) } }
            .accessibilityLabel(permissions.answer(need) == .refused ? "Open System Settings for \(need.name)" : "Allow \(need.name)")
    }
}

/// One quiet line under an option that macOS is holding back, with the way to allow it.
public struct BlockedLine: View {
    let text: String, need: Need, permissions: PermissionCenter

    public init(_ text: String, need: Need, permissions: PermissionCenter) {
        self.text = text
        self.need = need
        self.permissions = permissions
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            AllowButton(need: need, permissions: permissions).controlSize(.small)
        }
    }
}
