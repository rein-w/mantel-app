import Foundation

/// Text handling shared by the catalogues: how a typed phrase is compared with a stored one.
enum PhraseText {
    private static let posix = Locale(identifier: "en_US_POSIX")
    private static let dropped: Set<Character> = [".", "'", "\u{2018}", "\u{2019}", "\u{02BB}", "\u{02BC}", "`"]
    private static let replaced: [Character: Character] = ["ł": "l", "ø": "o", "đ": "d", "ı": "i"]

    /// Lower case, no accents, no periods or apostrophes, words separated by one space.
    /// "São Tomé" → "sao tome", "St. Helena" → "st helena", "  New   York " → "new york".
    static func normalize(_ text: String) -> String {
        let folded = text.lowercased().folding(options: [.diacriticInsensitive, .widthInsensitive], locale: posix)
        var cleaned = String()
        cleaned.reserveCapacity(folded.count)
        for ch in folded where !dropped.contains(ch) {
            cleaned.append(replaced[ch] ?? ch)
        }
        return collapseSpaces(cleaned)
    }

    /// Trims the ends and squeezes runs of white space into single spaces.
    static func collapseSpaces(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }
}
