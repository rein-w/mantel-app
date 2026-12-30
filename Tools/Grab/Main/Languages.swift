import Foundation

enum Languages {
    /// English first, then the Mac's other preferred languages, using the exact names Vision supports.
    static func choose(preferred: [String], supported: [Locale.Language]) -> [Locale.Language] {
        var out: [Locale.Language] = []
        for name in ["en-US"] + preferred {
            let wanted = Locale.Language(identifier: name)
            let match = supported.first { $0.languageCode == wanted.languageCode && $0.script == wanted.script }
            if let match, !out.contains(match) { out.append(match) }
        }
        return out
    }
}
