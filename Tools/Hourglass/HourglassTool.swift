import AppKit
import FamilyKit
import HourglassCore
import MantelCore
import Observation
import SwiftUI

/// Hourglass inside Mantel.
@MainActor @Observable public final class HourglassTool: Tool {
    public let id = ToolID.hourglass
    @ObservationIgnored public var onFailure: (String) -> Void = { _ in }
    private let host: ToolHost
    private(set) var app: AppModel?
    @ObservationIgnored private(set) var windows: AppWindows?

    public init(host: ToolHost) { self.host = host }

    public func start() async throws {
        guard app == nil else { return }
        let defaults = host.choices
        let app = host.isPretend
            ? AppModel(folder: host.folder, soundOutput: Silence(), makeSender: { nil }, registrar: HubHotKeys(), defaults: defaults)
            : AppModel(folder: host.folder, makeSender: { [permissions = host.permissions] in SystemNotificationSender.make(permissions) }, registrar: HubHotKeys(), defaults: defaults)
        app.alerter.permissions = host.permissions
        let windows = AppWindows(app: app)
        windows.onShow = host.closePanel
        app.openPage = host.openPanel
        app.countdown.open()
        self.windows = windows
        self.app = app
    }

    /// Without this the simple timer would go on when Hourglass is switched on again.
    public func turnedOff() { app?.countdown.forget() }

    public func stop() async {
        guard let app else { return }
        windows?.close()
        app.timer.appWillQuit()
        app.statistics.saveBeforeQuitting()
        app.countdown.close()
        app.alerter.clearAll()
        app.widget.remove()
        app.hotKeys.update([:])
        ShortcutHub.shared.remove(.tool(.hourglass))
        windows = nil
        self.app = nil
    }

    // MARK: In the panel

    public var status: String {
        guard let app else { return "" }
        let timer = app.timer, countdown = app.countdown
        if countdown.state.isFinished { return countdown.words.done }
        switch app.arrangement {
        case .pomodoro: break
        case .timer:
            let name = countdown.state.name.isEmpty ? "" : ", \(countdown.state.name)"
            return countdown.state.isPaused ? "Paused, \(countdown.clockText) left\(name)" : "\(countdown.clockText) left\(name)"
        case .both:
            // Short, so that both times fit. The button says whether the Pomodoro is paused.
            let simple = "\(countdown.clockText) \(countdown.state.isPaused ? "paused" : countdown.words.name)"
            // The time of one that hasn't started would look as if it was running.
            return timer.state.phase == .idle ? "\(timer.state.period == .session ? "Session" : "Break") ready, \(simple)" : "\(timer.clockText) and \(simple)"
        }
        let clock = timer.clockText, state = timer.state
        return switch state.phase {
        case .idle: "\(clock) \(state.period.name)"
        case .running: "\(clock) left, \(state.period == .session ? state.positionText : state.period.name)"
        case .paused: "Paused, \(clock) left"
        case .overtime: "\(clock) past zero"
        }
    }

    public var extra: ToolButton? {
        guard let app else { return nil }
        // One that has ended comes first. Otherwise the button works the Pomodoro, if there is one.
        if app.countdown.state.isFinished || app.arrangement == .timer { return ToolButton(app.countdown.mainAction.title) { app.countdown.pressMain() } }
        return ToolButton(app.timer.mainAction.title) { if !app.countdown.answeredJustNow { app.timer.pressMain() } }
    }

    public var statusIsGood: Bool { app?.countdown.state.isFinished == true }

    /// One time only, and only once a timer has been started: the one that ends first. A paused one gives way.
    public var menuBarText: String? {
        guard let app, app.preferences.current.menuBarStyle != .icon else { return nil }
        let timer = app.timer, countdown = app.countdown
        // Read here, because working out what is left doesn't notice the seconds passing.
        let session = timer.clockText, simple = countdown.clockText
        if countdown.state.isRunning {
            let isSooner = countdown.state.remaining(at: countdown.now).displayedSeconds < timer.state.remaining(at: countdown.now).displayedSeconds
            if !timer.isRunning || isSooner { return simple }
        }
        if timer.state.phase != .idle { return session + (timer.state.isPaused ? " paused" : "") }
        return countdown.state.isPaused ? simple + " paused" : nil
    }

    public var shortcut: ShortcutKeys? { app?.preferences.current.hotKeys[HotKeyAction.toggle.rawValue]?.keys }

    public var mainShortcut: MainShortcut? {
        app.map { app in MainShortcut(HotKeyAction.toggle.title) { ShortcutsPane(preferences: app.preferences, hotKeys: app.hotKeys).recorder(for: .toggle) } }
    }

    public var controls: AnyView? {
        guard let app, let windows else { return nil }
        return AnyView(PopoverView(app: app, windows: windows))
    }

    public var wants: Set<Need> { [.notifications] }
    public var pages: [ToolPage] { app.map(AppWindows.settingsPages) ?? [] }
}

/// Hands Hourglass's shortcuts to Mantel, which says itself what is wrong with one.
@MainActor final class HubHotKeys: HotKeyRegistering {
    var onPress: (UInt32) -> Void = { _ in }
    private var wanted: [UInt32: KeyCombo] = [:]

    func register(_ combo: KeyCombo, id: UInt32) -> Bool {
        wanted[id] = combo
        apply()
        return true
    }
    func unregister(id: UInt32) {
        guard wanted.removeValue(forKey: id) != nil else { return }
        apply()
    }
    private func apply() {
        ShortcutHub.shared.set(wanted.sorted { $0.key < $1.key }.map { id, combo in
            .init(combo.keys, title: "Hourglass") { [weak self] in self?.onPress(id) }
        }, for: .tool(.hourglass))
    }
}

/// For tests and the Dev build.
@MainActor private final class Silence: SoundOutput {
    func play(_ samples: [Float], volume: Double, repeats: Bool) -> (any PlayingSound)? { nil }
    func watch(_ onEvent: @escaping @MainActor (SoundOutputEvent) -> Void) {}
    func beep() {}
}

extension Period {
    /// As it appears in the middle of a sentence.
    var name: String { title.lowercased() }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
