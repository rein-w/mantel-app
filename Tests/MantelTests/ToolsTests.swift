import AppKit
import FamilyKit
import HourglassCore
import MantelCore
import SwiftUI
import Synchronization
import Testing
@testable import Abacus
@testable import Hourglass
@testable import Kettle
@testable import Lantern
@testable import Mantel
@testable import Oblong
@testable import Tray

/// Counts what is held, without asking macOS for anything.
final class CountingRegistrar: ShortcutRegistering {
    var onPress: (UInt32) -> Void = { _ in }
    var onRelease: (UInt32) -> Void = { _ in }
    private(set) var held: [UInt32: ShortcutKeys] = [:]
    func register(_ keys: ShortcutKeys, id: UInt32) -> Bool { held[id] = keys; return true }
    func unregister(id: UInt32) { held[id] = nil }
    func press(_ keys: ShortcutKeys) { for (id, key) in held where key == keys { onPress(id); onRelease(id) } }
}

/// These share the one shortcut hub, so they take turns.
@Suite(.serialized) enum RealTools {}

extension RealTools {
/// The real tools, on made-up folders, with a pretend screen, no sound, no notifications and no shortcuts of the person's.
@Suite(.serialized) struct ToolsTests {
    private let base = FileManager.default.temporaryDirectory.appending(path: "mantel-tools-\(UUID().uuidString)")
    private let registrar = CountingRegistrar()
    private var hub: ShortcutHub { ShortcutHub.shared }

    init() {
        _ = NSApplication.shared
        ShortcutHub.shared = ShortcutHub(registrar: registrar)
    }

    private func host(_ id: ToolID) -> ToolHost { ToolHost(folder: base.appending(path: id.name), isPretend: true) }
    private func make(_ id: ToolID) -> any Tool {
        switch id {
        case .hourglass: HourglassTool(host: host(id))
        case .lantern: LanternTool(host: host(id))
        case .oblong: OblongTool(host: host(id))
        case .tray: TrayTool(host: host(id))
        case .kettle: KettleTool(host: host(id))
        default: AbacusTool(host: host(id))
        }
    }

    /// The part that does the work, which must be gone once the tool is off.
    private func inside(_ tool: any Tool) -> AnyObject? {
        switch tool {
        case let tool as HourglassTool: tool.app
        case let tool as LanternTool: tool.model
        case let tool as OblongTool: tool.app
        case let tool as AbacusTool: tool.main
        case let tool as TrayTool: tool.store
        case let tool as KettleTool: tool.kettle
        default: nil
        }
    }

    @Test(arguments: [ToolID.hourglass, .lantern, .oblong, .kettle, .abacus, .tray])
    func stoppingLeavesNothingBehind(_ id: ToolID) async throws {
        let tool = make(id), windows = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
        for _ in 1...2 {
            try await tool.start()
            weak let work = inside(tool)
            #expect(work != nil)
            _ = (tool.status, tool.controls, tool.pages, tool.extra, tool.shortcut)
            // Hourglass and Tray have no shortcuts until the person chooses some, and Kettle has none.
            #expect(registrar.held.isEmpty == [.hourglass, .tray, .kettle].contains(id))
            await tool.stop()
            #expect(registrar.held.isEmpty && hub.problems.isEmpty)
            #expect(Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber)).subtracting(windows).isEmpty)
            #expect(tool.controls == nil && tool.pages.isEmpty)
            for _ in 0..<100 where work != nil { try await Task.sleep(for: .milliseconds(20)) }
            #expect(work == nil, "\(id.name) is still doing something")
        }
    }

    @Test func toolsDoNotTakeEachOthersShortcuts() async throws {
        let tools = [ToolID.hourglass, .lantern, .oblong, .abacus].map(make)
        for tool in tools { try await tool.start() }
        #expect(hub.problems.isEmpty, "The shortcuts they come with don't clash")
        #expect(Set(registrar.held.values).count == registrar.held.count)
        let abacus = try #require(tools[3].shortcut)
        #expect(hub.otherUser(of: abacus, than: .tool(.oblong)) == "Abacus")
        for tool in tools { await tool.stop() }
        #expect(registrar.held.isEmpty)
    }

