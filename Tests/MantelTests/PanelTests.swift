import AppKit
import FamilyKit
import MantelCore
import SwiftUI
import Testing
@testable import Mantel

@Observable final class PretendTool: Tool {
    let id: ToolID
    var status: String
    var extra: ToolButton?
    var shortcut: ShortcutKeys?
    var mainShortcut: MainShortcut? {
        [ToolID.hourglass: "Start or pause", .lantern: "Turn on or off", .grab: "Capture text", .abacus: "Show or hide"][id].map { title in MainShortcut(title) { [self] in KeyRecorder(id.name, keys: .constant(shortcut)) { _ in } } }
    }
    var shortcutSummary: String? { id == .oblong ? "31 shortcuts" : id == .satchel ? "In its own settings" : id == .kettle ? "K in Mantel’s list" : nil }
    var menuBarText: String?
    var menuBarSign: MenuBarSign?
    var controls: AnyView?
    var wants: Set<Need> = []
    @ObservationIgnored var onFailure: (String) -> Void = { _ in }
    @ObservationIgnored var onOpen: () -> Void = {}
    var pages: [ToolPage] { [ToolPage("Timer") { Form { Text("Timer settings") } }, ToolPage("Sounds") { Form { Text("Sound settings") } }, ToolPage("Shortcuts") { Form { Text("Shortcuts") } }] }

    init(_ id: ToolID) {
        self.id = id
        switch id {
        case .hourglass: wants = [.notifications]; status = "24:10 left, focus 1 of 4"; menuBarText = "24:10"; extra = ToolButton("Pause") {}; controls = AnyView(Text("24:10").font(.system(size: 48, weight: .light)).frame(maxWidth: .infinity))
        case .lantern: status = "Bedtime in 51 minutes"; extra = ToolButton("Pause 1 h") {}; controls = AnyView(Text("Warmth"))
        case .oblong: status = "Move the Safari window"; controls = AnyView(Text("Positions"))
        case .grab: status = "Copy text from the screen"; shortcut = ShortcutKeys(keyCode: 19, modifierFlags: 0x120000)
        case .satchel: status = "Open clipboard history"; wants = [.accessibility]
        case .abacus: status = "Open your notes"; extra = ToolButton("Quick Sum") {}; shortcut = ShortcutKeys(keyCode: 49, modifierFlags: 0xC0000)
        case .tray: status = "3 items"
        case .kettle:
            status = "Awake until 3:30 pm"; extra = ToolButton("Keep the Mac awake", isOn: true) {}; controls = AnyView(Text("1:59:40"))
            menuBarSign = MenuBarSign(spoken: "Awake until 3:30 pm", width: 10) { NSBezierPath(rect: NSRect(x: 0, y: 0, width: 10, height: 10)).fill() }
        }
    }
    func start() async throws {}
    func stop() async {}
    var canClose = true
    var warning: String?
    func mayClose() -> Bool { canClose }
    func open() { onOpen() }
}

final class PretendApps: SeparateApps {
    var open: Set<ToolID> = [], quits: [ToolID] = []
    func isOpen(_ id: ToolID) -> Bool { open.contains(id) }
    func quit(_ id: ToolID) { quits.append(id); open.remove(id) }
}

final class Desk {
    let root: URL, home: URL, apps = PretendApps()
    /// Whether macOS allows Accessibility and Screen Recording, and what it says about the other two.
    var granted = true, optional = PermissionAnswer.allowed
    var log: [String] = [], prompts: [Need] = []
    private var given: Set<Need> = []
    var makeGrab: (() -> any Tool)?, makeLantern: (() -> any Tool)?, makeHourglass: (() -> any Tool)?
    private(set) var switcher: Switcher!, panel: PanelModel!, permissions: PermissionCenter!

