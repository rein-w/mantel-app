import Abacus
import AppKit
import FamilyKit
import Hourglass
import Kettle
import Lantern
import MantelCore
import Oblong
import Tray

/// Where Mantel keeps things. The Dev build stays away from everything real.
struct Places {
    let root: URL
    /// The home folder to look in for the separate apps' data. Nil looks nowhere.
    let importHome: URL?
    let isDev: Bool

    static func current(bundleID: String? = Bundle.main.bundleIdentifier, environment: [String: String] = ProcessInfo.processInfo.environment) -> Places {
        if bundleID == "local.mantel.app" {
            return Places(root: .applicationSupportDirectory.appending(path: "Mantel"), importHome: .homeDirectory, isDev: false)
        }
        let root = environment["MANTEL_HOME"].map { URL(filePath: $0) }
            ?? FileManager.default.temporaryDirectory.appending(path: "Mantel Dev \(ProcessInfo.processInfo.processIdentifier)")
        return Places(root: root, importHome: environment["MANTEL_IMPORT_HOME"].map { URL(filePath: $0) }, isDev: true)
    }

    var grabProgram: URL { Bundle.main.bundleURL.appending(path: "Contents/Helpers/Grab.app/Contents/MacOS/Grab") }

    var satchelCommand: [String] {
        let app = Bundle.main.bundleURL.appending(path: "Contents/Helpers/Satchel.app/Contents/MacOS/Satchel").path
        guard isDev else { return [app] }
        // Kept away from the real history, even by mistake.
        let home = NSHomeDirectory(), real = [".config/copyq", "Library/Application Support/copyq"].map { "(subpath \"\(home)/\($0)\")" }.joined()
        return ["/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)(deny file-read* file-write* \(real))", app]
    }

    /// The Dev build doesn't record what the person copies unless asked.
    var satchelOptions: [String: String] {
        SatchelTool.mantelOptions.merging(isDev && !isLive ? ["check_clipboard": "false"] : [:]) { $1 }
    }

    /// Whether a Dev build may take shortcuts and notice the separate apps.
    var isLive: Bool { !isDev || ProcessInfo.processInfo.environment["MANTEL_LIVE"] == "1" }

