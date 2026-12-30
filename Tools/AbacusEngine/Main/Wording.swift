// Letters and short words with two meanings, settled from their neighbours before a line is parsed:
// "in" is inches or the conversion word, "m" is minutes or metres, "c" and "f" are temperatures only
// when one is converted to the other. The tokens keep their number and place; only their text changes.
import Foundation

enum Wording {
    private static let hours: Set<String> = ["h", "hr", "hrs", "hour", "hours"]
    private static let seconds: Set<String> = ["s", "sec", "secs", "second", "seconds"]
    private static let time: Set<String> = hours.union(seconds).union(["min", "mins", "minute", "minutes"])
    private static let clockWords: Set<String> = ["am", "pm", "noon", "midday", "midnight", "now"]
    private static let additive: Set<String> = ["+", "-", "−", "plus", "minus"]
    private static let lengths: Set<String> = ["m", "ft", "feet", "foot", "yd", "cm", "mm", "km", "metre", "metres", "meter", "meters", "mi", "mile", "miles"]
    /// "6 in wide": words that say what the inches measure.
    private static let sides: Set<String> = ["wide", "long", "tall", "high", "deep", "thick", "each"]
    private static let temperatures: [String: String] = ["c": "°C", "C": "°C", "°C": "°C", "f": "°F", "F": "°F", "°F": "°F", "K": "K"]

    static func resolved(_ tokens: [Token], doc: DocState) -> [Token] {
        // Most lines have none of these words.
        guard tokens.count > 1, tokens.contains(where: { $0.kind == .word && $0.text.utf8.count <= 3 }) else { return tokens }
        var toks = tokens
        for i in 1..<toks.count where toks[i].kind == .word && toks[i].text.utf8.count <= 3 {
            switch toks[i].text {
            case "in":
                if isInch(toks, i, doc) { toks[i].text = "inch"; toks[i].lower = "inch" }
            case "m":
                if toks[i - 1].kind == .number, isMinute(toks, i), doc.variable("m") == nil { toks[i].text = "min"; toks[i].lower = "min" }
            case "c", "f", "C", "F", "K", "°C", "°F":
                resolveTemperature(&toks, i, doc)
            default: break
            }
        }
        return toks
    }

    private static func word(_ toks: [Token], _ i: Int) -> String? {
        i >= 0 && i < toks.count && toks[i].kind == .word ? toks[i].lower : nil
    }

    private static func isSymbol(_ toks: [Token], _ i: Int, _ text: String) -> Bool {
        i >= 0 && i < toks.count && toks[i].kind == .symbol && toks[i].text == text
    }

    // MARK: Inches

    private static func isInch(_ toks: [Token], _ i: Int, _ doc: DocState) -> Bool {
        let before = toks[i - 1]
        switch before.kind {
        case .number:
            // "line 3 in cm", "$5 in …"
            if word(toks, i - 2) == "line" || (i > 1 && toks[i - 2].kind == .currency) { return false }
            return !startsTarget(toks, i + 1, doc)
        case .symbol:
            // "$4/in", "½ in"
            if before.text == "/" { return i > 1 && !startsTarget(toks, i + 1, doc) }
            return before.text.first?.isNumber == true && !startsTarget(toks, i + 1, doc)
        case .word:
            switch before.lower {
            // "1 m in in", "32 cm to in"
            case "in", "to", "as", "into": return i > 1 && !startsTarget(toks, i + 1, doc)
            case "per", "many": return !startsTarget(toks, i + 1, doc)
            case "sq", "square", "cubic", "cu", "cb":
                // "5 m sq in ft sq"
                return !(word(toks, i - 2).map(lengths.contains) ?? false)
            default: return false
            }
        default: return false
        }
    }

    /// True when what stands at `i` could be converted to, or is ordinary prose, so that the "in" in
    /// front of it is the conversion word: "5 in cm", "255 in hex", "bought 3 in march".
    private static func startsTarget(_ toks: [Token], _ i: Int, _ doc: DocState) -> Bool {
        guard i < toks.count else { return false }
        let t = toks[i]
        switch t.kind {
        case .number, .currency, .date, .time: return true
        case .symbol: return t.text == "%"
        case .tag, .quoted: return startsTarget(toks, i + 1, doc)
        case .word:
            if doc.variable(t.text) != nil { return true }
            // "12 in x 10 in", "12 in by 10 in"
            if t.lower == "x" || t.lower == "by" { return !(i + 1 < toks.count && toks[i + 1].kind == .number) }
            // "5 in at $2"
            if t.lower == "at" { return !(i + 1 < toks.count && [.number, .currency].contains(toks[i + 1].kind)) }
            return !Words.operators.contains(t.lower) && !sides.contains(t.lower)
        }
    }

    // MARK: Minutes

    /// "2h 30m", "5m30s", "1h 30m + 45m", "9am + 90m": beside another length of time "m" is minutes.
    /// Metres could not be added there, so nothing is guessed.
    private static func isMinute(_ toks: [Token], _ i: Int) -> Bool {
        // The amount straight in front: "2 h 30 m", "1 h and 30 m".
        var k = i - 2
        if word(toks, k) == "and" { k -= 1 }
        if let w = word(toks, k), hours.contains(w), k > 0, toks[k - 1].kind == .number { return true }
        // The amount straight behind: "5 m 30 s". A larger figure reads as "100 m in 10 s".
        if i + 2 < toks.count, toks[i + 1].kind == .number, let w = word(toks, i + 2), seconds.contains(w) {
            return toks[i - 1].value < 60 && toks[i + 1].value < 60
        }
        return meetsTime(toks, from: i - 2, step: -1) || meetsTime(toks, from: i + 1, step: 1)
    }

    /// Walks along a sum of amounts ("8 h - 30 m + 15 m") until it finds a length of time or a clock
    /// time. Anything other than numbers, "m" and "+" or "-" ends the walk.
    private static func meetsTime(_ toks: [Token], from start: Int, step: Int) -> Bool {
        var i = start
        guard i >= 0, i < toks.count, additive.contains(toks[i].lower) else { return false }
        var words = 0
        while i >= 0, i < toks.count {
            let t = toks[i]
            switch t.kind {
            case .number: break
            case .time: return true
            case .symbol: guard additive.contains(t.text) else { return false }
            case .word:
                if clockWords.contains(t.lower) { return true }
                if time.contains(t.lower) { return i > 0 && toks[i - 1].kind == .number && !isSymbol(toks, i + 1, "/") }
                if t.lower == "m" || additive.contains(t.lower) { break }
                // "9am New York + 90m"
                words += 1
                guard step < 0, words <= 3, t.text.first?.isUppercase == true else { return false }
            default: return false
            }
            i += step
        }
        return false
    }

    // MARK: Temperatures

    /// "10 c in f", "300 K in c". `i` is the letter after the number.
    private static func resolveTemperature(_ toks: inout [Token], _ i: Int, _ doc: DocState) {
        let j = i + 2
        guard j < toks.count, toks[j].kind == .word, let link = word(toks, i + 1), Words.conversions.contains(link),
              let from = temperatures[toks[i].text], let to = temperatures[toks[j].text] ?? (toks[j].text == "k" && from != "K" ? "K" : nil),
              toks[i - 1].kind == .number || word(toks, i - 1) == "°",
              doc.variable(toks[i].text) == nil, doc.variable(toks[j].text) == nil else { return }
        if j + 1 < toks.count, toks[j + 1].kind == .word, !Words.operators.contains(toks[j + 1].lower) { return }
        toks[i].text = from; toks[i].lower = from.lowercased()
        toks[j].text = to; toks[j].lower = to.lowercased()
    }
}
