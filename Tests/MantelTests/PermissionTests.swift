import AppKit
import FamilyKit
import LanternCore
import MantelCore
import SwiftUI
import Testing
@testable import Lantern
@testable import Mantel

// With the other real tools, one at a time, because they share one ShortcutHub.
extension RealTools {
@Suite(.serialized) struct OnePlaceTests {
    init() { ShortcutHub.shared = ShortcutHub(registrar: CountingRegistrar()) }

    @Test func oneGrantReachesOblongAndSatchel() async {
        let desk = Desk()
        desk.granted = false
        desk.switcher.followPermissions()
        await desk.turnOn(.oblong, .satchel)
        #expect(desk.switcher.board.state(.oblong) == .needs(.accessibility) && desk.switcher.board.state(.satchel) == .on)
        #expect(desk.switcher.missing(.satchel).map(\.need) == [.accessibility])
        #expect(desk.switcher.needsAttention == .oblong)
        desk.granted = true
        await eventually { desk.switcher.board.state(.oblong) == .on }
        #expect(desk.switcher.board.state(.oblong) == .on && desk.switcher.missing(.satchel).isEmpty)
        #expect(desk.prompts.isEmpty)
    }

    @Test func satchelAloneIsWatchedAndKeepsRunning() async {
        let desk = Desk()
        desk.switcher.followPermissions()
        #expect(desk.permissions.followed.isEmpty)
        await desk.turnOn(.satchel)
        await eventually { desk.permissions.followed == [.accessibility] }
        #expect(desk.permissions.followed == [.accessibility] && desk.switcher.missing(.satchel).isEmpty)
        desk.granted = false
        await eventually { !desk.switcher.missing(.satchel).isEmpty }
        #expect(desk.switcher.missing(.satchel).first?.text == "Pasting for you needs \(Need.accessibility.name).")
        #expect(desk.switcher.board.state(.satchel) == .on && desk.switcher.needsAttention == nil, "No warning for this one")
        await desk.switcher.board.turnOff(.satchel)
        await eventually { desk.permissions.followed.isEmpty }
        #expect(desk.permissions.followed.isEmpty)
    }

    /// The tool's own process notices, Mantel waits, and it starts again without a press.
    @Test func grabComesBackAfterScreenRecordingIsRemovedAndAllowedAgain() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "mantel-lost-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let program = folder.appending(path: "grab.sh"), removed = folder.appending(path: "removed")
        try "#!/bin/sh\nwhile read -r line; do [ \"$line\" = capture ] && [ -e \"$GRAB_FOLDER/removed\" ] && echo needs; done\n".write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        let desk = Desk()
        desk.makeGrab = { GrabTool(program: program, host: ToolHost(folder: folder, isPretend: false, permissions: desk.permissions)) }
        desk.switcher.followPermissions()
        await desk.turnOn(.grab)
        #expect(desk.switcher.board.state(.grab) == .on)
        try Data().write(to: removed)
        desk.granted = false
        desk.switcher.board.tool(.grab)?.open()
        await eventually { desk.switcher.board.state(.grab) == .needs(.screenRecording) }
        #expect(desk.switcher.board.state(.grab) == .needs(.screenRecording))
        try FileManager.default.removeItem(at: removed)
        desk.granted = true
        await eventually { desk.switcher.board.state(.grab) == .on }
        #expect(desk.switcher.board.state(.grab) == .on)
        await desk.switcher.board.turnOff(.grab)
    }

