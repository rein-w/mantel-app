import Foundation
import Observation

/// Loads and saves `Preferences`, and tells the rest of the app when they change.
@MainActor @Observable
final class PreferencesStore {
    var current: Preferences {
        didSet {
            guard current != oldValue else { return }
            save()
            for observer in observers { observer(current) }
        }
    }

    /// The last change could not be written, so it will be gone after quitting.
    private(set) var saveFailed = false

    @ObservationIgnored private let file: URL?
    @ObservationIgnored private var observers: [(Preferences) -> Void] = []

    /// `file` is nil for a store that keeps nothing, as in tests and scenarios.
    init(file: URL?) {
        self.file = file
        let data = file.flatMap { try? Data(contentsOf: $0) }
        if let file, let data, !Self.isReadable(data) {
            // Put aside, because the next change writes a new file over it.
            let copy = file.deletingPathExtension().appendingPathExtension("damaged.json")
            try? data.write(to: copy, options: .atomic)
        }
        current = data.map(Self.decode) ?? Preferences()
    }

    static var defaultFile: URL { folder.appending(path: "preferences.json") }

    /// The app's own folder in Application Support, created if needed.
    static var folder: URL {
        let folder = URL.applicationSupportDirectory.appending(path: "Hourglass", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Calls `observer` now and after every change.
    func observe(_ observer: @escaping (Preferences) -> Void) {
        observers.append(observer)
        observer(current)
    }

    /// Writes the settings. Also for trying again after a failure.
    func save() {
        guard let file else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(current).write(to: file, options: .atomic)
            if saveFailed { saveFailed = false }
        } catch {
            saveFailed = true
        }
    }

    private static func isReadable(_ data: Data) -> Bool {
        (try? JSONSerialization.jsonObject(with: data)) is [String: Any]
    }

    /// Keeps every value that still makes sense, so one bad or missing entry never loses the rest.
    static func decode(_ data: Data) -> Preferences {
        guard let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let defaults = try? JSONEncoder().encode(Preferences()),
              var merged = try? JSONSerialization.jsonObject(with: defaults) as? [String: Any]
        else { return Preferences() }
        var result = Preferences()
        // Shortcuts are tried one at a time, so a bad one does not take the others with it.
        let shortcuts = saved["hotKeys"] as? [String: Any] ?? [:]
        let entries = saved.filter { $0.key != "hotKeys" && merged[$0.key] != nil }.map { ([$0.key], $0.value) }
            + shortcuts.map { (["hotKeys", $0.key], $0.value) }
        for (path, value) in entries {
            var candidate = merged
            if path.count == 2 {
                var known = merged["hotKeys"] as? [String: Any] ?? [:]
                known[path[1]] = value
                candidate["hotKeys"] = known
            } else {
                candidate[path[0]] = value
            }
            guard let json = try? JSONSerialization.data(withJSONObject: candidate),
                  let decoded = try? JSONDecoder().decode(Preferences.self, from: json) else { continue }
            merged = candidate
            result = decoded
        }
        return result
    }
}
