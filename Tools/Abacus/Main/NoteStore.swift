import Foundation

/// One note as the list shows it. The file on disk is the source of truth.
struct Note: Equatable {
    var url: URL
    var title: String
    var preview: String
    var modified: Date
    /// Lower-cased, diacritic-free body for searching.
    var searchText: String
}

/// A note in the Bin that Undo can bring back.
struct DeletedNote {
    let original: URL
    let binned: URL?
    let contents: Data
}

/// Notes are UTF-8 `.txt` files in one folder. A note's file name follows its title.
@MainActor
final class NoteStore {
    static let untitled = "Untitled"
    static let guideTitle = "Syntax Guide"

    private(set) var folder: URL
    /// Newest first.
    private(set) var notes: [Note] = []
    private let fileManager = FileManager.default
    private var cache: [String: Note] = [:]

    /// Inside Mantel’s folder. Set before the first use.
    static var defaultFolder = URL.temporaryDirectory.appending(path: "Abacus/Notes", directoryHint: .isDirectory)

    init(folder: URL) {
        self.folder = folder
        ensureFolder()
    }

    func setFolder(_ url: URL) {
        folder = url
        cache.removeAll()
        ensureFolder()
        reload()
    }

    private func ensureFolder() {
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    // MARK: Reading

    /// Re-reads the folder. Files that have not changed since the last pass are not opened again.
    func reload() {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey]
        let urls = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                         options: [.skipsHiddenFiles])) ?? []
        var fresh: [String: Note] = [:]
        var list: [Note] = []
        for url in urls where url.pathExtension.lowercased() == "txt" {
            let values = try? url.resourceValues(forKeys: keys)
            guard values?.isRegularFile ?? true else { continue }
            let modified = values?.contentModificationDate ?? .distantPast
            let key = url.lastPathComponent
            if let cached = cache[key], cached.modified == modified {
                fresh[key] = cached
                list.append(cached)
                continue
            }
            guard let text = read(url) else { continue }
            let note = Self.describe(text: text, url: url, modified: modified)
            fresh[key] = note
            list.append(note)
        }
        cache = fresh
        notes = list.sorted {
            $0.modified != $1.modified ? $0.modified > $1.modified
                : $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    func read(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return Self.decode(data).map(Self.normalise)
    }

    func note(for url: URL) -> Note? {
        notes.first { $0.url.lastPathComponent == url.lastPathComponent }
    }

    func contains(_ url: URL) -> Bool {
        fileManager.fileExists(atPath: url.path)
    }

    // MARK: Writing

    /// Writes a new note and returns its file. Nil if it couldn't be written.
    @discardableResult
    func create(text: String) -> URL? { try? add(text: text) }

    /// Writes a new note and returns its file.
    func add(text: String) throws -> URL {
        ensureFolder()
        let url = uniqueURL(forTitle: Self.title(for: text), current: nil)
        try Data(text.utf8).write(to: url, options: .atomic)
        reload()
        return url
    }

    /// Saves `text` and renames the file if the title changed. Returns where the note now lives.
    /// Throws only if the text wasn't written. A file that can't be renamed keeps its old name.
    func save(text: String, to url: URL) throws -> URL {
        ensureFolder()
        try Data(text.utf8).write(to: url, options: .atomic)
        var destination = url
        let wanted = uniqueURL(forTitle: Self.title(for: text), current: url)
        if wanted.lastPathComponent != url.lastPathComponent, (try? move(url, to: wanted)) != nil { destination = wanted }
        reload()
        return destination
    }

    /// Moves a file to the Bin and says where it went. The self-checks use a folder of their own instead.
    var moveToBin: (URL) throws -> URL? = { url in
        var binned: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &binned)
        return binned as URL?
    }

    func delete(_ url: URL) throws -> DeletedNote {
        let contents = try Data(contentsOf: url)
        let deleted = DeletedNote(original: url, binned: try moveToBin(url), contents: contents)
        reload()
        return deleted
    }

    /// Moves the file back from the Bin to where it was, or beside a new note that has taken its name.
    /// If it is no longer in the Bin, or macOS won't let Abacus take it out, the text is written again.
    func restore(_ note: DeletedNote) throws -> URL {
        ensureFolder()
        let title = note.original.deletingPathExtension().lastPathComponent
        let destination = contains(note.original) ? uniqueURL(forTitle: title, current: nil) : note.original
        do {
            guard let binned = note.binned else { throw CocoaError(.fileNoSuchFile) }
            try fileManager.moveItem(at: binned, to: destination)
        } catch {
            try note.contents.write(to: destination, options: .withoutOverwriting)
        }
        reload()
        return destination
    }

    func duplicate(_ url: URL) -> URL? {
        guard let text = read(url) else { return nil }
        ensureFolder()
        let copy = uniqueURL(forTitle: Self.title(for: text), current: nil)
        do {
            try Data(text.utf8).write(to: copy, options: .atomic)
        } catch {
            return nil
        }
        reload()
        return copy
    }

    /// Copies each readable text file in as a new note. Returns the new notes and how many files were skipped.
    func importFiles(_ urls: [URL]) -> (imported: [URL], skipped: Int) {
        ensureFolder()
        var imported: [URL] = []
        var skipped = 0
        for source in urls {
            let size = (try? source.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard size <= 5_000_000, let data = try? Data(contentsOf: source), let decoded = Self.decode(data) else {
                skipped += 1
                continue
            }
            let text = Self.normalise(decoded)
            let fallback = source.deletingPathExtension().lastPathComponent
            let title = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback : Self.title(for: text)
            let destination = uniqueURL(forTitle: title, current: nil)
            do {
                try Data(text.utf8).write(to: destination, options: .atomic)
                imported.append(destination)
            } catch {
                skipped += 1
            }
        }
        reload()
        return (imported, skipped)
    }

    /// Creates the welcome note in an empty folder (first launch).
    func createWelcomeIfEmpty() -> URL? {
        reload()
        guard notes.isEmpty else { return nil }
        return create(text: BuiltInNotes.welcome)
    }

    /// The built-in syntax guide, written into the notes folder if it is not there.
    func guideURL() -> URL? {
        let url = folder.appendingPathComponent(Self.guideTitle + ".txt")
        if fileManager.fileExists(atPath: url.path) { return url }
        return create(text: BuiltInNotes.syntaxGuide)
    }

    // MARK: Titles and file names

    /// First non-blank line without its leading "#"; "Untitled" for an empty note.
    static func title(for text: String) -> String {
        // Walks line by line and stops at the first one with text, so a long note costs nothing extra.
        var rest = Substring(text)
        while !rest.isEmpty {
            let end = rest.firstIndex(where: \.isNewline) ?? rest.endIndex
            var line = rest[..<end].trimmingCharacters(in: .whitespaces)
            while line.hasPrefix("#") { line.removeFirst() }
            line = line.trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { return String(line.prefix(80)) }
            rest = end < rest.endIndex ? rest[rest.index(after: end)...] : rest[end...]
        }
        return untitled
    }

    /// The first non-blank line after the title line.
    static func preview(for text: String) -> String {
        var seenTitle = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.allSatisfy({ $0 == "#" }) { continue }
            if !seenTitle { seenTitle = true; continue }
            return String(line.prefix(120))
        }
        return ""
    }

    private static func describe(text: String, url: URL, modified: Date) -> Note {
        Note(url: url, title: title(for: text), preview: preview(for: text), modified: modified,
             searchText: fold(text))
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    static func fileName(forTitle title: String) -> String {
        var name = ""
        for scalar in title.unicodeScalars {
            if scalar == "/" || scalar == ":" || scalar == "\\" {
                name.append("-")
            } else if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) {
                name.append(" ")
            } else {
                name.unicodeScalars.append(scalar)
            }
        }
        name = name.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        while name.hasPrefix(".") { name.removeFirst() }
        name = String(name.prefix(60)).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? untitled : name
    }

    /// "Title.txt", or "Title 2.txt", "Title 3.txt"… when taken. `current` is the note's own file,
    /// which never counts as taken.
    private func uniqueURL(forTitle title: String, current: URL?) -> URL {
        let base = Self.fileName(forTitle: title)
        let own = current?.lastPathComponent.lowercased()
        var counter = 1
        while true {
            let name = (counter == 1 ? base : "\(base) \(counter)") + ".txt"
            let candidate = folder.appendingPathComponent(name)
            if name.lowercased() == own || !fileManager.fileExists(atPath: candidate.path) { return candidate }
            counter += 1
        }
    }

    private func move(_ source: URL, to destination: URL) throws {
        if source.lastPathComponent.lowercased() == destination.lastPathComponent.lowercased() {
            // Only the case changed: go through a temporary name on case-insensitive volumes.
            let temporary = folder.appendingPathComponent(".rename-\(UUID().uuidString).tmp")
            try fileManager.moveItem(at: source, to: temporary)
            do { try fileManager.moveItem(at: temporary, to: destination) } catch {
                try? fileManager.moveItem(at: temporary, to: source)
                throw error
            }
        } else {
            try fileManager.moveItem(at: source, to: destination)
        }
    }

    // MARK: Text

    /// UTF-8 first, then UTF-16 with a byte-order mark. Anything else is treated as not text.
    static func decode(_ data: Data) -> String? {
        if data.isEmpty { return "" }
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return String(data: data.dropFirst(3), encoding: .utf8) }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }

    /// The editor and the engine both count lines by "\n".
    static func normalise(_ text: String) -> String {
        // Scalars, not Characters: "\r\n" is a single Character and would slip past `contains("\r")`.
        guard text.unicodeScalars.contains(where: { $0 == "\r" || $0 == "\u{2028}" || $0 == "\u{2029}" }) else { return text }
        return text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n")
    }
}