    init() {
        let base = FileManager.default.temporaryDirectory.appending(path: "mantel-ui-\(UUID().uuidString)")
        root = base.appending(path: "root"); home = base.appending(path: "home")
        try! FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        func answer(_ need: Need) -> PermissionAnswer { [.accessibility, .screenRecording].contains(need) ? granted ? .allowed : .refused : given.contains(need) ? .allowed : optional }
        permissions = PermissionCenter(mac: MacPermissions(
            now: { [.accessibility, .screenRecording].contains($0) ? answer($0) == .allowed : nil }, check: { need, _ in answer(need) },
            prompt: { [unowned self] in prompts.append($0); given.insert($0) }, openList: { _ in }), pause: .milliseconds(20))
        switcher = Switcher(root: root, settings: SettingsFile(folder: root), crashes: CrashGuard(folder: root), grace: .zero, apps: apps,
                            source: { [home] in ImportSource.find($0, home: home) { _ in nil } }, permissions: permissions) { [unowned self] id in
            if id == .grab, let makeGrab { return makeGrab() }
            if id == .lantern, let makeLantern { return makeLantern() }
            if id == .hourglass, let makeHourglass { return makeHourglass() }
            let tool = PretendTool(id)
            tool.onOpen = { [unowned self] in log.append("open \(id.rawValue)") }
            return tool
        }
        panel = PanelModel(switcher: switcher, go: Destinations(close: { [unowned self] in log.append("close"); panel?.reset() }, tools: { [unowned self] in log.append("tools") },
                                                                shortcuts: { [unowned self] in log.append("shortcuts of \($0.rawValue)") },
                                                                settings: { [unowned self] in log.append("settings") },
                                                                toolSettings: { [unowned self] in log.append("settings of \($0.rawValue)") }))
    }
    func turnOn(_ ids: ToolID...) async { for id in ids.isEmpty ? ToolID.allCases : ids { await switcher.board.turnOn(id) } }
    func giveOldData(_ id: ToolID) {
        let folder = home.appending(path: "Library/Application Support/\(id.name)")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try! Data("{}".utf8).write(to: folder.appending(path: "settings.json"))
    }
}

/// Switches ask their window whether it is in front, or they are drawn grey. It never takes the keyboard from anyone.
private final class FrontWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    @objc(hasKeyAppearance) var inFront: Bool { true }
    @objc(_hasActiveAppearance) var inFrontToo: Bool { true }
}

/// Draws a view offscreen. With MANTEL_PICTURES set, saves it there in light and dark.
@discardableResult func draw(_ view: some View, _ name: String, inFront: Bool = false) -> CGSize {
    var size = CGSize.zero
    for (suffix, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        let host = NSHostingView(rootView: view.environment(\.appearsActive, inFront).background(Color(nsColor: .windowBackgroundColor)))
        let window = (inFront ? FrontWindow.self : NSWindow.self).init(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: look)
        window.contentView = host
        size = host.fittingSize
        window.setContentSize(size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: .now + 0.05)
        guard let folder = ProcessInfo.processInfo.environment["MANTEL_PICTURES"], let picture = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
        host.cacheDisplay(in: host.bounds, to: picture)
        try? picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "\(name)-\(suffix).png"))
    }
    return size
}

/// A picture of one of this process's own windows, as macOS really draws it. Needs no permission.
func photograph(_ window: NSWindow, _ name: String) {
    guard let folder = ProcessInfo.processInfo.environment["MANTEL_PICTURES"] else { return }
    typealias Take = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    guard let take = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage").map({ unsafeBitCast($0, to: Take.self) }) else { return }
    window.setFrameOrigin(NSPoint(x: -4000, y: 200))
    window.orderFrontRegardless()
    RunLoop.main.run(until: .now + 0.4)
    if let image = take(.null, 8, UInt32(window.windowNumber), 1)?.takeRetainedValue() {
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }
    window.orderOut(nil)
}

func eventually(_ done: () -> Bool) async { for _ in 0..<300 where !done() { try? await Task.sleep(for: .milliseconds(10)) } }

