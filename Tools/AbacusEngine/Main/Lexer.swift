// Splits a line into raw tokens. Words are not classified here: the parser resolves them in context.
import Foundation
import AbacusData

enum TokKind {
    case number, word, symbol, currency, time, date, tag, quoted
}

struct Token {
    var kind: TokKind
    /// Source text (for a currency token the symbol, e.g. "$" or "A$").
    var text: String
    /// Lower-cased text, for keyword matching.
    var lower: String
    /// UTF-16 range relative to the start of the line.
    var range: NSRange
    /// True when whitespace (or the start of the expression) comes before the token.
    var spaceBefore: Bool
    /// Numeric value of a number token.
    var value: Double = 0
    /// True for a plain run of digits: no grouping, decimal point, exponent or radix prefix.
    var isInt = false
    var digitCount = 0
    /// Time literal: hour, minute, second (-1 when absent). Date literal: year, month, day.
    var a = 0, b = 0, c = 0
    /// True for "–" and "—", which are read as a minus, except between two dates or times.
    var isLongDash = false
}

struct Lexer {
    let chars: [Character]
    /// UTF-16 offset of each character, plus one final entry for the end.
    let offsets: [Int]
    let dayFirst: Bool
    let currencies: CurrencyCatalog

    init(_ line: String, dayFirst: Bool, currencies: CurrencyCatalog) {
        let chars = Array(line)
        var offsets: [Int] = []
        offsets.reserveCapacity(chars.count + 1)
        var o = 0
        for c in chars { offsets.append(o); o += c.utf16.count }
        offsets.append(o)
        self.chars = chars; self.offsets = offsets; self.dayFirst = dayFirst; self.currencies = currencies
    }

    func range(_ a: Int, _ b: Int) -> NSRange { NSRange(location: offsets[a], length: offsets[b] - offsets[a]) }

    private func isDigit(_ c: Character) -> Bool { c >= "0" && c <= "9" }

    private func make(_ kind: TokKind, _ a: Int, _ b: Int, space: Bool) -> Token {
        let text = String(chars[a..<b])
        return Token(kind: kind, text: text, lower: text.lowercased(), range: range(a, b), spaceBefore: space)
    }

