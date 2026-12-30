import FamilyKit
import Foundation
import Observation

/// Mantel's own choices. Each tool keeps its settings itself.
public nonisolated struct MantelSettings: Codable, Equatable, Sendable {
    public var enabled: Set<ToolID> = []
    /// Tools whose old data has been brought across or turned down.
    public var answeredImport: Set<ToolID> = []
    /// Permissions macOS has asked about, where it doesn’t say so itself.
    public var asked: Set<Need> = []
    public var hasSeenWelcome = false
    public var showsMenuBarIcon = true
    /// Key code and modifiers. Empty means none. ⌃⌥⌘Space to begin with.
    private var panelKeys: [UInt] = [49, 0x1C0000]

    public init() {}

    public var panelShortcut: ShortcutKeys? {
        get { panelKeys.count == 2 ? ShortcutKeys(keyCode: Int(panelKeys[0]), modifierFlags: panelKeys[1]) : nil }
        set { panelKeys = newValue.map { [UInt($0.keyCode), $0.modifierFlags] } ?? [] }
    }

    /// A missing or odd value falls back alone, so one bad entry never loses the rest.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func tools(_ key: CodingKeys) -> Set<ToolID> {
            Set(((try? values.decode([String].self, forKey: key)) ?? []).compactMap(ToolID.init))
        }
        enabled = tools(.enabled)
        answeredImport = tools(.answeredImport)
        asked = Set(((try? values.decode([String].self, forKey: .asked)) ?? []).compactMap(Need.init))
        hasSeenWelcome = (try? values.decode(Bool.self, forKey: .hasSeenWelcome)) ?? false
        showsMenuBarIcon = (try? values.decode(Bool.self, forKey: .showsMenuBarIcon)) ?? true
        panelKeys = (try? values.decode([UInt].self, forKey: .panelKeys)) ?? [49, 0x1C0000]
    }
}

/// Keeps `MantelSettings` in a file, saved at every change.
@Observable public final class SettingsFile {
    public var current: MantelSettings {
        didSet { if current != oldValue { save() } }
    }
    /// Why the last change couldn't be saved.
    public private(set) var problem: String?
    @ObservationIgnored private let file: URL

    public init(folder: URL) {
        file = folder.appending(path: "mantel.json")
        do {
            current = try JSONDecoder().decode(MantelSettings.self, from: Data(contentsOf: file))
        } catch {
            current = MantelSettings()
            // Kept, because the next change would write over it.
            if FileManager.default.fileExists(atPath: file.path) {
                let aside = folder.appending(path: "mantel.unreadable-\(Int(Date.now.timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: file, to: aside)
            }
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(current).write(to: file, options: .atomic)
            problem = nil
        } catch { problem = error.localizedDescription }
    }
}

/// Remembers which tools were starting when Mantel last crashed. Tools start side by side, so one crash can leave several
/// that might have done it. Those start one at a time from then on, and only one that was starting alone is blamed.
public final class CrashGuard {
    private struct Record: Codable {
        var starting: Set<ToolID> = [], crashes: [String: Int] = [:]
        /// Those that weren't starting alone in the last crash. Older files don't have it.
        var doubtful: Set<ToolID>?
    }

    private var record: Record { didSet { save() } }
    private let file: URL

    /// Tools that were starting in two crashes in a row, and alone in the last.
    public var suspects: Set<ToolID> { Set(ToolID.allCases.filter { record.crashes[$0.rawValue, default: 0] >= 2 && record.doubtful?.contains($0) != true }) }

    /// Tools that were starting in a crash and haven't started well since.
    var unsure: [ToolID] { ToolID.allCases.filter { record.crashes[$0.rawValue, default: 0] > 0 && !suspects.contains($0) } }
    var isStarting: Bool { !record.starting.isEmpty }

    public init(folder: URL) {
        file = folder.appending(path: "starting.json")
        record = (try? JSONDecoder().decode(Record.self, from: Data(contentsOf: file))) ?? Record()
        var next = record
        for tool in next.starting { next.crashes[tool.rawValue, default: 0] += 1 }
        next.doubtful = (next.doubtful ?? []).subtracting(next.starting).union(next.starting.count > 1 ? next.starting : [])
        next.starting = []
        record = next
        save()
    }

    func begin(_ tool: ToolID) { record.starting.insert(tool) }

    func finished(_ tool: ToolID) {
        guard record.starting.contains(tool) else { return }
        var next = record
        next.starting.remove(tool)
        next.crashes[tool.rawValue] = nil
        next.doubtful?.remove(tool)
        record = next
    }

    func forgive(_ tool: ToolID) { record.crashes[tool.rawValue] = nil }

    /// Quitting while something starts isn't a crash.
    func quitting() { record.starting = [] }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(record).write(to: file, options: .atomic)
    }
}