@Suite(.serialized) struct PanelTests {
    @Test func theShortcutInTheListLeadsToWhereItIsChanged() async {
        let desk = Desk()
        await desk.turnOn(.grab)
        desk.panel.changeShortcut(of: .grab)
        #expect(desk.log == ["close", "shortcuts of grab"])
        let settings = SettingsWindow(switcher: desk.switcher, actions: SettingsActions())
        settings.prepareShortcuts(of: .grab)
        #expect(settings.model.page == .tool(.grab) && desk.switcher.board.tool(.grab)?.pages[settings.model.part].title == "Shortcuts")
        settings.window?.close()
    }

    @Test func theGearOpensSettingsStraightAway() {
        let desk = Desk()
        desk.panel.openSettings()
        #expect(desk.log == ["close", "settings"])
    }

    @Test func theGearOnAToolsPageOpensThatToolsSettings() async {
        let desk = Desk()
        await desk.turnOn(.lantern)
        desk.panel.press(.lantern)
        desk.panel.openSettings()
        #expect(desk.log == ["close", "settings of lantern"])
    }

    @Test func offToolsAreNotListed() async {
        let desk = Desk()
        #expect(desk.panel.rows.isEmpty)
        await desk.turnOn(.abacus, .hourglass)
        #expect(desk.panel.rows == [.hourglass, .abacus] && desk.panel.groups == [[.hourglass], [.abacus]])
    }

    @Test func oldDataIsNotOfferedOnceAToolHasItsOwn() async {
        let desk = Desk()
        await desk.turnOn(.lantern)
        await desk.switcher.board.turnOff(.lantern)
        desk.giveOldData(.lantern)
        await desk.turnOn(.lantern)
        #expect(desk.switcher.board.state(.lantern) == .on)
    }

