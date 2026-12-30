import AppKit
import FamilyKit
import MantelCore
import Observation
import SwiftUI

/// The drag shelf. Shake a file while dragging it, and a small black hole opens beside the pointer to hold it.
@Observable public final class TrayTool: Tool {
    public let id = ToolID.tray
    @ObservationIgnored public var onFailure: (String) -> Void = { _ in }
    @ObservationIgnored private let host: ToolHost
    private(set) var store: Store?
    public private(set) var shortcut: ShortcutKeys?
    /// Made at the first drag or the first opening, so that until then Mantel carries nothing of it.
    @ObservationIgnored private(set) var tray: Tray?
    @ObservationIgnored private var watcher: Watcher?
    @ObservationIgnored private var choices: SavedChoices?

    public init(host: ToolHost) { self.host = host }

    public func start() async throws {
        guard store == nil else { return }
        let choices = host.choices
        self.choices = choices
        shortcut = Self.shortcut(from: choices.object(forKey: "shortcut"))
        store = .open(host.folder)
        register()
        // Listening to the mouse everywhere.
        guard !host.isPretend else { return }
        let watcher = Watcher { [unowned self] in ready() }
        watcher.start()
        self.watcher = watcher
    }

    public func stop() async {
        ShortcutHub.shared.remove(.tool(.tray))
        watcher?.stop()
        watcher = nil
        tray?.putAway()
        tray = nil
        store = nil
        choices = nil
        shortcut = nil
    }

    public func save() -> Bool { store?.save() ?? true }
    public func mayClose() -> Bool { save() || ask() }
    /// Whether what couldn't be saved may be lost. Tests answer themselves.
    @ObservationIgnored var ask: () -> Bool = {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Tray can’t save what it holds"
        alert.informativeText = "If it closes now, it forgets what was added since. The disk may be full. Your own files stay where they are."
        alert.addButton(withTitle: "Keep Open")
        alert.addButton(withTitle: "Close Without Saving").hasDestructiveAction = true
        NSApp.activate()
        // Without an answer it stays open, so that a logout is called off rather than held up.
        let limit = Timer(timeInterval: 60, repeats: false) { _ in MainActor.assumeIsolated { NSApp.abortModal() } }
        RunLoop.main.add(limit, forMode: .common)
        defer { limit.invalidate() }
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func ready() -> Tray {
        if let tray { return tray }
        HoleView.prepare()
        // Only ever asked for while it runs.
        let new = Tray(store: store ?? .open(host.folder))
        tray = new
        return new
    }

    // MARK: In the panel

    public var status: String {
        guard let store else { return "Off" }
        if !store.items.isEmpty { return Self.count(store.items.count) }
        return extra == nil ? "Shake a file to open" : "Empty"
    }
    static func count(_ number: Int) -> String { number == 1 ? "1 item" : "\(number) items" }
    public var extra: ToolButton? {
        guard let store, let last = store.closed.last else { return nil }
        return ToolButton("Bring Back \(last.items.count)") { [weak self] in
            store.bringBack()
            self?.host.closePanel()
            self?.open()
        }
    }
    public var warning: String? { store?.problem == nil ? nil : "Tray can’t save what it holds" }

    public func open() {
        // Asked first, because a hidden icon goes away with the panel.
        let place = host.iconPlace()
        Task {
            await host.leavePanel()
            show(under: place)
        }
    }
    private func show(under place: NSPoint?) {
        guard store != nil else { return }
        let top = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        ready().open(under: place ?? NSPoint(x: top.midX, y: top.maxY))
    }

    // MARK: Shortcut

    func choose(_ new: ShortcutKeys?) {
        shortcut = new
        choices?.set(new.map { [$0.keyCode, Int($0.modifierFlags)] }, forKey: "shortcut")
        register()
    }
    private func register() {
        ShortcutHub.shared.set(shortcut.map { [.init($0, title: "Open Tray") { [weak self] in self.map { $0.show(under: $0.host.iconPlace()) } }] } ?? [], for: .tool(.tray))
    }
    static func shortcut(from saved: Any?) -> ShortcutKeys? {
        guard let saved = saved as? [Int], saved.count == 2, saved[0] >= 0, let flags = UInt(exactly: saved[1]) else { return nil }
        return ShortcutKeys(keyCode: saved[0], modifierFlags: flags)
    }
    public var mainShortcut: MainShortcut? { store == nil ? nil : MainShortcut("Open") { [self] in TrayRecorder(tool: self) } }

    public var pages: [ToolPage] { store == nil ? [] : [ToolPage("Tray") { [self] in TraySettings(tool: self) }] }
}

private struct TraySettings: View {
    let tool: TrayTool

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    TrayRecorder(tool: tool)
                } label: {
                    Text("Open Tray")
                    Text("Works in every app.")
                }
            } footer: {
                Text("Shake a file while you drag it, and Tray opens beside the pointer. Things you close can be brought back for 7 days.")
            }
        }
    }
}

private struct TrayRecorder: View {
    let tool: TrayTool

    var body: some View {
        KeyRecorder("Open Tray", keys: Binding { tool.shortcut } set: { tool.choose($0) },
                    problem: ShortcutHub.shared.problem(with: tool.shortcut, for: .tool(.tray)),
                    userOf: { ShortcutHub.shared.otherUser(of: $0, than: .tool(.tray)) }) { $0 ? ShortcutHub.shared.pause() : ShortcutHub.shared.resume() }
    }
}