    @Test func everythingIsKeptInTheToolsFolder() async throws {
        let hourglass = HourglassTool(host: host(.hourglass))
        try await hourglass.start()
        hourglass.app?.preferences.current.sessionMinutes = 40
        await hourglass.stop()
        try await hourglass.start()
        #expect(hourglass.app?.preferences.current.sessionMinutes == 40 && hourglass.status == "40:00 session")
        await hourglass.stop()

        let abacus = AbacusTool(host: host(.abacus))
        try await abacus.start()
        abacus.settings?.precision = 7
        await abacus.stop()
        try await abacus.start()
        #expect(abacus.settings?.precision == 7)
        await abacus.stop()
        let folder = base.appending(path: "Abacus")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Notes").path).contains { $0.hasSuffix(".txt") || $0.hasSuffix(".md") })
        #expect(NSDictionary(contentsOf: folder.appending(path: "choices.plist"))?["precision"] as? Int == 7)
    }

    @Test func choicesFromTheSeparateAppAreUsedOnce() throws {
        let host = host(.abacus), old = host.folder.appending(path: Importer.preferencesFile)
        try FileManager.default.createDirectory(at: host.folder, withIntermediateDirectories: true)
        #expect((["precision": 2] as NSDictionary).write(to: old, atomically: true))
        let choices = host.choices
        #expect(choices.object(forKey: "precision") as? Int == 2)
        choices.set(5, forKey: "precision")
        #expect(host.choices.object(forKey: "precision") as? Int == 5)
    }

    @Test func hourglassInTheMenuBarAndPanel() async throws {
        let tool = HourglassTool(host: host(.hourglass))
        try await tool.start()
        #expect(tool.menuBarText == nil && tool.extra?.title == "Start")
        tool.extra?.action()
        #expect(tool.menuBarText != nil && tool.extra?.title == "Pause" && tool.status.contains("left, session 1 of 4"))
        tool.extra?.action()
        #expect(tool.menuBarText?.hasSuffix("paused") == true && tool.status.hasPrefix("Paused"))
        tool.app?.preferences.current.menuBarStyle = .icon
        #expect(tool.menuBarText == nil)
        await tool.stop()
    }

    @Test func drawsKettle() {
        func page(_ name: String, battery: Int = 80, sleepIsOff: Bool = false, _ then: (Kettle) -> Void) {
            let mac = Mac(hold: { _, _ in {} }, battery: { Battery(percent: battery, isCharging: false) }, sleepIsOff: { sleepIsOff }, watch: { _ in {} })
            let kettle = Kettle(mac: mac, clock: Time(), choices: SavedChoices(folder: nil))
            then(kettle)
            let size = draw(KettlePage(kettle: kettle).padding(Space.l).frame(width: Measure.popoverWidth).familyTint(), "kettle-\(name)", inFront: true)
            #expect(size.width == Measure.popoverWidth && size.height < 300)
            kettle.close()
        }
        page("off") { _ in }
        page("on") { $0.start(120) }
        page("endless") { $0.start(nil) }
        page("full") { kettle in kettle.start(240); for _ in 0..<50 { kettle.addHalfHour() } }
        page("low", battery: 15) { $0.start(60) }
        page("blocked", sleepIsOff: true) { $0.start(30) }
    }

    @Test func lanternPausesFromItsRow() async throws {
        let tool = LanternTool(host: host(.lantern))
        try await tool.start()
        #expect(tool.extra?.title == "Pause 1 h")
        tool.extra?.action()
        #expect(tool.extra?.title == "Resume" && tool.model?.pause != nil)
        tool.extra?.action()
        #expect(tool.model?.pause == nil)
        tool.model?.setOn(false)
        #expect(tool.extra?.title == "Turn On" && tool.status == "Off")
        await tool.stop()
    }

    @Test func aPositionWaitsForThePanelToGo() async throws {
        var log: [String] = []
        let tool = OblongTool(host: ToolHost(folder: base.appending(path: "Oblong"), isPretend: true, leavePanel: { log.append("left") }))
        // Never started, so nothing is moved.
        tool.perform(.leftHalf)
        for _ in 0..<50 where log.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(log == ["left"])
    }

