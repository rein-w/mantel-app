import AbacusData
import AbacusSupport
import AppKit
import FamilyKit
import MantelCore
import Observation
import SwiftUI

/// Abacus inside Mantel: its notes window, its quick sum box, its rates and its menus.
@MainActor @Observable public final class AbacusTool: NSObject, Tool, NSMenuItemValidation {
    public let id = ToolID.abacus
    public let status = "Open your notes"
    public private(set) var warning: String?
    @ObservationIgnored public var onFailure: (String) -> Void = { _ in }

    @ObservationIgnored private let host: ToolHost
    private(set) var settings: AppSettings?
    @ObservationIgnored private var store: NoteStore?
    @ObservationIgnored private(set) var main: MainWindowController?
    @ObservationIgnored private(set) var quick: QuickPanelController?
    @ObservationIgnored private var rates: RatesModel?
    /// A run-loop timer, not a task: it reloads the notes list, which must wait while a menu is open.
    @ObservationIgnored private var minuteTimer: Timer?
    @ObservationIgnored private var ratesTask: Task<Void, Never>?
    /// Mantel's own menus, while Abacus's are up.
    @ObservationIgnored private var otherMenu: NSMenu?
    @ObservationIgnored private var menu: NSMenu?
    /// The app to go back to when the notes are put away.
    @ObservationIgnored private var previous: NSRunningApplication?

    public init(host: ToolHost) { self.host = host }