    @Test func lettersReachEveryTool() async {
        let desk = Desk()
        await desk.turnOn()
        for (letter, id) in [("h", ToolID.hourglass), ("L", .lantern), ("o", .oblong), ("k", .kettle)] {
            #expect(desk.panel.handle(.letter(Character(letter))) && desk.panel.page == id)
            desk.panel.back()
        }
        for letter in "gsa" { #expect(desk.panel.handle(.letter(letter))) }
        #expect(desk.log == ["close", "open grab", "close", "open satchel", "close", "open abacus"], "The panel closes first")
        #expect(!desk.panel.handle(.letter("x")))
    }

    @Test func controlsKeepTheirOwnKeys() async {
        let desk = Desk()
        await desk.turnOn()
        desk.panel.press(.hourglass)
        #expect(!desk.panel.handle(.letter("g")) && !desk.panel.handle(.down))
        desk.panel.back()
        #expect(desk.panel.page == nil && desk.panel.selected == .hourglass)
        #expect(desk.panel.handle(.escape) && desk.log == ["close"])
    }

    @Test func arrowsAndReturn() async {
        let desk = Desk()
        await desk.turnOn(.lantern, .grab)
        #expect(!desk.panel.handle(.enter))
        for (key, expected) in [(PanelModel.Key.down, ToolID.lantern), (.down, .grab), (.down, .grab), (.up, .lantern), (.up, .lantern)] {
            #expect(desk.panel.handle(key) && desk.panel.selected == expected)
        }
        #expect(desk.panel.handle(.enter) && desk.panel.page == .lantern)
    }

    @Test func aToolWithAProblemLeadsToTools() async {
        let desk = Desk()
        desk.granted = false
        await desk.turnOn(.oblong)
        desk.panel.press(.oblong)
        #expect(desk.log == ["close", "tools"])
        #expect(desk.switcher.status(.oblong).text == "Waiting for permission")
    }

    @Test func theIconFollowsTheTools() async {
        let desk = Desk()
        #expect(StatusItem.face(desk.switcher) == .init(text: nil, warning: nil, spoken: "Mantel"))
        await desk.turnOn(.hourglass)
        #expect(StatusItem.face(desk.switcher) == .init(text: "24:10", warning: nil, spoken: "Mantel, 24:10"))
        await desk.turnOn(.kettle)
        #expect(StatusItem.face(desk.switcher) == .init(text: "24:10", warning: nil, spoken: "Mantel, 24:10, Awake until 3:30 pm", sign: .kettle))
        desk.granted = false
        await desk.turnOn(.oblong)
        #expect(StatusItem.face(desk.switcher).warning == .oblong)
        #expect(StatusItem.face(desk.switcher).spoken == "Mantel, Oblong: Waiting for permission, Awake until 3:30 pm")
    }

    /// Kettle may refuse to start, such as with a low battery, and says the same thing each time.
    @Test func aSwitchThatIsRefusedGoesBack() async throws {
        let desk = Desk()
        await desk.turnOn(.kettle)
        let kettle = try #require(desk.switcher.board.tool(.kettle) as? PretendTool)
        var clicks = 0
        kettle.extra = ToolButton("Keep the Mac awake", isOn: false) { clicks += 1; kettle.status = "Battery low, plug in first" }
        let host = NSHostingView(rootView: PanelRow(id: .kettle, model: desk.panel).frame(width: 288))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 288, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> NSSwitch? { view as? NSSwitch ?? view.subviews.lazy.compactMap(find).first }
        let control = try #require(find(host))
        for click in 1...3 {
            control.performClick(nil)
            try await Task.sleep(for: .milliseconds(300))
            #expect(clicks == click && control.state == .off)
        }
    }

    @Test func drawsKettlesLongestRows() async throws {
        let desk = Desk()
        await desk.turnOn(.kettle)
        let kettle = try #require(desk.switcher.board.tool(.kettle) as? PretendTool)
        for (name, text, button) in [("on", "Awake until you turn it off", ToolButton("Keep the Mac awake", isOn: true) {}), ("off", "Keep the Mac awake", ToolButton("Keep the Mac awake", isOn: false) {}),
                                     ("battery", "Awake until 20% battery", ToolButton("", isOn: true) {}), ("tomorrow", "Until 12:30 am tomorrow", ToolButton("", isOn: true) {}),
                                     ("button-on", "Awake until you turn it off", ToolButton("Stop") {}), ("button-off", "Keep the Mac awake", ToolButton("Start") {})] {
            kettle.status = text; kettle.extra = button
            draw(PanelView(model: desk.panel), "panel-kettle-\(name)", inFront: true)
        }
    }

    @Test func pictures() async {
        let desk = Desk()
        #expect(draw(PanelView(model: desk.panel), "panel-empty").width == 320)
        desk.granted = false
        await desk.turnOn(.oblong)
        desk.granted = true
        await desk.turnOn(.hourglass, .lantern, .kettle, .grab, .satchel, .abacus, .tray)
        #expect(draw(PanelView(model: desk.panel), "panel-list", inFront: true).width == 320)
        desk.panel.press(.hourglass)
        #expect(draw(PanelView(model: desk.panel), "panel-controls").width == 320)
    }
}

@Suite(.serialized) struct SettingsTests {
    @Test func everyPageIsOneSize() async {
        let desk = Desk()
        await desk.turnOn(.hourglass, .grab)
        desk.apps.open = [.abacus]
        await desk.turnOn(.abacus)
        desk.giveOldData(.lantern)
        await desk.turnOn(.lantern)
        desk.granted = false
        await desk.turnOn(.oblong)
        let model = SettingsModel(switcher: desk.switcher, actions: SettingsActions())
        for page in Page.all.flatMap(\.self) {
            model.page = page
            let size = draw(SettingsView(model: model), "settings-\(page.title.lowercased())")
            #expect(abs(size.width - 681) <= 1 && size.height == 560, "\(page.title): \(size)")
        }
    }

