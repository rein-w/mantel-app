import AppKit
import FamilyKit
import MantelCore
import OblongCore
import SwiftUI

/// Connects the settings, shortcuts and window engine.
final class AppController: NSObject {
    let store: SettingsStore
    let system = AXWindowSystem()
    let isGranted: () -> Bool
    private(set) var isRunning = false
    private(set) var isRecording = false

    private lazy var engine = Engine(system: system, planner: planner)
    private lazy var snapper = DragSnapper(engine: engine, system: system)
    private lazy var todo = TodoMode(system: system)
    private let hotKeys = HotKeys()
    private let askForAccess: () -> Void

    private var planner: Planner { Planner(repeatMode: store.settings.repeatMode, gap: CGFloat(store.settings.gap)) }

    init(store: SettingsStore = SettingsStore(file: SettingsStore.defaultFile), isGranted: @escaping () -> Bool = { true }, askForAccess: @escaping () -> Void = {}) {
        self.store = store
        self.isGranted = isGranted
        self.askForAccess = askForAccess
    }

    // MARK: Starting

    func start() {
        guard !isRunning else { return }
        store.onChange = { [weak self] in self?.settingsChanged(from: $0) }
        isRunning = true
        let ignored: (pid_t) -> Bool = { [weak self] in
            guard let id = NSRunningApplication(processIdentifier: $0)?.bundleIdentifier else { return false }
            return self?.store.settings.ignoredApps.contains(id) ?? false
        }
        snapper.isIgnored = ignored
        apply(store.settings)
        reflowTodo()

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(updateShortcuts), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification] {
            workspace.addObserver(self, selector: #selector(stopDragging), name: name, object: nil)
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(todoAppChanged), name: name, object: nil)
        }
    }

    /// Lets go of every shortcut and observer. Windows stay where they are.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        store.onChange = nil
        snapper.isRunning = false
        setRecording(false)
        hotKeys.replaceAll(with: [])
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        Pill.shared.hide()
    }

    // MARK: Actions

    func perform(_ action: Action) {
        switch engine.perform(action) {
        case .moved, .unchanged: if Pill.shared.text != nil { Pill.shared.hide() }
        case .nothingToRestore: Pill.shared.show("Nothing to restore", .info)
        case .rejected:
            guard isGranted() else { return askForAccess() }
            let front = NSWorkspace.shared.frontmostApplication
            let isAllowed = front.map(Access.isAllowed) ?? true
            Pill.shared.show((isAllowed ? engine.refusal(of: action) : .other).message, .info)
        }
    }

    func blocker() -> Refusal? { engine.blocker() }

    func reflowTodo() {
        todo.reflow(store.settings)
    }

    /// Nobody asked for the Todo app just now, so leave the focus where it is.
    @objc private func displaysChanged() {
        todo.reflow(store.settings, raising: false)
    }

    @objc private func todoAppChanged(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        guard let id = app?.bundleIdentifier, id == store.settings.activeTodoApp else { return }
        Task {
            // A new app takes a moment to open its window.
            for _ in 0..<20 {
                todo.reflow(store.settings, raising: false)
                if system.todoSidebar != nil || app?.isTerminated == true { return }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    /// The release of the mouse button isn't reported once the screen is locked or asleep.
    @objc private func stopDragging() {
        snapper.cancel()
    }

    // MARK: Settings

    private func settingsChanged(from old: Settings) {
        let new = store.settings
        guard isRunning else { return }
        apply(new)
        // The width isn't included because it changes with every step of its arrows.
        if new.activeTodoApp != old.activeTodoApp { reflowTodo() }
    }

    private func apply(_ settings: Settings) {
        engine.planner = planner
        engine.movesCursorAcrossDisplays = settings.movesCursorAcrossDisplays
        system.todoSidebar?.width = CGFloat(settings.todoWidth)
        snapper.restoresSize = settings.restoresSizeWhenUnsnapped
        snapper.isRunning = settings.snapsByDragging
        updateShortcuts()
    }

    /// Shortcuts are off while an ignored app is in front.
    @objc private func updateShortcuts() {
        let settings = store.settings
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard isRunning, !settings.ignoredApps.contains(front ?? "") else {
            hotKeys.replaceAll(with: [])
            return
        }
        var shortcuts = settings.shortcuts.map { action, shortcut in (shortcut, { [weak self] in _ = self?.perform(action) }) }
        if settings.showsTodo, let reflow = settings.reflowShortcut {
            shortcuts.append((reflow, { [weak self] in _ = self?.reflowTodo() }))
        }
        hotKeys.replaceAll(with: shortcuts)
    }

    func userOf(_ shortcut: Shortcut) -> String? {
        usersOf(shortcut).first ?? ShortcutHub.shared.otherUser(of: shortcut.keys, than: .tool(.oblong))
    }

    private func usersOf(_ shortcut: Shortcut) -> [String] {
        let settings = store.settings
        return settings.shortcuts.filter { $0.value == shortcut }.map(\.key.name)
            + (settings.showsTodo && settings.reflowShortcut == shortcut ? ["Reflow Todo"] : [])
    }

    /// Why a shortcut that is set doesn't work, as far as macOS says.
    func problem(with shortcut: Shortcut?) -> String? {
        guard let shortcut, let problem = ShortcutHub.shared.problem(with: shortcut.keys, for: .tool(.oblong)) else { return nil }
        // Only a file edited by hand or imported can use one twice.
        return usersOf(shortcut).count > 1 ? "This shortcut is used twice in Oblong." : problem
    }

    func setRecording(_ on: Bool) {
        guard on != isRecording else { return }
        isRecording = on
        on ? ShortcutHub.shared.pause() : ShortcutHub.shared.resume()
    }
}

extension Refusal {
    var message: String {
        switch self {
        case .noWindow: "No window to move"
        case .dialog: "Close the dialog first"
        case .fullScreen: "Leave full screen first"
        case .oneDisplay: "Only one display is connected"
        case .other: "Oblong can’t move this window"
        }
    }
}
