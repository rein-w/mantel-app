import Foundation

/// Where a separate app keeps its data, and what each part is called in Mantel's folder.
public nonisolated struct ImportSource: Sendable {
    public struct Part: Equatable, Sendable {
        public let from: URL, to: String
    }

    public let tool: ToolID
    public var parts: [Part]
    /// The app's saved preferences, if it has any.
    public var preferences: Data?
    /// Why it can’t be copied now.
    public var problem: String?

    /// Satchel's data belongs to a named session, and its file names begin with that name.
    /// Short, because the path of its socket contains it twice and may have only 103 characters.
    public static let satchelSession = "m"

    /// - Parameters:
    ///   - home: the person's home folder, or a made-up one.
    ///   - preferences: reads another app's saved preferences.
    /// - Returns: nil if there is nothing to bring across.
    public static func find(_ tool: ToolID, home: URL, preferences: (String) -> [String: Any]?) -> ImportSource? {
        let support = home.appending(path: "Library/Application Support")
        let saved = tool.separateAppIDs.lazy.compactMap(preferences).first { !$0.isEmpty }
        var source = ImportSource(tool: tool, parts: [], preferences: nil)
        switch tool {
        case .hourglass, .lantern, .oblong:
            source.parts = children(of: support.appending(path: tool.name)).map { Part(from: $0, to: $0.lastPathComponent) }
        case .abacus:
            var folder = support.appending(path: "Abacus")
            source.parts = children(of: folder).map { Part(from: $0, to: $0.lastPathComponent) }
            if let chosen = saved?["notesFolder"] as? String, !chosen.isEmpty {
                // Copied into the usual place, so the chosen folder is never edited.
                folder = URL(filePath: chosen, directoryHint: .isDirectory)
                source.parts.removeAll { $0.to == "Notes" }
                if (try? FileManager.default.contentsOfDirectory(atPath: chosen)) != nil { source.parts.append(Part(from: folder, to: "Notes")) } else {
                    source.problem = "Can’t open your notes folder, “\(folder.lastPathComponent)”. If it’s on another disk, connect it and try again."
                }
            }
        case .grab, .tray, .kettle: break
        case .satchel:
            func rename(_ url: URL) -> String {
                let name = url.lastPathComponent
                let isSession = ["copyq.", "copyq_", "copyq-"].contains { name.hasPrefix($0) }
                return isSession ? "copyq-\(satchelSession)" + name.dropFirst("copyq".count) : name
            }
            source.parts = children(of: home.appending(path: ".config/copyq")).map { Part(from: $0, to: "copyq-\(satchelSession)/" + rename($0)) }
                + children(of: support.appending(path: "copyq/copyq")).map { Part(from: $0, to: "data/" + rename($0)) }
        }
        if tool != .satchel, var saved {
            saved["notesFolder"] = nil
            source.preferences = saved.isEmpty ? nil : try? PropertyListSerialization.data(fromPropertyList: saved, format: .binary, options: 0)
        }
        return source.parts.isEmpty && source.preferences == nil && source.problem == nil ? nil : source
    }

    private static func children(of folder: URL) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder.resolvingSymlinksInPath(), includingPropertiesForKeys: nil)) ?? []
        // Locks and sockets belong to a running app. Finder's files are of no use.
        return all.filter { ![".DS_Store"].contains($0.lastPathComponent) && $0.pathExtension != "lock" && !isSocket($0) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func isSocket(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeSocket
    }
}

/// Copies old data into Mantel's folder, all or nothing. The original is only ever read.
public nonisolated struct Importer: Sendable {
    public static let preferencesFile = "imported-preferences.plist"
    private let root: URL

    /// `root` is Mantel's folder.
    public init(root: URL) { self.root = root }

    public func folder(for tool: ToolID) -> URL { root.appending(path: tool.name, directoryHint: .isDirectory) }

    public func run(_ source: ImportSource) throws {
        if let problem = source.problem { throw ToolProblem(problem) }
        let files = FileManager.default
        let target = folder(for: source.tool), staging = root.appending(path: ".importing-\(source.tool.name)", directoryHint: .isDirectory)
        guard Self.contents(of: target).isEmpty else { throw ToolProblem("\(source.tool.name) already has data in Mantel, so nothing was copied.") }
        // Left over if Mantel was closed halfway last time.
        try? files.removeItem(at: staging)
        do {
            try files.createDirectory(at: staging, withIntermediateDirectories: true)
            for part in source.parts {
                let to = staging.appending(path: part.to), before = Self.contents(of: part.from)
                try files.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try files.copyItem(at: part.from.resolvingSymlinksInPath(), to: to)
                guard Self.contents(of: to) == before, Self.contents(of: part.from) == before else {
                    throw ToolProblem("“\(part.from.lastPathComponent)” changed while it was being copied.")
                }
            }
            if let preferences = source.preferences { try preferences.write(to: staging.appending(path: Self.preferencesFile)) }
            if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
            try files.moveItem(at: staging, to: target)
        } catch {
            try? files.removeItem(at: staging)
            throw error
        }
    }

    /// Every file under a place, by relative path, with its size. A single file has the path "".
    static func contents(of place: URL) -> [String: Int] {
        let files = FileManager.default, place = place.resolvingSymlinksInPath()
        func size(_ path: String) -> Int? {
            guard let facts = try? files.attributesOfItem(atPath: path), facts[.type] as? FileAttributeType != .typeDirectory else { return nil }
            return facts[.size] as? Int ?? 0
        }
        if let single = size(place.path) { return ["": single] }
        var found: [String: Int] = [:]
        guard let all = files.enumerator(atPath: place.path) else { return found }
        for case let path as String in all { found[path] = size(place.path + "/" + path) }
        return found
    }
}