    func tokens(from start: Int, to end: Int) -> [Token] {
        var out: [Token] = []
        var i = start
        var space = true
        /// True inside 'single quotes', where a mark after a number closes the quote.
        var inSingleQuote = false
        while i < end {
            let c = chars[i]
            if c.isWhitespace { space = true; i += 1; continue }
            var tok: Token
            var next: Int

            if c == "\"" || c == "”", !space, out.last?.kind == .number {
                // 5" means inches
                tok = make(.word, i, i + 1, space: space); tok.text = "″"; tok.lower = "″"; next = i + 1
            } else if c == "'" || c == "’" || c == "‘" {
                tok = make(.symbol, i, i + 1, space: space); next = i + 1
                if space, c != "’", next < end, !chars[next].isWhitespace {
                    inSingleQuote = true
                } else if inSingleQuote, !(next < end && chars[next].isLetter) {
                    inSingleQuote = false
                } else if !space, c != "‘", out.last?.kind == .number, marksFeet(before: next, end: end) {
                    // 6' means feet
                    tok.kind = .word; tok.text = "′"; tok.lower = "′"
                }
            } else if c == "\"" || c == "“" {
                let close: Character = c == "\"" ? "\"" : "”"
                if let j = (i + 1..<end).first(where: { chars[$0] == close }) {
                    tok = make(.quoted, i, j + 1, space: space); next = j + 1
                } else {
                    tok = make(.symbol, i, i + 1, space: space); next = i + 1
                }
            } else if c == "#", i + 1 < end, chars[i + 1].isLetter || chars[i + 1].isNumber || chars[i + 1] == "_" {
                var j = i + 1
                while j < end, chars[j].isLetter || chars[j].isNumber || chars[j] == "_" || chars[j] == "-" { j += 1 }
                tok = make(.tag, i, j, space: space); next = j
            } else if isDigit(c) || (c == "." && i + 1 < end && isDigit(chars[i + 1])
                                        && !(i > start && (isDigit(chars[i - 1]) || chars[i - 1].isLetter))) {
                (tok, next) = number(at: i, end: end)
                tok.spaceBefore = space
            } else if !c.isASCII, let part = Words.fractions[c] {
                tok = make(.number, i, i + 1, space: space); tok.value = part; next = i + 1
            } else if c == "°" {
                if let letter = temperatureLetter(after: i, end: end) {
                    tok = make(.word, i, letter + 1, space: space); next = letter + 1
                    tok.text = "°" + chars[letter].uppercased(); tok.lower = tok.text.lowercased()
                } else {
                    tok = make(.word, i, i + 1, space: space); next = i + 1
                }
            } else if c == "√" || c == "∛" || c == "″" || c == "′" {
                tok = make(.word, i, i + 1, space: space); next = i + 1
            } else if (c == "-" && i + 1 < end && chars[i + 1] == ">") || c == "→" || c == "⟶" || c == "➜" || c == "➔" {
                // "5 kg -> lb"
                next = c == "-" ? i + 2 : i + 1
                tok = make(.word, i, next, space: space); tok.lower = "to"
            } else if !c.isASCII, Lexer.letterSymbols.contains(c.lowercased()), !(i + 1 < end && chars[i + 1].isLetter) {
                // "元100", "1 Ξ"
                tok = make(.currency, i, i + 1, space: space); next = i + 1
            } else if (c == "x" || c == "X"), startsFactor(i + 1, end: end, after: out.last) {
                // "2x3", "1920x1080"
                tok = make(.word, i, i + 1, space: space); next = i + 1
            } else if c.isLetter || c == "_" {
                var j = i + 1
                while j < end, chars[j].isLetter || chars[j] == "_" || isDigit(chars[j]) || chars[j] == "²" || chars[j] == "³" { j += 1 }
                if !space, out.last?.kind == .number, let cut = unitEnd(i, j) { j = cut }
                // 12'x10'
                if !space, c == "x" || c == "X", j > i + 1, isDigit(chars[i + 1]), let mark = out.last?.text, mark == "′" || mark == "″" { j = i + 1 }
                // "A$", "US$", "CN¥": a short upper-case prefix glued to a dollar or yen sign.
                if j < end, chars[j] == "$" || chars[j] == "¥", j - i <= 3,
                   currencies.currency(forSymbol: String(chars[i...j])) != nil {
                    tok = make(.currency, i, j + 1, space: space); next = j + 1
                } else if j - i == 2, !chars[i + 1].isASCII, Lexer.letterSymbols.contains(String(chars[i..<j]).lowercased()) {
                    // "100 zł"
                    tok = make(.currency, i, j, space: space); next = j
                } else {
                    tok = make(.word, i, j, space: space); next = j
                }
            } else if c.unicodeScalars.first?.properties.generalCategory == .currencySymbol {
                tok = make(.currency, i, i + 1, space: space); next = i + 1
            } else if i + 1 < end, (c == "<" && chars[i + 1] == "<") || (c == ">" && chars[i + 1] == ">")
                        || (c == "*" && chars[i + 1] == "*") {
                tok = make(.symbol, i, i + 2, space: space); next = i + 2
            } else {
                tok = make(.symbol, i, i + 1, space: space); next = i + 1
                // A dash that starts the line and stands apart is a bullet.
                if !c.isASCII, let plain = Lexer.plainOperators[c], !(plain == "-" && out.isEmpty && next < end && chars[next].isWhitespace && chars[..<start].allSatisfy(\.isWhitespace)) {
                    tok.isLongDash = c == "–" || c == "—"
                    tok.text = plain; tok.lower = plain
                }
            }
            out.append(tok)
            space = false
            i = next
        }
        return Lexer.separatingArguments(out)
    }

    /// Currency symbols written with letters only, in lower case: "zł", "元", "円", "ξ".
    private static let letterSymbols = Set(CurrencyCatalog.shared.symbolsLongestFirst.filter { $0.allSatisfy(\.isLetter) }.map { $0.lowercased() })

    /// True when the mark in front of `i` stands for feet: "6' in cm" and "12'x10'", but not "90's".
    private func marksFeet(before i: Int, end: Int) -> Bool {
        guard i < end, chars[i].isLetter else { return true }
        return (chars[i] == "x" || chars[i] == "X") && i + 1 < end && isDigit(chars[i + 1])
    }

    /// The place of the C or F of "°C", "° C" and "°c".
    private func temperatureLetter(after i: Int, end: Int) -> Int? {
        let isSpaced = i + 1 < end && chars[i + 1] == " "
        let k = isSpaced ? i + 2 : i + 1
        guard k < end, chars[k] == "C" || chars[k] == "F" || (!isSpaced && (chars[k] == "c" || chars[k] == "f")),
              !(k + 1 < end && (chars[k + 1].isLetter || isDigit(chars[k + 1]))) else { return nil }
        return k
    }

