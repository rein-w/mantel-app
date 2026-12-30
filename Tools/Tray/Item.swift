import AppKit

/// One thing waiting in the tray. Files are pointed at. Only what has no other place is copied.
struct Item: Identifiable, Codable, Equatable {
    enum Thing: Codable, Equatable {
        /// `isOurs` marks a file that exists only in the tray's own folder.
        case file(bookmark: Data?, path: String, isOurs: Bool)
        case link(URL)
        case text(String)
        /// A file another app has promised and is still writing.
        case arriving
    }
    var id = UUID()
    var thing: Thing

    static func file(_ url: URL, isOurs: Bool = false) -> Item {
        Item(thing: .file(bookmark: try? url.bookmarkData(), path: url.path, isOurs: isOurs))
    }

    /// Where the file is now, even if it was moved or renamed. Nil if it's gone or in the Trash.
    var url: URL? {
        guard case .file(let bookmark, let path, _) = thing else { return nil }
        var isStale = false
        let found = bookmark.flatMap { try? URL(resolvingBookmarkData: $0, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &isStale) } ?? URL(filePath: path)
        let isBinned = found.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
        return !isBinned && FileManager.default.fileExists(atPath: found.path) ? found : nil
    }
    var isMissing: Bool { if case .file = thing { url == nil } else { false } }
    var isOurs: Bool { if case .file(_, _, let ours) = thing { ours } else { true } }

    var name: String {
        switch thing {
        case .file(_, let path, _): FileManager.default.displayName(atPath: (url ?? URL(filePath: path)).path)
        case .link(let url): url.host()?.replacing(/^www\./, with: "") ?? url.absoluteString
        case .text(let text): text.split(whereSeparator: \.isWhitespace).prefix(12).joined(separator: " ")
        case .arriving: "Arriving"
        }
    }
    var symbol: String? {
        switch thing {
        case .file: nil
        case .link: "link"
        case .text: "text.alignleft"
        case .arriving: "arrow.down.circle.dotted"
        }
    }
    var writer: (any NSPasteboardWriting)? {
        switch thing {
        case .file: url.map { $0 as NSURL }
        case .link(let url): url as NSURL
        case .text(let text): text as NSString
        case .arriving: nil
        }
    }
}
