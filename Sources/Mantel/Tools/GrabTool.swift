import AppKit
import Carbon.HIToolbox
import FamilyKit
import MantelCore
import Observation
import SwiftUI

/// Grab runs as its own process, because its text model sometimes needs a fresh start. Mantel keeps its choices and its shortcut.
///
/// Mantel writes `options <json>` and `capture`. Grab answers `status <text>`, `needs` when macOS won't let it see the screen, and
/// `stuck` when only a fresh start would help.
@Observable final class GrabTool: Tool {
    let id = ToolID.grab
    private(set) var status = GrabTool.idle
    @ObservationIgnored var onFailure: (String) -> Void = { _ in }

    private(set) var choices = Choices()
    private(set) var shortcut: ShortcutKeys?

    /// Sent to Grab as they are.
    struct Choices: Codable, Equatable { var keepLineBreaks = true, codeMode = false, playSound = false }

    static let idle = "Copy text from the screen"
    static let standard = ShortcutKeys(keyCode: kVK_ANSI_2, modifierFlags: NSEvent.ModifierFlags([.command, .shift]).rawValue)

    @ObservationIgnored private let program: URL
    @ObservationIgnored private let host: ToolHost
    @ObservationIgnored private var defaults: SavedChoices?
    @ObservationIgnored private var helper: Helper?
    @ObservationIgnored private var lastFreshStart: Date?
    @ObservationIgnored private var returns: Returns
    @ObservationIgnored private var isOn = false

    var isRunning: Bool { helper?.isRunning ?? false }

    init(program: URL, host: ToolHost, returns: Returns = Returns()) {
        self.returns = returns
        self.program = program
        self.host = host
    }

    func start() async throws {
        guard FileManager.default.isExecutableFile(atPath: program.path) else { throw ToolProblem("Grab isn’t in this copy of Mantel.") }
        let defaults = host.choices
        self.defaults = defaults
        choices = Choices(keepLineBreaks: defaults.object(forKey: "keepLineBreaks") as? Bool ?? true, codeMode: defaults.bool(forKey: "codeMode"),
                          playSound: defaults.bool(forKey: "playSound"))
        shortcut = Self.shortcut(from: defaults.object(forKey: "shortcut") as? [Any])
        try launch()
        isOn = true
        register()
    }

    func stop() async {
        isOn = false
        ShortcutHub.shared.remove(.tool(.grab))
        let old = helper
        helper = nil
        await old?.stop()
        status = Self.idle
    }

    func open() {
        Task {
            await host.leavePanel()
            capture()
        }
    }

    private func capture() { helper?.send("capture") }

    private func launch() throws {
        let helper = Helper(program: program, environment: ["GRAB_FOLDER": host.folder.path])
        helper.onLine = { [weak self, weak helper] in if let helper, helper === self?.helper { self?.heard($0) } }
        helper.onExit = { [weak self, weak helper] _ in if let helper, helper === self?.helper { self?.closedByItself() } }
        self.helper = helper
        try helper.start()
        sendChoices()
    }

    private func heard(_ line: String) {
        if line.hasPrefix("status ") { status = String(line.dropFirst(7)) }
        if line == "needs" {
            // The Dev build never has it.
            if host.isPretend { status = "Needs Screen Recording access" } else { host.permissions.lost(.screenRecording) }
        }
        if line == "stuck" { startAfresh() }
    }

    /// It comes back, unless it keeps closing.
    private func closedByItself() {
        helper = nil
        guard returns.mayReturn() else { return onFailure("Grab closed unexpectedly.") }
        do { try launch() } catch { onFailure(error.localizedDescription) }
    }

    /// At most once an hour, or a broken model would have it starting for ever.
    private func startAfresh() {
        guard lastFreshStart.map({ abs($0.timeIntervalSinceNow) >= 3600 }) ?? true else { return }
        lastFreshStart = .now
        let old = helper
        helper = nil
        Task {
            await old?.stop()
            // Switched off, or started again, in the meantime.
            guard isOn, helper == nil else { return }
            do { try launch() } catch { onFailure(error.localizedDescription) }
        }
    }

    // MARK: Choices

    private func sendChoices() {
        guard let json = try? JSONEncoder().encode(choices) else { return }
        helper?.send("options " + String(decoding: json, as: UTF8.self))
    }

    func choose(_ new: Choices) {
        choices = new
        defaults?.set(new.keepLineBreaks, forKey: "keepLineBreaks")
        defaults?.set(new.codeMode, forKey: "codeMode")
        defaults?.set(new.playSound, forKey: "playSound")
        sendChoices()
    }

    func choose(_ new: ShortcutKeys?) {
        shortcut = new
        defaults?.set(new.map { [$0.keyCode, Int($0.carbonModifiers)] } ?? [], forKey: "shortcut")
        register()
    }

    private func register() {
        ShortcutHub.shared.set(shortcut.map { [.init($0, title: "Capture text") { [weak self] in self?.capture() }] } ?? [], for: .tool(.grab))
    }

    /// Saved as the key code and Carbon modifiers, or as an empty list for no shortcut.
    static func shortcut(from saved: [Any]?) -> ShortcutKeys? {
        if saved?.isEmpty == true { return nil }
        guard let saved = saved as? [Int], saved.count == 2, saved[0] >= 0, let modifiers = UInt32(exactly: saved[1]) else { return standard }
        let keys = ShortcutKeys(keyCode: saved[0], carbonModifiers: modifiers)
        // Shift alone would swallow ordinary typing.
        return !keys.modifiers.isDisjoint(with: [.command, .control, .option]) || keys.isFunctionKey ? keys : standard
    }

    var mainShortcut: MainShortcut? { MainShortcut("Capture text") { [self] in GrabRecorder(tool: self) } }

    // MARK: Settings

    var pages: [ToolPage] {
        [ToolPage("General") { [self] in GrabSettings(tool: self) }, ToolPage("Shortcuts") { [self] in GrabShortcuts(tool: self) }]
    }
}

private struct GrabSettings: View {
    let tool: GrabTool
    private var choices: Binding<GrabTool.Choices> { Binding { tool.choices } set: { tool.choose($0) } }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: choices.codeMode) {
                    Text("Code mode")
                    Text("Keeps indentation and turns autocorrect off.")
                }
                Toggle(isOn: choices.keepLineBreaks) {
                    Text("Keep line breaks")
                    Text(tool.choices.codeMode ? "Code mode always keeps them." : "When off, lines are joined and only paragraphs stay apart.")
                }
                .disabled(tool.choices.codeMode)
                Toggle("Play sound after capture", isOn: choices.playSound)
            }
            RestoreDefaultsRow(choices, defaults: .init())
        }
    }
}

private struct GrabShortcuts: View {
    let tool: GrabTool

    var body: some View {
        Form {
            LabeledContent {
                GrabRecorder(tool: tool)
            } label: {
                Text("Capture text")
                Text("Works in every app.")
            }
        }
    }
}

private struct GrabRecorder: View {
    let tool: GrabTool

    var body: some View {
        KeyRecorder("Capture text", keys: Binding { tool.shortcut } set: { tool.choose($0) }, standard: GrabTool.standard,
                    problem: ShortcutHub.shared.problem(with: tool.shortcut, for: .tool(.grab)),
                    userOf: { ShortcutHub.shared.otherUser(of: $0, than: .tool(.grab)) }) { $0 ? ShortcutHub.shared.pause() : ShortcutHub.shared.resume() }
    }
}