    public func start() async throws {
        guard main == nil else { return }
        let settings = AppSettings(store: host.choices)
        NoteStore.defaultFolder = host.folder.appending(path: "Notes", directoryHint: .isDirectory)
        RateStore.defaultCacheURL = host.folder.appending(path: "rates.json")
        let store = NoteStore(folder: settings.notesFolderPath.map { URL(filePath: $0, directoryHint: .isDirectory) } ?? NoteStore.defaultFolder)
        let main = MainWindowController(settings: settings, store: store), rates = RatesModel()
        main.onOpenSettings = host.openSettings
        main.onSaveProblem = { [weak self] in self?.warning = $0 ? "A note couldn’t be saved" : nil }
        self.settings = settings
        self.store = store
        self.main = main
        self.rates = rates
        menu = MainMenu.build(app: self, main: main)
        // Building them made them the app's window and help menus, which they are only while the notes are in front.
        NSApp.windowsMenu = nil
        NSApp.helpMenu = nil
        main.openInitialNote()

        settings.observe { [weak self] key in self?.settingChanged(key) }
        registerShortcuts()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(ratesDidUpdate), name: RateStore.didUpdateNotification, object: nil)
        center.addObserver(self, selector: #selector(windowBecameKey), name: NSWindow.didBecomeKeyNotification, object: main.window)
        center.addObserver(self, selector: #selector(windowResignedKey), name: NSWindow.didResignKeyNotification, object: main.window)
        center.addObserver(self, selector: #selector(windowWillClose), name: NSWindow.willCloseNotification, object: main.window)
        center.addObserver(self, selector: #selector(appBecameActive), name: NSApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(appResignedActive), name: NSApplication.didResignActiveNotification, object: nil)

        RateStore.shared.loadCache()
        rates.sync()
        startMinuteTimer()
        guard !host.isPretend else { return }
        rates.update(force: false)
        ratesTask = Task { [weak self] in
            // Time asleep does not count.
            while (try? await Task.sleep(for: .seconds(3600), clock: .suspending)) != nil { self?.rates?.update(force: false) }
        }
    }

    public func save() -> Bool { main?.saveNow() ?? true }
    public func mayClose() -> Bool { main?.mayClose() ?? true }

    public func stop() async {
        guard let main else { return }
        minuteTimer?.invalidate()
        minuteTimer = nil
        ratesTask?.cancel()
        ratesTask = nil
        ShortcutHub.shared.remove(.tool(.abacus))
        quick?.close()
        main.saveNow()
        if main.window.isVisible || main.window.isMiniaturized { main.window.close() }
        // Closing it tried to save once more.
        main.discard()
        NotificationCenter.default.removeObserver(self)
        putMenuBack()
        self.main = nil
        quick = nil
        rates = nil
        store = nil
        settings = nil
        menu = nil
    }

    // MARK: In the panel

    public var extra: ToolButton? {
        ToolButton("Quick Sum") { [weak self] in
            guard let self else { return }
            Task {
                // It closes when another app takes the keyboard, so it waits for that to be over.
                await self.host.leavePanel()
                self.quickPanel?.show()
            }
        }
    }

    public var shortcut: ShortcutKeys? { settings?.hotKey?.keys }
    public var mainShortcut: MainShortcut? {
        guard let settings, let rates else { return nil }
        return MainShortcut("Show or hide") { SettingsView(tab: .shortcuts, settings: settings, rates: rates).mainRecorder }
    }
    public func open() { openMainWindow() }

    public var pages: [ToolPage] {
        guard let settings, let rates else { return [] }
        return SettingsView.pages(settings: settings, rates: rates, actions: SettingsActions(
            chooseNotesFolder: { [weak self] in self?.chooseNotesFolder() },
            revealNotesFolder: { [weak self] in if let folder = self?.store?.folder { NSWorkspace.shared.activateFileViewerSelecting([folder]) } },
            resetNotesFolder: { settings.notesFolderPath = nil }))
    }

    // MARK: Showing and hiding

    func openMainWindow() {
        guard let main else { return }
        let front = NSWorkspace.shared.frontmostApplication
        if let app = front == .current ? host.frontApp() : front { previous = app }
        // In the Dock and ⌘Tab while the notes are open, so they can be found again.
        if !host.isPretend { NSApp.setActivationPolicy(.regular) }
        NSApp.unhide(nil)
        NSApp.activate()
        main.showWindow()
    }

    /// The shortcut brings the notes forward, or puts them away if they already are.
    func toggleWindow() {
        guard let main else { return }
        if NSApp.isActive, main.window.isVisible, main.window.isKeyWindow { main.window.close() } else { openMainWindow() }
    }

    @objc private func windowWillClose() {
        putMenuBack()
        guard !host.isPretend else { return }
        NSApp.setActivationPolicy(.accessory)
        let others = NSApp.windows.filter { $0 !== main?.window && $0.isVisible && $0.canBecomeMain }
        if NSApp.isActive, let next = others.first {
            // Leaving the Dock can put Mantel's other windows behind those of other apps.
            NSApp.activate()
            next.makeKeyAndOrderFront(nil)
        } else if NSApp.isActive, let previous, !previous.isTerminated {
            NSApp.yieldActivation(to: previous)
            previous.activate(from: .current)
        }
        previous = nil
    }

    @objc private func windowBecameKey() {
        guard let menu, NSApp.mainMenu !== menu else { return }
        otherMenu = NSApp.mainMenu
        NSApp.mainMenu = menu
    }
    @objc private func windowResignedKey() {
        // A sheet or a panel of the notes still wants their menus.
        guard main?.window.attachedSheet == nil else { return }
        putMenuBack()
    }
    private func putMenuBack() {
        guard let menu, NSApp.mainMenu === menu else { return }
        NSApp.mainMenu = otherMenu
        otherMenu = nil
    }

    private var quickPanel: QuickPanelController? {
        if quick == nil, let settings { quick = QuickPanelController(settings: settings) }
        return quick
    }

    // MARK: Changes

    private func registerShortcuts() {
        guard let settings else { return }
        var entries: [ShortcutHub.Entry] = []
        if let keys = settings.hotKey?.keys { entries.append(.init(keys, title: "Show or hide Abacus") { [weak self] in self?.toggleWindow() }) }
        if let keys = settings.quickHotKey?.keys { entries.append(.init(keys, title: "Quick sum") { [weak self] in self?.quickPanel?.toggle() }) }
        ShortcutHub.shared.set(entries, for: .tool(.abacus))
    }

    private func settingChanged(_ key: AppSettings.Key) {
        switch key {
        case .hotKey, .quickHotKey: registerShortcuts()
        case .precision, .dollarCurrency, .globals: quick?.refresh()
        default: break
        }
    }

    private func startMinuteTimer() {
        let timer = Timer(timeInterval: 60, target: self, selector: #selector(minuteTick), userInfo: nil, repeats: true)
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .default)
        minuteTimer = timer
    }
    @objc private func minuteTick() { main?.minuteTick() }
    @objc private func appBecameActive() { if main?.isOpen == true { main?.refreshFromDisk() } }
    @objc private func appResignedActive() { main?.saveNow() }
    @objc private func ratesDidUpdate() {
        rates?.sync()
        main?.evaluate()
        quick?.refresh()
    }

    // MARK: Its menus

    @objc func updateRates(_ sender: Any?) { rates?.update(force: true) }
    @objc func showSettings(_ sender: Any?) {
        rates?.sync()
        host.openSettings()
    }
    @objc func showQuickCalculation(_ sender: Any?) { quickPanel?.show() }
    @objc func chooseTheme(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let mode = ThemeMode(rawValue: raw) { settings?.theme = mode }
    }
    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(chooseTheme(_:)) {
            menuItem.state = (menuItem.representedObject as? String) == settings?.theme.rawValue ? .on : .off
        }
        return true
    }

    private func chooseNotesFolder() {
        guard let settings, let store else { return }
        let panel = NSOpenPanel()
        panel.title = "Notes Folder"
        panel.message = "Abacus keeps each note as a text file in this folder."
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = store.folder
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            settings.notesFolderPath = url.standardizedFileURL.path == NoteStore.defaultFolder.standardizedFileURL.path ? nil : url.path
        }
        if let window = NSApp.keyWindow, window !== main?.window { panel.beginSheetModal(for: window, completionHandler: finish) } else {
            panel.begin(completionHandler: finish)
        }
    }
}