    @Test func shortcutsPageWithEverythingOn() async {
        let desk = Desk()
        await desk.turnOn()
        let model = SettingsModel(switcher: desk.switcher, actions: SettingsActions())
        model.page = .shortcuts
        #expect(draw(SettingsView(model: model), "shortcuts-all").height == 560)
    }

    @Test func oldDataIsAskedAboutOnce() async {
        let desk = Desk()
        desk.giveOldData(.lantern)
        await desk.turnOn(.lantern)
        #expect(desk.switcher.board.state(.lantern) == .hasOldData)
        await desk.switcher.bringAcross(.lantern)
        #expect(desk.switcher.board.state(.lantern) == .on)
        #expect(FileManager.default.fileExists(atPath: desk.root.appending(path: "Lantern/settings.json").path))
        await desk.switcher.board.turnOff(.lantern)
        await desk.turnOn(.lantern)
        #expect(desk.switcher.board.state(.lantern) == .on)
    }

    @Test func startFreshIsRemembered() async {
        let desk = Desk()
        desk.giveOldData(.oblong)
        await desk.turnOn(.oblong)
        await desk.switcher.startFresh(.oblong)
        #expect(desk.switcher.board.state(.oblong) == .on)
        #expect(!FileManager.default.fileExists(atPath: desk.root.appending(path: "Oblong").path))
        #expect(SettingsFile(folder: desk.root).current.answeredImport == [.oblong])
    }

    @Test func nothingIsCopiedWhileTheSeparateAppIsOpen() async {
        let desk = Desk()
        desk.giveOldData(.abacus)
        desk.apps.open = [.abacus]
        await desk.turnOn(.abacus)
        #expect(desk.switcher.board.state(.abacus) == .separateAppOpen)
        await desk.switcher.bringAcross(.abacus)
        #expect(!FileManager.default.fileExists(atPath: desk.root.appending(path: "Abacus").path))
        desk.switcher.quitSeparateApp(.abacus)
        await desk.switcher.board.recheck()
        #expect(desk.apps.quits == [.abacus] && desk.switcher.board.state(.abacus) == .hasOldData)
    }

    @Test func aFailedCopyCanBeTriedAgain() async throws {
        let desk = Desk()
        desk.giveOldData(.hourglass)
        await desk.turnOn(.hourglass)
        let file = desk.home.appending(path: "Library/Application Support/Hourglass/settings.json").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file)
        await desk.switcher.bringAcross(.hourglass)
        #expect(desk.switcher.copyProblems[.hourglass] != nil && desk.switcher.board.state(.hourglass) == .hasOldData)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file)
        await desk.switcher.bringAcross(.hourglass)
        #expect(desk.switcher.copyProblems[.hourglass] == nil && desk.switcher.board.state(.hourglass) == .on)
    }

    @Test func theRealWindow() async {
        let desk = Desk()
        await desk.turnOn(.hourglass, .grab)
        let settings = SettingsWindow(switcher: desk.switcher, actions: SettingsActions())
        settings.prepare(.tools)
        #expect(settings.window?.title == "Tools")
        if let window = settings.window { photograph(window, "window-settings") }
        settings.window?.close()
        #expect(settings.window == nil)
    }

    @Test func welcomePictures() async {
        let desk = Desk(), progress = WelcomeWindow.Progress()
        await desk.turnOn(.hourglass, .lantern)
        for step in 0...2 {
            progress.step = step
            #expect(draw(WelcomeView(progress: progress, switcher: desk.switcher) {}, "welcome-\(step + 1)") == CGSize(width: 500, height: 692))
        }
    }

    @Test func theDevBuildLooksNowhereReal() {
        let places = Places.current(bundleID: "local.mantel.dev", environment: [:])
        #expect(places.importHome == nil && !places.root.path.contains("Application Support"))
        #expect(ToolID.allCases.allSatisfy { places.importSource($0) == nil })
        #expect(Places.current(bundleID: nil, environment: [:]).isDev)
    }
}