    /// Units that follow one another without a space: "1h30m", "6ft2in", "5lb8oz".
    private static let runs: [Set<String>] = [
        ["d", "h", "hr", "hrs", "m", "min", "mins", "s", "sec", "secs"], ["mi", "yd", "ft", "in"], ["km", "m", "cm", "mm"],
        ["st", "lb", "lbs", "oz"], ["kg", "g", "mg"],
    ]

    /// Where the first unit ends in a glued run of letters and digits after a number, such as the
    /// "h30m" of "1h30m"; nil when it is a single word ("m2", "x3").
    private func unitEnd(_ i: Int, _ j: Int) -> Int? {
        var k = i
        while k < j, chars[k].isLetter { k += 1 }
        guard k > i, k - i <= 4, k < j, isDigit(chars[k]) else { return nil }
        var tail = k
        while tail < j, isDigit(chars[tail]) { tail += 1 }
        let head = String(chars[i..<k]).lowercased()
        if tail == j {
            // "1h30"
            return tail - k == 2 && chars[k] < "6" && ["h", "hr", "hrs"].contains(head) ? k : nil
        }
        var last = tail
        while last < j, chars[last].isLetter { last += 1 }
        let second = String(chars[tail..<last]).lowercased()
        return Lexer.runs.contains { $0.contains(head) && $0.contains(second) } ? k : nil
    }

    /// True for " times" with no number behind it: in "$15 100 times" the 100 is a count.
    private func isCount(before i: Int, end: Int) -> Bool {
        var k = i
        while k < end, chars[k] == " " { k += 1 }
        guard k > i, k + 5 <= end, String(chars[k..<k + 5]).lowercased() == "times" else { return false }
        k += 5
        while k < end, chars[k] == " " { k += 1 }
        return k == end
    }

