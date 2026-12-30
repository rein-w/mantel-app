import FamilyKit
import SwiftUI

/// The eight tools, in the order they are listed.
public nonisolated enum ToolID: String, CaseIterable, Codable, Sendable {
    case hourglass, lantern, oblong, kettle, grab, satchel, abacus, tray

    public var name: String { rawValue.capitalized }
    /// The key that reaches it once the panel is open.
    public var letter: Character { rawValue.first! }

    public var summary: String {
        switch self {
        case .hourglass: "Focus timer"
        case .lantern: "Warms the screen in the evening"
        case .oblong: "Moves and resizes windows"
        case .kettle: "Keeps the Mac awake"
        case .grab: "Copies text from the screen"
        case .satchel: "Clipboard history"
        case .abacus: "Notes that do the sums"
        case .tray: "Holds files while you move them"
        }
    }

    /// Apps that do the same job and use the same shortcuts or files, so only one may run.
    public var separateAppIDs: [String] {
        switch self {
        case .hourglass: ["local.hourglass.timer"]
        case .lantern: ["local.lantern.screen"]
        case .oblong: ["app.oblong.Oblong"]
        case .grab: ["local.grab.textcapture"]
        case .satchel: ["local.satchel.clipboard", "io.github.hluk.CopyQ", "com.copyq.copyq"]
        case .abacus: ["local.abacus.notepad"]
        case .tray: ["local.tray.test"]
        case .kettle: []
        }
    }

    /// What it can't work without. See `Tool.wants` for the rest.
    public var need: Need? {
        switch self {
        case .oblong: .accessibility
        case .grab: .screenRecording
        default: nil
        }
    }
}

/// A second button on a tool's row, such as Pause. With `isOn` it is a switch, and the title is only spoken.
public struct ToolButton {
    public let title: String, isOn: Bool?, action: () -> Void
    public init(_ title: String, isOn: Bool? = nil, action: @escaping () -> Void) {
        self.title = title
        self.isOn = isOn
        self.action = action
    }
}

/// A small picture beside Mantel's menu bar icon while a tool is doing something, such as Kettle.
public struct MenuBarSign {
    public let spoken: String, width: CGFloat
    /// Fills and strokes in a place `width` wide and 16 high, from the bottom left. The colour is set already.
    public let draw: () -> Void
    public init(spoken: String, width: CGFloat, draw: @escaping () -> Void) {
        self.spoken = spoken
        self.width = width
        self.draw = draw
    }
}

/// One page, or one part of a page, of a tool's settings.
public struct ToolPage {
    public let title: String, content: () -> AnyView
    public init(_ title: String, @ViewBuilder content: @escaping () -> some View) {
        self.title = title
        self.content = { AnyView(content()) }
    }
}

/// The shortcut a tool is known by, with what changes it.
public struct MainShortcut {
    /// What it does, such as “Start or pause”.
    public let title: String, recorder: () -> AnyView
    public init(_ title: String, @ViewBuilder recorder: @escaping () -> some View) {
        self.title = title
        self.recorder = { AnyView(recorder()) }
    }
}

/// All that Mantel knows about a tool. Reading `status`, `extra` and `shortcut` in a view keeps it up to date.
public protocol Tool: AnyObject {
    var id: ToolID { get }
    /// One line for its row, such as “24:10 left, focus 1 of 4”.
    var status: String { get }
    /// The line says that something is done, so it is green.
    var statusIsGood: Bool { get }
    var extra: ToolButton? { get }
    var shortcut: ShortcutKeys? { get }
    /// Changed right on the Shortcuts page. A tool without one says something in `shortcutSummary`.
    var mainShortcut: MainShortcut? { get }
    var shortcutSummary: String? { get }
    /// Opens the tool's settings, if they are in a window of its own.
    var openOwnSettings: (() -> Void)? { get }
    /// Shown beside Mantel's menu bar icon, such as a running countdown.
    var menuBarText: String? { get }
    var menuBarSign: MenuBarSign? { get }
    /// What its row opens inside the panel. With none, the row calls `open()`.
    var controls: AnyView? { get }
    var pages: [ToolPage] { get }
    /// Permissions it works without, but that something switched on in it uses.
    var wants: Set<Need> { get }
    /// Something the person should know although the tool works, such as a note that can't be saved.
    var warning: String? { get }
    /// Call it if the tool stops working by itself.
    var onFailure: (String) -> Void { get set }

    /// May take a while. Its task is cancelled if the tool is switched off or Mantel quits meanwhile, and then `stop()` is called.
    func start() async throws
    /// Saves at once, without asking. False if something couldn't be saved, and would be lost if the tool stopped.
    func save() -> Bool
    /// Saves, before the person's own wish to stop it. If that fails, asks whether it may be lost.
    func mayClose() -> Bool
    /// The person has switched it off, so nothing may go on where it left off. Called before `stop()`, but not when Mantel quits.
    func turnedOff()
    /// Saves, then lets go of everything: shortcuts, observers, timers, windows and processes. Safe to call twice.
    func stop() async
    func open()
}

public extension Tool {
    var extra: ToolButton? { nil }
    var statusIsGood: Bool { false }
    var shortcut: ShortcutKeys? { nil }
    var mainShortcut: MainShortcut? { nil }
    var shortcutSummary: String? { nil }
    var openOwnSettings: (() -> Void)? { nil }
    var menuBarText: String? { nil }
    var menuBarSign: MenuBarSign? { nil }
    var controls: AnyView? { nil }
    var pages: [ToolPage] { [] }
    var wants: Set<Need> { [] }
    var warning: String? { nil }
    func turnedOff() {}
    func save() -> Bool { true }
    func mayClose() -> Bool { true }
    func open() {}
}

/// A problem in words a person can use.
public nonisolated struct ToolProblem: LocalizedError, Equatable {
    public let errorDescription: String?
    public init(_ text: String) { errorDescription = text }
}