    @Test func lanternOptionsBroughtAcrossSaySo() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "mantel-lantern-\(UUID().uuidString)")
        var old = Preferences.initial
        old.darkAtSunset = true; old.bedtimeReminder = true
        try PreferencesFile(url: folder.appending(path: "settings.json")).save(old)
        let desk = Desk()
        desk.optional = .notAsked
        desk.makeLantern = { LanternTool(host: ToolHost(folder: folder, isPretend: true, permissions: desk.permissions)) }
        desk.switcher.followPermissions()
        await desk.turnOn(.lantern)
        await eventually { desk.switcher.missing(.lantern).count == 2 }
        #expect(Set(desk.switcher.missing(.lantern).map(\.need)) == [.notifications, .automation])
        #expect(desk.prompts.isEmpty, "Nothing is asked until someone presses the button")
        #expect(desk.switcher.board.state(.lantern) == .on && desk.switcher.needsAttention == nil)
        draw(ToolRow(id: .lantern, switcher: desk.switcher).padding().frame(width: 460), "row-lantern-brought-across")
        await desk.permissions.request(.automation)
        await desk.permissions.request(.notifications)
        #expect(desk.prompts == [.automation, .notifications] && desk.switcher.missing(.lantern).isEmpty)
        await desk.switcher.board.turnOff(.lantern)
    }

    @Test func generalSaysWhoIsWaiting() async {
        let desk = Desk()
        desk.granted = false
        desk.permissions.markAsked(.accessibility)
        desk.switcher.followPermissions()
        await desk.turnOn(.oblong, .hourglass)
        await eventually { desk.permissions.answer(.notifications) != nil }
        let rows = Need.allCases.map { desk.switcher.row($0) }
        #expect(rows.map(\.state) == [.needed, .notUsed, .allowed, .notUsed])
        #expect(rows[0].waiting == "Oblong is waiting for this." && rows[1].waiting == nil)
        #expect(rows[0].why == "Oblong moves windows. Satchel pastes for you.")
        desk.optional = .notAsked
        await desk.permissions.check(.notifications)
        #expect(desk.switcher.row(.notifications).state == .notAsked)
    }

    /// Everything about permissions goes through one object, and only General shows them.
    @Test func eachPermissionIsShownAndCheckedInOnePlace() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../..").standardizedFileURL
        var found: [String: Set<String>] = [:]
        let words = ["PermissionRow(", "PermissionWatch(", "AXIsProcessTrusted()", "CGRequestScreenCaptureAccess", "requestAuthorization", "AEDeterminePermissionToAutomateTarget",
                     "Privacy_Accessibility", "Privacy_ScreenCapture", "Privacy_Automation", "Notifications-Settings"]
        for part in ["Sources", "Tools"] {
            for case let path as String in FileManager.default.enumerator(atPath: root.appending(path: part).path)! where path.hasSuffix(".swift") {
                let text = try String(contentsOf: root.appending(path: "\(part)/\(path)"), encoding: .utf8)
                for word in words where text.contains(word) { found[word, default: []].insert((path as NSString).lastPathComponent) }
            }
        }
        #expect(found["PermissionRow("] == nil && found["PermissionWatch("] == nil)
        for word in words.dropFirst(2) { #expect(found[word] == ["SystemPermissions.swift"], "\(word)") }
    }

    @Test func aSeparateAppTakingOverShowsInTheMenuBar() async {
        let desk = Desk()
        await desk.turnOn(.satchel, .abacus)
        #expect(StatusItem.face(desk.switcher).warning == nil)
        desk.apps.open = [.satchel]
        await desk.switcher.board.recheck()
        #expect(StatusItem.face(desk.switcher).spoken == "Mantel, Satchel: The separate Satchel app is open")
        desk.apps.open = []
        await desk.switcher.board.recheck()
        #expect(StatusItem.face(desk.switcher).warning == nil)
    }

    @Test func aToolThatWorksCanStillWarn() async throws {
        let desk = Desk()
        await desk.turnOn(.abacus)
        let abacus = try #require(desk.switcher.board.tool(.abacus) as? PretendTool)
        abacus.warning = "A note couldn’t be saved"
        #expect(StatusItem.face(desk.switcher) == .init(text: nil, warning: .abacus, spoken: "Mantel, Abacus: A note couldn’t be saved"))
        #expect(desk.switcher.status(.abacus) == ("A note couldn’t be saved", true))
        draw(ToolRow(id: .abacus, switcher: desk.switcher).padding().frame(width: 460), "row-abacus-unsaved")
        abacus.warning = nil
        #expect(StatusItem.face(desk.switcher).warning == nil)
    }

    /// Otherwise nobody would hear of a note that can't be saved once its window is closed.
    @Test func aHiddenIconComesBackWhileAToolWarns() async throws {
        let desk = Desk()
        await desk.turnOn(.abacus, .oblong)
        #expect(desk.switcher.showsIcon)
        desk.switcher.settings.current.showsMenuBarIcon = false
        #expect(!desk.switcher.showsIcon)
        let abacus = try #require(desk.switcher.board.tool(.abacus) as? PretendTool)
        abacus.warning = "A note couldn’t be saved"
        #expect(desk.switcher.showsIcon)
        abacus.warning = nil
        #expect(!desk.switcher.showsIcon)
        desk.apps.open = [.oblong]
        await desk.switcher.board.recheck()
        #expect(desk.switcher.needsAttention == .oblong && !desk.switcher.showsIcon, "Nothing is lost here, so the icon stays hidden")
    }

    /// Otherwise Kettle would keep the Mac awake with nothing to show it.
    @Test func aHiddenIconComesBackWhileAToolHasASign() async throws {
        let desk = Desk()
        await desk.turnOn(.kettle)
        desk.switcher.settings.current.showsMenuBarIcon = false
        let kettle = try #require(desk.switcher.board.tool(.kettle) as? PretendTool)
        kettle.menuBarSign = nil
        #expect(!desk.switcher.showsIcon)
        kettle.menuBarSign = MenuBarSign(spoken: "Awake until 3:30 pm", width: 10) {}
        #expect(desk.switcher.showsIcon)
        kettle.menuBarSign = nil
        #expect(!desk.switcher.showsIcon)
    }

    @Test func permissionsAreWatchedCloselyWhileTheyAreOnScreen() {
        let desk = Desk()
        #expect(!desk.permissions.isShown)
        let settings = SettingsWindow(switcher: desk.switcher, actions: SettingsActions())
        settings.prepare(.general)
        #expect(desk.permissions.isShown)
        let welcome = WelcomeWindow(switcher: desk.switcher)
        welcome.prepare()
        settings.window?.close()
        #expect(desk.permissions.isShown, "The other one is still open")
        welcome.window?.close()
        #expect(!desk.permissions.isShown)
    }

    @Test func turningAToolOffMayBeTurnedDown() async throws {
        let desk = Desk()
        await desk.turnOn(.abacus)
        let abacus = try #require(desk.switcher.board.tool(.abacus) as? PretendTool)
        abacus.canClose = false
        #expect(!desk.switcher.board.mayClose())
        desk.switcher.set(.abacus, on: false)
        try await Task.sleep(for: .milliseconds(50))
        #expect(desk.switcher.board.state(.abacus) == .on)
        abacus.canClose = true
        #expect(desk.switcher.board.mayClose())
        desk.switcher.set(.abacus, on: false)
        await eventually { desk.switcher.board.state(.abacus) == .off }
        #expect(desk.switcher.board.state(.abacus) == .off)
    }

    /// Only made, never started, so it can run while Mantel is in use.
    @Test func satchelIsToldItIsInsideMantel() {
        let satchel = SatchelTool(command: ["/nowhere"], folder: URL(filePath: "/nowhere"))
        #expect(satchel.environment["SATCHEL_INSIDE"] == "Mantel" && satchel.environment["COPYQ_SETTINGS_PATH"] == "/nowhere")
    }

    @Test func changeOpensTheShortcutsPart() async {
        let desk = Desk()
        await desk.turnOn(.hourglass)
        let model = SettingsModel(switcher: desk.switcher, actions: SettingsActions())
        model.showShortcuts(of: .hourglass)
        #expect(model.page == .tool(.hourglass) && model.part == 2)
        model.page = .general
        model.page = .tool(.hourglass)
        #expect(model.part == 0)
    }

    /// General in a mixed state, and each page that says something is held back.
    @Test func pictures() async throws {
        let desk = Desk()
        desk.granted = false
        desk.optional = .refused
        desk.permissions.markAsked(.accessibility)
        desk.switcher.followPermissions()
        await desk.turnOn(.hourglass, .oblong, .satchel, .grab)
        await eventually { desk.permissions.answer(.notifications) != nil && !desk.switcher.missing(.satchel).isEmpty }
        let model = SettingsModel(switcher: desk.switcher, actions: SettingsActions())
        for page in [Page.general, .tools] {
            model.page = page
            draw(SettingsView(model: model), "blocked-\(page.title.lowercased())")
        }
        // As tall as it is, to see all of it.
        draw(Form { PermissionsSection(switcher: desk.switcher) }.formStyle(.grouped).frame(width: Measure.settingsWidth).fixedSize(horizontal: false, vertical: true), "blocked-permissions")
        let folder = FileManager.default.temporaryDirectory.appending(path: "mantel-blocked-\(UUID().uuidString)")
        var old = Preferences.initial
        old.darkAtSunset = true; old.bedtimeReminder = true
        try PreferencesFile(url: folder.appending(path: "settings.json")).save(old)
        let lantern = LanternTool(host: ToolHost(folder: folder, isPretend: true, permissions: desk.permissions))
        try await lantern.start()
        await desk.permissions.check(.automation)
        let satchel = SatchelTool(command: ["/nowhere"], folder: folder, permissions: desk.permissions)
        let grab = GrabTool(program: folder, host: ToolHost(folder: folder, isPretend: true))
        for (name, page) in [("lantern", lantern.pages[0]), ("satchel", satchel.pages[0]), ("grab", grab.pages[0])] {
            draw(page.content().formStyle(.grouped).familyTint().frame(width: Measure.settingsWidth).fixedSize(horizontal: false, vertical: true), "blocked-\(name)")
        }
        if let controls = lantern.controls { draw(controls.padding(Space.l).frame(width: Measure.popoverWidth).familyTint(), "blocked-lantern-panel") }
        await lantern.stop()
    }
}
}