    /// Lexes a number, time literal or date literal starting at `i`.
    private func number(at i: Int, end: Int) -> (Token, Int) {
        func digit(_ k: Int) -> Bool { k < end && isDigit(chars[k]) }
        func run(_ k: Int) -> Int { var j = k; while digit(j) { j += 1 }; return j }
        func int(_ a: Int, _ b: Int) -> Int { Int(String(chars[a..<b])) ?? 0 }
        func wordish(_ k: Int) -> Bool { k < end && (chars[k].isLetter || isDigit(chars[k])) }

        // 0xFF, 0b1010, 0o17
        if chars[i] == "0", i + 2 < end {
            let radix: Int? = ["x": 16, "X": 16, "b": 2, "B": 2, "o": 8, "O": 8][chars[i + 1]]
            if let radix {
                var j = i + 2
                while j < end, let d = chars[j].hexDigitValue, d < radix { j += 1 }
                if j > i + 2, !wordish(j), let n = UInt64(String(chars[i + 2..<j]), radix: radix) {
                    var tok = make(.number, i, j, space: false)
                    tok.value = Double(n)
                    return (tok, j)
                }
            }
        }

        let d1 = run(i)
        let len1 = d1 - i

        // 2027-01-08
        if len1 == 4, d1 < end, chars[d1] == "-" {
            let m2 = run(d1 + 1)
            if (1...2).contains(m2 - d1 - 1), m2 < end, chars[m2] == "-" {
                let d2 = run(m2 + 1)
                let month = int(d1 + 1, m2), day = int(m2 + 1, d2)
                // "2027-03-04T14:30": the T belongs to the date, and the time follows.
                let joined = d2 < end && (chars[d2] == "T" || chars[d2] == "t") && run(d2 + 1) == d2 + 3
                // "2027-13-01" is a mistyped date (a sum has no leading zeros), so the parser says so.
                let dateLike = (1...12).contains(month) && (1...31).contains(day)
                    || (m2 - d1 == 3 && d2 - m2 == 3 && (chars[d1 + 1] == "0" || chars[m2 + 1] == "0"))
                if (1...2).contains(d2 - m2 - 1), joined || !wordish(d2), dateLike {
                    let stop = joined ? d2 + 1 : d2
                    var tok = make(.date, i, stop, space: false)
                    tok.a = int(i, d1); tok.b = month; tok.c = day
                    return (tok, stop)
                }
            }
        }
        // 8/1/2027, 8.1.2027 or 8/1/27. A date that cannot be right (31/4/2027, 25/12/2026 where the
        // month comes first) is still a date token, so the parser can say so.
        if (1...2).contains(len1), d1 < end, chars[d1] == "/" || chars[d1] == "." {
            let sep = chars[d1]
            let m2 = run(d1 + 1)
            if (1...2).contains(m2 - d1 - 1), m2 < end, chars[m2] == sep {
                let y2 = run(m2 + 1)
                let first = int(i, d1), second = int(d1 + 1, m2)
                let day = dayFirst ? first : second, month = dayFirst ? second : first
                let digits = y2 - m2 - 1
                func fits(_ d: Int, _ m: Int) -> Bool { (1...31).contains(d) && (1...12).contains(m) }
                var isDate = fits(day, month) || fits(month, day)
                if digits == 4, sep == "/", (1900...2199).contains(int(m2 + 1, y2)) { isDate = true }
                // "100/8/1/27", "8/1/27/2", "8/1/27.5" and "$8/1/27" are divisions.
                let before = chars[..<i].last { !$0.isWhitespace }
                let dividing = before.map { "/*×÷·^".contains($0) || $0.unicodeScalars.first?.properties.generalCategory == .currencySymbol } ?? false
                let carriesOn = y2 < end && (chars[y2] == "/" || (chars[y2] == "." && digit(y2 + 1)))
                if digits == 4 || (digits == 2 && sep == "/"), isDate, !dividing, !carriesOn, !wordish(y2) {
                    var tok = make(.date, i, y2, space: false)
                    tok.a = int(m2 + 1, y2); tok.b = month; tok.c = day
                    // Two digits: the parser works out the century.
                    tok.digitCount = digits
                    return (tok, y2)
                }
            }
        }
        // 2:30, 14:05:10, and 30:15 for a length of time
        if (1...3).contains(len1), d1 < end, chars[d1] == ":", run(d1 + 1) == d1 + 3 {
            var e = d1 + 3
            var seconds = -1
            if e < end, chars[e] == ":", run(e + 1) == e + 3 { seconds = int(e + 1, e + 3); e += 3 }
            // "T14:30:00.000Z"
            if seconds >= 0, i > 0, chars[i - 1] == "T", e < end, chars[e] == ".", digit(e + 1),
               chars[(e + 1)..<run(e + 1)].allSatisfy({ $0 == "0" }) { e = run(e + 1) }
            let hour = int(i, d1), minute = int(d1 + 1, d1 + 3)
            if !digit(e), minute < 60, seconds < 60, len1 < 3 || hour >= 100 {
                var tok = make(.time, i, e, space: false)
                tok.a = hour; tok.b = minute; tok.c = seconds
                return (tok, e)
            }
        }

        var j = d1
        var grouped = false
        if (1...3).contains(len1) {
            // 1,234,567
            while j < end, chars[j] == ",", digit(j + 1), digit(j + 2), digit(j + 3), !digit(j + 4) { j += 4; grouped = true }
            // 5 300 (space-grouped thousands)
            if !grouped, !(len1 == 1 && chars[i] == "0") {
                while j < end, chars[j] == " " || chars[j] == "\u{202F}" || chars[j] == "\u{00A0}",
                      digit(j + 1), digit(j + 2), digit(j + 3), !digit(j + 4),
                      !(j + 4 < end && (chars[j + 4] == ":" || chars[j + 4].isLetter)), !isCount(before: j + 4, end: end) {
                    j += 4; grouped = true
                }
            }
        }
        // 1½
        if j < end, !grouped, !chars[j].isASCII, let part = Words.fractions[chars[j]] {
            var tok = make(.number, i, j + 1, space: false)
            tok.value = (Double(String(chars[i..<j])) ?? 0) + part
            return (tok, j + 1)
        }
        var isInt = !grouped
        if j < end, chars[j] == ".", digit(j + 1) { j = run(j + 1); isInt = false }
        if j < end, chars[j] == "e" || chars[j] == "E" {
            var k = j + 1
            if k < end, chars[k] == "+" || chars[k] == "-" { k += 1 }
            if digit(k) {
                let e2 = run(k)
                if !(e2 < end && chars[e2].isLetter) { j = e2; isInt = false }
            }
        }
        var tok = make(.number, i, j, space: false)
        let cleaned = tok.text.filter { isDigit($0) || $0 == "." || $0 == "e" || $0 == "E" || $0 == "+" || $0 == "-" }
        tok.value = Double(cleaned) ?? 0
        tok.isInt = isInt
        tok.digitCount = isInt ? len1 : 0
        return (tok, j)
    }
}
