import Foundation
import Observation
import OblongCore

/// SwiftUI has a `Settings` of its own.
typealias Settings = OblongCore.Settings

/// The settings, saved to a file whenever they change.
@Observable
final class SettingsStore {
    var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            save()
            onChange?(oldValue)
        }
    }

    /// False until a setting is first changed, so for people who have never used Oblong.
    let hadFile: Bool

    /// Why the last change couldn't be saved, if it couldn't.
    var saveProblem: String?

    @ObservationIgnored var onChange: ((_ old: Settings) -> Void)?
    @ObservationIgnored private let file: URL

    init(file: URL) {
        // Follow a link, so saving doesn't replace it with a plain file.
        self.file = file.resolvingSymlinksInPath()
        hadFile = FileManager.default.fileExists(atPath: file.path)
        do {
            settings = try JSONDecoder().decode(Settings.self, from: Data(contentsOf: file))
        } catch {
            settings = Settings()
            // Keep a file that can't be read instead of overwriting it at the next change.
            if hadFile {
                let backup = file.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date.now.timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: file, to: backup)
            }
        }
    }

    static var defaultFile: URL {
        // The comparison tool runs Oblong with its own settings.
        if let path = ProcessInfo.processInfo.environment["OBLONG_SETTINGS"] { return URL(filePath: path) }
        return URL.applicationSupportDirectory.appending(path: "Oblong/settings.json")
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(settings).write(to: file, options: .atomic)
            saveProblem = nil
        } catch {
            saveProblem = error.localizedDescription
            NSLog("Oblong couldn't save its settings: %@", error.localizedDescription)
        }
    }
}