    func importSource(_ id: ToolID) -> ImportSource? {
        importHome.flatMap { home in
            ImportSource.find(id, home: home) { domain in
                guard isDev else { return UserDefaults.standard.persistentDomain(forName: domain) }
                let file = home.appending(path: "Library/Preferences/\(domain).plist")
                return (try? Data(contentsOf: file)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
            }
        }
    }
}

/// Connects everything.
final class AppController: NSObject, NSApplicationDelegate {
    private let places = Places.current()
    private var switcher: Switcher!, hub: ShortcutHub!
    private var status: StatusItem!, settings: SettingsWindow!, welcome: WelcomeWindow!
    private var permissions: PermissionCenter!, appsWatch: NSKeyValueObservation?, signals: [any DispatchSourceSignal] = []
    private var isStopping = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0 != .current }) {
            // Opening the running copy again makes it show its settings.
            if let url = other.bundleURL { NSWorkspace.shared.open(url) }
            exit(0)
        }
        let file = SettingsFile(folder: places.root)
        hub = ShortcutHub(registrar: places.isLive ? CarbonShortcuts() : NoShortcuts())
        ShortcutHub.shared = hub
        permissions = PermissionCenter(mac: places.isLive ? .system(grab: places.grabProgram) : .allowed, asked: file.current.asked)
        switcher = Switcher(root: places.root, settings: file, crashes: CrashGuard(folder: places.root), apps: places.isLive ? RunningApps() : NoApps(),
                            source: places.importSource, permissions: permissions) { [unowned self] in makeTool($0) }
        settings = SettingsWindow(switcher: switcher, actions: SettingsActions(
            userOf: { [unowned self] in hub.userOf($0, asking: .mantel) },
            recording: { [unowned self] in $0 ? hub.pause() : hub.resume() }, shortcutProblem: { [unowned self] in hub.problem(with: switcher.settings.current.panelShortcut, for: .mantel) },
            acknowledgements: Bundle.main.url(forResource: "Acknowledgements", withExtension: "txt"), quit: { NSApp.terminate(nil) }))
        welcome = WelcomeWindow(switcher: switcher)
        status = StatusItem(switcher: switcher, go: Destinations(
            tools: { [unowned self] in settings.show(.tools) }, shortcuts: { [unowned self] in settings.showShortcuts(of: $0) }, settings: { [unowned self] in settings.show() }, toolSettings: { [unowned self] in settings.show(.tool($0)) },
            about: { [unowned self] in settings.show(.about) }, quit: { NSApp.terminate(nil) }))
        NSApp.mainMenu = makeMainMenu()
        followSettings()
        switcher.followPermissions()

        // macOS sends no launch or quit notification for menu bar apps, which most of the separate ones are.
        appsWatch = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            Task { @MainActor in
                self?.recheck()
                // One of them may have had a shortcut that a tool wants.
                self?.hub.retry()
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wokeUp), name: NSWorkspace.didWakeNotification, object: nil)
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            // Not from here: quitting waits for tools to stop, and they need the main queue, which this handler holds.
            source.setEventHandler { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
            source.resume()
            signals.append(source)
        }
        recheck()
        if !file.current.hasSeenWelcome { welcome.show() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // The Dock icon is there for Abacus's notes, so a click on it brings them back.
        if NSApp.windows.contains(where: { $0.isMiniaturized || $0.isVisible && $0.canBecomeMain }) { return true }
        switcher.settings.current.hasSeenWelcome ? settings.show() : welcome.show()
        return false
    }

    /// The person may have allowed something in System Settings meanwhile.
    func applicationDidBecomeActive(_ notification: Notification) { permissions?.look() }

    /// Everything saves and puts itself away before Mantel goes.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isStopping, switcher != nil else { return .terminateLater }
        // Asks only about text that can't be saved. Without an answer it stays open.
        guard switcher.board.mayClose() else { return .terminateCancel }
        isStopping = true
        Task {
            await switcher.board.stopAll()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func recheck() { Task { await switcher.board.recheck() } }

    @objc private func wokeUp() {
        hub.retry()
        Task { await switcher.board.wokeUp() }
    }

    /// Applies Mantel's own settings now and whenever they change.
    private func followSettings() {
        let current = withObservationTracking { switcher.settings.current } onChange: { [weak self] in
            Task { @MainActor in self?.followSettings() }
        }
        guard let keys = current.panelShortcut else { return hub.remove(.mantel) }
        hub.set([.init(keys, title: "Open Mantel") { [weak self] in self?.status.toggle() }], for: .mantel)
    }

    private func makeTool(_ id: ToolID) -> any Tool {
        let host = ToolHost(folder: places.root.appending(path: id.name), isPretend: !places.isLive, permissions: permissions,
                            openSettings: { [weak self] in self?.settings.show(.tool(id)) }, closePanel: { [weak self] in self?.status.close() }, openPanel: { [weak self] in self?.status.show(id) },
                            leavePanel: { [weak self] in await self?.status.leave() }, frontApp: { [weak self] in self?.status.frontApp }, iconPlace: { [weak self] in self?.status.iconPlace })
        return switch id {
        case .hourglass: HourglassTool(host: host)
        case .lantern: LanternTool(host: host)
        case .oblong: OblongTool(host: host)
        case .abacus: AbacusTool(host: host)
        case .tray: TrayTool(host: host)
        case .kettle: KettleTool(host: host)
        case .grab: GrabTool(program: places.grabProgram, host: host)
        case .satchel: SatchelTool(command: places.satchelCommand, folder: host.folder, options: places.satchelOptions, permissions: permissions)
        }
    }

    /// Shown only while one of Mantel's windows is in front, but its shortcuts are needed there.
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title), parent = NSMenuItem()
            for item in items { menu.addItem(withTitle: item.0, action: item.1, keyEquivalent: item.2) }
            parent.submenu = menu
            main.addItem(parent)
        }
        add("Mantel", [("Settings…", #selector(showSettings), ","), ("Quit Mantel", #selector(NSApplication.terminate), "q")])
        add("Edit", [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"), ("Cut", #selector(NSText.cut), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                     ("Paste", #selector(NSText.paste), "v"), ("Select All", #selector(NSText.selectAll), "a")])
        add("Window", [("Close", #selector(NSWindow.performClose), "w"), ("Minimise", #selector(NSWindow.performMiniaturize), "m")])
        return main
    }
    @objc private func showSettings() { settings.show() }
}

/// For the Dev build: leaves the person's running apps alone.
final class NoApps: SeparateApps {
    func isOpen(_ id: ToolID) -> Bool { false }
    func quit(_ id: ToolID) {}
}
