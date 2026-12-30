import Foundation

/// Small choices a tool keeps, in one file in its folder. The names match `UserDefaults`, which can't be used: with a file that
/// already exists, macOS 27.0 goes on giving out the old values.
public final class SavedChoices {
    private let file: URL?
    private var values: [String: Any]

    /// Starts with what was brought across from the separate app. Without a folder, nothing is kept.
    public init(folder: URL?) {
        file = folder?.appending(path: "choices.plist")
        values = [file, folder?.appending(path: Importer.preferencesFile)].lazy.compactMap(\.self)
            .compactMap { try? Data(contentsOf: $0) }
            .compactMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }.first ?? [:]
    }

    public func object(forKey key: String) -> Any? { values[key] }
    public func string(forKey key: String) -> String? { values[key] as? String }
    public func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }

    /// Saved straight away.
    public func set(_ value: Any?, forKey key: String) {
        values[key] = value
        guard let file else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0).write(to: file, options: .atomic)
        } catch { NSLog("Mantel: couldn’t save %@: %@", file.lastPathComponent, error.localizedDescription) }
    }

    public func removeObject(forKey key: String) { set(nil, forKey: key) }
}