    /// Each is changed right on the Shortcuts page, or says why not.
    @Test func everyToolHasAMainShortcutOrSaysWhatItHas() async throws {
        for id in [ToolID.hourglass, .lantern, .oblong, .kettle, .abacus, .tray] {
            let tool = make(id)
            #expect(tool.mainShortcut == nil && tool.shortcutSummary == nil, "\(id) isn't on yet")
            try await tool.start()
            #expect((tool.mainShortcut != nil) == (![.oblong, .kettle].contains(id)) && tool.openOwnSettings == nil)
            if let main = tool.mainShortcut { #expect(draw(main.recorder().familyTint(), "main-\(id.rawValue)").width >= Measure.recorderWidth) }
            await tool.stop()
        }
        let grab = GrabTool(program: base, host: ToolHost(folder: base, isPretend: true)), satchel = SatchelTool(command: ["/nowhere"], folder: base)
        #expect(grab.mainShortcut?.title == "Capture text")
        #expect(satchel.mainShortcut == nil && satchel.shortcutSummary == "In its own settings" && satchel.openOwnSettings != nil)
    }

    @Test func oblongCountsItsShortcuts() async throws {
        let tool = OblongTool(host: ToolHost(folder: base.appending(path: "Oblong"), isPretend: true))
        try await tool.start()
        let store = try #require(tool.app).store
        #expect(tool.shortcutSummary == "\(store.settings.shortcuts.count) shortcuts")
        store.settings.shortcuts = [:]
        #expect(tool.shortcutSummary == "None")
        await tool.stop()
    }

    @Test func drawsTheWidget() async throws {
        final class Clock: Sendable {
            let time = Mutex(ContinuousClock.now)
            func move(to instant: ContinuousClock.Instant) { time.withLock { $0 = instant } }
        }
        let now = ContinuousClock.now
        func timer(_ ago: Double?, period: Double = 1500, manual: Bool = false, then: (TimerModel) -> Void = { _ in }) -> TimerModel {
            let clock = Clock()
            let source = TimeSource(now: { clock.time.withLock { $0 } }, sleep: { _ in try await Task.sleep(for: .seconds(600)) })
            let model = TimerModel(settings: TimerSettings(session: .seconds(period), manualFinish: manual), time: source)
            if let ago {
                clock.move(to: now.advanced(by: .seconds(-ago)))
                model.send(.start)
                clock.move(to: now)
                model.pressMain()
                if model.state.isPaused { model.pressMain() }
            }
            then(model)
            return model
        }
        let states: [(String, TimerModel, Bool)] = [
            ("ready", timer(nil), false), ("running", timer(620), false), ("nearly", timer(1470), false),
            ("paused", timer(620) { $0.send(.pause) }, false), ("over", timer(1600), false), ("past", timer(1812, manual: true), false),
            ("break", timer(1600) { $0.startNext(after: $0.waiting!.id) }, false), ("long", timer(20, period: 7200) { $0.send(.pause) }, false),
            ("hover", timer(620), true), ("hover-over", timer(1600), true)
        ]
        for layout in WidgetLayout.allCases {
            draw(HStack(spacing: 16) {
                ForEach(states, id: \.0) { _, model, isHovered in
                    let display = WidgetDisplay()
                    let _ = (display.layout = layout, display.isHovered = isHovered)
                    WidgetView(timer: model, display: display) { _ in }.frame(width: layout.size.width, height: layout.size.height)
                }
            }.padding(16), "widget-\(layout.title.lowercased())")
        }
        #expect(states[4].1.waiting != nil && states[5].1.isOvertime && states[6].1.state.period == .shortBreak)
    }

    @Test func drawsEveryToolsPages() async throws {
        for id in [ToolID.hourglass, .lantern, .oblong, .kettle, .abacus, .tray] {
            let tool = make(id)
            try await tool.start()
            if let controls = tool.controls {
                let size = draw(controls.padding(Space.l).frame(width: Measure.popoverWidth).familyTint(), "controls-\(id.rawValue)")
                #expect(size.width == Measure.popoverWidth && size.height > 60 && size.height < 700)
            } else { #expect([.abacus, .tray].contains(id)) }
            for page in tool.pages {
                let size = draw(page.content().formStyle(.grouped).familyTint().frame(width: Measure.settingsWidth).fixedSize(horizontal: false, vertical: true), "page-\(id.rawValue)-\(page.title.lowercased())")
                #expect(size.height > 80)
            }
            await tool.stop()
        }
    }
}
}
