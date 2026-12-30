// Recursive-descent parser that evaluates as it goes. Words are resolved lazily, in context,
// longest phrase first; speculative branches save and restore the position and the span marks.
import Foundation
import AbacusData

enum Words {
    /// Words that act as operators between two operands.
    static let operators: Set<String> = [
        "in", "into", "to", "as", "plus", "and", "with", "minus", "subtract",
        "times", "multiplied", "mul", "divide", "divided", "per", "mod", "xor",
    ]
    static let months: [String: Int] = [
        "january": 1, "jan": 1, "february": 2, "feb": 2, "march": 3, "mar": 3, "april": 4, "apr": 4,
        "may": 5, "june": 6, "jun": 6, "july": 7, "jul": 7, "august": 8, "aug": 8,
        "september": 9, "sep": 9, "sept": 9, "october": 10, "oct": 10, "november": 11, "nov": 11,
        "december": 12, "dec": 12,
    ]
    /// Calendar weekday numbers (1 = Sunday).
    static let weekdays: [String: Int] = [
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7,
    ]
    static let weekdayAbbreviations: [String: Int] = [
        "sun": 1, "mon": 2, "tue": 3, "tues": 3, "wed": 4, "thu": 5, "thur": 5, "thurs": 5, "fri": 6, "sat": 7,
    ]
    static let aggregates: [String: Aggregate] = [
        "sum": .sum, "total": .sum, "average": .average, "avg": .average, "mean": .average,
        "count": .count, "max": .max, "maximum": .max, "min": .min, "minimum": .min,
    ]
    static let dateWords: Set<String> = ["today", "tomorrow", "yesterday", "now", "next", "last", "this", "noon", "midnight"]
}

enum Aggregate {
    case sum, average, count, min, max
}

final class Parser {
    /// Line-level state that speculative branches must be able to undo.
    struct Flags {
        var bareUnitOK = false
        var literalAtom = false
        var style: NumberStyle = .auto
        var fixedDecimals: Int?
        var usedAggregate = false
        /// True when the line drew a random number.
        var usedRandom = false
        /// True when the line carried on from the answer above ("+ 200").
        var continues = false
        var isSubtotal = false
        var isGrandTotal = false
        /// Token indexes of tags consumed as arguments ("total of #food").
        var usedTags: [Int] = []
        /// What the line took from other lines (see Totals.swift).
        var across = AcrossLines()
        /// How many words have been passed over as text so far.
        var prose = 0
        /// Dashes that only separate a label from its value ("Coffee - $4.50").
        var separators: [Int] = []
        /// What the amount just read is counted by: "person" in "$100 per person".
        var per: PerNoun?
        /// Slashes of fractions ("1/3 of $900", "1 1/2 cups"), which are neither ranges nor dates.
        var fractions: [Int] = []
    }

    struct State {
        let pos: Int
        let marks: Int
        let flags: Flags
    }

    let toks: [Token]
    let env: Env
    var pos = 0
    var marks: [(index: Int, kind: TokenKind)] = []
    var flags = Flags()
    /// How many operands are being parsed inside one another (parentheses, function arguments,
    /// signs). Every recursive path goes through an operand, so capping this bounds the stack.
    var depth = 0
    static let maxDepth = 16
    /// The lowest stack address an operand may start at. A level of nesting takes some tens of
    /// kilobytes, so what is kept free below this is enough for one more level and what it calls.
    private let stackFloor: UInt = {
        let thread = pthread_self()
        let top = UInt(bitPattern: pthread_get_stackaddr_np(thread))
        return top - UInt(pthread_get_stacksize_np(thread)) + 128 * 1024
    }()
    /// True when a deeply nested line is about to run out of stack: no answer beats a crash.
    var stackIsLow: Bool {
        var here: UInt8 = 0
        return withUnsafeMutablePointer(to: &here) { UInt(bitPattern: $0) } < stackFloor
    }
    /// Positions where no operand can be parsed (never undone by `restore`: it is a memo, not state).
    var deadEnds = Set<Int>()
    /// Operand attempts so far; a hard ceiling against pathological lines.
    var steps = 0
    /// Set when the line is too deep or too long to finish: every further operand fails at once.
    var gaveUp = false
    /// For each "(" token, the index of its matching ")" (or its own index when unmatched).
    lazy var closers: [Int] = {
        var out = Array(toks.indices)
        var open: [Int] = []
        for (i, t) in toks.enumerated() where t.kind == .symbol {
            if t.text == "(" { open.append(i) } else if t.text == ")", let o = open.popLast() { out[o] = i }
        }
        return out
    }()

    /// For each matched ")" token, the index of its "(".
    lazy var openers: [Int: Int] = {
        var out: [Int: Int] = [:]
        for (open, close) in closers.enumerated() where close != open { out[close] = open }
        return out
    }()

    /// False for "name = …" lines, which never carry on from the line above.
    var allowsContinuation = false
    /// True when a "Label:" holding words stands in front of the tokens.
    var hasLabel = false
    /// Where the line's content starts, after a bullet or a list number.
    var lineStart = 0
    /// The mark ("-", "*", …) when the line is an item of a bulleted list.
    private(set) var bullet: String?

    var calc: Calc { env.calc }

    init(tokens: [Token], env: Env) {
        self.toks = Wording.resolved(Parser.roundingBrackets(tokens), doc: env.doc)
        self.env = env
    }

    // MARK: Position and marks

    func save() -> State { State(pos: pos, marks: marks.count, flags: flags) }

    func restore(_ s: State) {
        pos = s.pos
        marks.removeSubrange(s.marks...)
        flags = s.flags
    }

    func peek(_ k: Int = 0) -> Token? { pos + k < toks.count ? toks[pos + k] : nil }

    func mark(_ index: Int, _ kind: TokenKind) { marks.append((index, kind)) }

    func take(_ kind: TokenKind) { mark(pos, kind); pos += 1 }

    func take(_ count: Int, _ kind: TokenKind) { for _ in 0..<count { take(kind) } }

    func isWord(_ i: Int, _ lower: String) -> Bool { i < toks.count && toks[i].kind == .word && toks[i].lower == lower }

    func wordLower(_ i: Int) -> String? { i < toks.count && toks[i].kind == .word ? toks[i].lower : nil }

    func isSymbol(_ i: Int, _ text: String) -> Bool { i < toks.count && toks[i].kind == .symbol && toks[i].text == text }

    /// Joins `count` consecutive word tokens starting at `i`, keeping their case.
    func phrase(at i: Int, count: Int) -> String? {
        guard count >= 1, i + count <= toks.count else { return nil }
        var s = ""
        for k in 0..<count {
            let t = toks[i + k]
            guard t.kind == .word else { return nil }
            if k > 0 { s += " " }
            s += t.text
        }
        return s
    }

    // MARK: Word resolution

    func matchVariable(at i: Int) -> (name: String, value: Value, count: Int)? {
        let doc = env.doc
        guard doc.maxVarWords > 0, i < toks.count, toks[i].kind == .word else { return nil }
        var n = min(doc.maxVarWords, toks.count - i)
        while n >= 1 {
            if let p = phrase(at: i, count: n), let v = doc.variable(p), !(n == 1 && (isArticle(at: i) || isCounted(at: i))) { return (p, v, n) }
            n -= 1
        }
        return nil
    }

    private static let countedWords: Set<String> = ["seconds", "minutes", "hours", "days", "workdays", "weeks", "months", "years"]

    /// "days until 1 Jan", "days left in 2026", "days in March": a question, also in a note where
    /// "days" is a name. ("days in hours" converts the name.)
    private func isCounted(at i: Int) -> Bool {
        guard Parser.countedWords.contains(toks[i].lower), let link = wordLower(i + 1) else { return false }
        switch link {
        case "until", "till", "since", "between": return true
        case "left", "remaining": return ["in", "until", "till", "this"].contains(wordLower(i + 2) ?? "")
        case "in":
            guard i + 2 < toks.count else { return false }
            let next = toks[i + 2]
            return next.kind == .number ? next.digitCount == 4 : Words.months[next.lower] != nil || ["this", "next", "last"].contains(next.lower)
        default: return false
        }
    }

    private func matchPlainUnit(at i: Int) -> (unit: Unit, count: Int, strong: Bool)? {
        guard i < toks.count else { return nil }
        var n = min(UnitTable.maxWords, toks.count - i)
        while n >= 1 {
            if let p = phrase(at: i, count: n), let m = UnitTable.shared.lookup(p) {
                return (UnitTable.shared.regional(m.unit, region: env.settings.locale.region?.identifier), n, m.strong)
            }
            n -= 1
        }
        return nil
    }

    func matchUnit(at i: Int) -> (unit: Unit, count: Int, strong: Bool)? {
        guard i < toks.count, toks[i].kind == .word else { return nil }
        let text = toks[i].text
        let w = toks[i].lower
        // "sq m", "square inches", "cubic m", "cu cm"
        let prefixPowers = ["sq": 2, "square": 2, "cubic": 3, "cu": 3, "cb": 3]
        if let power = prefixPowers[w] {
            if isWord(i + 1, "in") { return (Unit(Std.inch, power), 2, true) }
            if let m = matchPlainUnit(at: i + 1), m.unit.isPureLength { return (m.unit.raised(power), m.count + 1, true) }
            // "sq.m", "cu. ft"
            if w.count == 2, isSymbol(i + 1, "."), !toks[i + 1].spaceBefore, let m = matchPlainUnit(at: i + 2), m.unit.isPureLength {
                return (m.unit.raised(power), m.count + 2, true)
            }
        }
        if let m = matchPlainUnit(at: i) {
            if let atom = m.unit.singleAtom, atom.offset == 0 {
                if isWord(i + m.count, "squared") { return (m.unit.raised(2), m.count + 1, m.strong) }
                if isWord(i + m.count, "cubed") { return (m.unit.raised(3), m.count + 1, m.strong) }
                // "5 m sq"
                if isWord(i + m.count, "sq"), m.unit.isPureLength { return (m.unit.raised(2), m.count + 1, m.strong) }
            }
            return m
        }
        // "m2", "km²", "cm3", "s2", and any unit with "²" or "³"
        if text.count >= 2, let last = text.last {
            let power = (last == "²" || last == "2") ? 2 : (last == "³" || last == "3") ? 3 : 0
            if power > 0, let m = UnitTable.shared.lookup(String(text.dropLast())),
               m.unit.isPureLength || m.unit.singleAtom == Std.second || (!(last == "2" || last == "3") && m.unit.singleAtom?.offset == 0) {
                return (m.unit.raised(power), 1, m.strong)
            }
        }
        // "sqm", "sqft", "cbm", "cuft"
        if w.count > 2 {
            for (prefix, power) in [("sq", 2), ("cb", 3), ("cu", 3)] where w.hasPrefix(prefix) {
                let stem = String(text.dropFirst(2))
                if stem.lowercased() == "in" { return (Unit(Std.inch, power), 1, true) }
                if let m = UnitTable.shared.lookup(stem), m.unit.isPureLength { return (m.unit.raised(power), 1, true) }
            }
        }
        return nil
    }

    func matchCurrency(at i: Int) -> (atom: Atom, count: Int)? {
        guard i < toks.count, toks[i].kind == .word else { return nil }
        var n = min(max(env.currencies.maxPhraseWords, 1), toks.count - i)
        while n >= 1 {
            if let p = phrase(at: i, count: n) {
                if n == 1, ["dollar", "dollars", "buck", "bucks"].contains(toks[i].lower) {
                    return (Atom.currency(env.settings.defaultDollarCurrency), 1)
                }
                if let info = env.currencies.lookup(phrase: p) { return (Atom.currency(info.code), n) }
            }
            n -= 1
        }
        return nil
    }

    /// Units first, then currencies; the longer phrase wins, and a currency beats a unit that only
    /// matched after case folding ("CUP").
    func matchUnitOrCurrency(at i: Int) -> (unit: Unit, count: Int)? {
        let u = matchUnit(at: i)
        if let c = matchCurrency(at: i) {
            if let u {
                if c.count > u.count || (c.count == u.count && !u.strong) { return (Unit(c.atom), c.count) }
            } else {
                return (Unit(c.atom), c.count)
            }
        }
        if let u { return (u.unit, u.count) }
        return nil
    }

    /// A unit term for compound units: unit words, currency words, or a currency symbol.
    func matchUnitTerm(at i: Int) -> (unit: Unit, count: Int)? {
        guard i < toks.count else { return nil }
        if toks[i].kind == .currency {
            // "$" directly before a number is an amount, not a unit.
            if i + 1 < toks.count, toks[i + 1].kind == .number { return nil }
            guard let atom = currencyAtom(forSymbol: toks[i].text) else { return nil }
            return (Unit(atom), 1)
        }
        guard toks[i].kind == .word, matchVariable(at: i) == nil else { return nil }
        return matchUnitOrCurrency(at: i)
    }

    func matchZone(at i: Int) -> (match: TimeZoneMatch, count: Int)? {
        guard i < toks.count, toks[i].kind == .word else { return nil }
        // "gmt+2", "utc-5", "utc+5:30", "utc +10"
        if let offset = matchOffset(at: i) { return offset }
        // Names as typed, longest first; a hyphen or apostrophe inside a name ("Port-au-Prince")
        // may also be left out in the table.
        var names = [(text: toks[i].text, count: 1)]
        var j = i + 1
        while names.count < max(env.zones.maxPhraseWords, 1), j < toks.count {
            if toks[j].kind == .word {
                names.append((names[names.count - 1].text + " " + toks[j].text, j + 1 - i))
                j += 1
            } else if toks[j].kind == .symbol, ["-", "'", "’"].contains(toks[j].text), !toks[j].spaceBefore,
                      j + 1 < toks.count, toks[j + 1].kind == .word, !toks[j + 1].spaceBefore {
                names.append((names[names.count - 1].text + toks[j].text + toks[j + 1].text, j + 2 - i))
                j += 2
            } else {
                break
            }
        }
        for name in names.reversed() {
            if let m = env.zones.lookup(phrase: name.text) { return (m, name.count) }
            for spelling in [" ", ""] where name.text.contains(where: { "-'’".contains($0) }) {
                let plain = name.text.map { "-'’".contains($0) ? spelling : String($0) }.joined()
                if let m = env.zones.lookup(phrase: plain) { return (m, name.count) }
            }
        }
        return nil
    }

    func currencyAtom(forSymbol symbol: String) -> Atom? {
        if symbol == "$" { return Atom.currency(env.settings.defaultDollarCurrency) }
        if let info = env.currencies.currency(forSymbol: symbol) { return Atom.currency(info.code) }
        if let info = env.currencies.all.first(where: { $0.symbol == symbol }) { return Atom.currency(info.code) }
        return nil
    }

    func scaleFactor(at i: Int) -> Double? {
        guard i < toks.count, toks[i].kind == .word, matchVariable(at: i) == nil else { return nil }
        switch toks[i].text {
        case "k": return 1e3
        case "M": return 1e6
        default: break
        }
        switch toks[i].lower {
        case "hundred": return 100
        case "thousand": return 1e3
        case "million": return 1e6
        case "billion", "bn": return 1e9
        case "trillion": return 1e12
        default: return nil
        }
    }

    func isOrdinalSuffix(at i: Int, for value: Double) -> Bool {
        guard i < toks.count, toks[i].kind == .word, !toks[i].spaceBefore, value == value.rounded(), value >= 0, value < 1e9 else { return false }
        let n = Int(value)
        let expected: String
        if (11...13).contains(n % 100) { expected = "th" } else {
            switch n % 10 {
            case 1: expected = "st"
            case 2: expected = "nd"
            case 3: expected = "rd"
            default: expected = "th"
            }
        }
        return toks[i].lower == expected
    }

    /// True when the token after the current position ends an operand: nothing, a symbol, or an operator word.
    func atBoundary(_ i: Int) -> Bool {
        guard i < toks.count else { return true }
        let t = toks[i]
        switch t.kind {
        case .symbol: return t.text != "("
        case .word: return Words.operators.contains(t.lower) || t.lower == "is"
        case .tag, .quoted: return atBoundary(i + 1)
        default: return false
        }
    }

    /// Words that can begin a value (used to tell a hyphenated word or a bullet from a minus sign).
    func canStartValue(at i: Int) -> Bool {
        guard i < toks.count, toks[i].kind == .word else { return false }
        let w = toks[i].lower
        if matchVariable(at: i) != nil { return true }
        if Functions.table[w] != nil || Words.aggregates[w] != nil || Words.dateWords.contains(w) { return true }
        if Words.weekdays[w] != nil || Words.months[w] != nil { return true }
        return ["pi", "π", "tau", "τ", "e", "prev", "previous", "line", "√"].contains(w)
    }

    // MARK: Noise

    /// Symbols that mean something to the grammar; every other symbol is treated as prose.
    static let structuralSymbols: Set<String> = [
        "(", ")", ";", "+", "-", "−", "*", "/", "×", "÷", "·", "^", "**", "|", "&", "<<", ">>", "=", "%", "<", ">",
    ]

    /// At operator position, only variables, operator words and a few constants mean something;
    /// every other word is skipped as prose.
    private func isMeaningfulWord(at i: Int, keeping: Set<String>) -> Bool {
        let w = toks[i].lower
        if matchVariable(at: i) != nil { return true }
        // "$40 per person * 3": "per" in front of an ordinary word goes with it.
        if w == "per", i + 1 < toks.count, toks[i + 1].kind == .word, matchVariable(at: i + 1) == nil, matchUnitTerm(at: i + 1) == nil { return false }
        if Words.operators.contains(w) || keeping.contains(w) { return true }
        if w == "x" { return isTimes(at: i) }
        return isConstant(at: i) || isEulerFactor(at: i) || spokenOperator(at: i) != nil || startsCall(at: i)
    }

    func skipNoise(keeping: Set<String> = []) {
        while pos < toks.count {
            let t = toks[pos]
            switch t.kind {
            case .quoted, .tag:
                pos += 1
            case .word:
                if isMeaningfulWord(at: pos, keeping: keeping) { return }
                skipProse()
            case .symbol:
                // "5-star hotel": a hyphen glued between a value and a prose word is not a minus.
                if t.text == "-", !t.spaceBefore, pos > 0, pos + 1 < toks.count, toks[pos + 1].kind == .word,
                   !toks[pos + 1].spaceBefore, !canStartValue(at: pos + 1) {
                    mark(pos, .text)
                    pos += 1
                    continue
                }
                // Emoji and other non-ASCII symbols are prose.
                if !Parser.structuralSymbols.contains(t.text), let scalar = t.text.unicodeScalars.first, !scalar.isASCII {
                    mark(pos, .text)
                    pos += 1
                    continue
                }
                return
            default:
                return
            }
        }
    }

    /// Binary operators by precedence level, lowest first:
    /// 0 `|`, 1 `xor`, 2 `&`, 3 shifts, 4 additive, 5 multiplicative (and "of/on/off" after a percentage).
    private static let symbolLevels: [String: Int] = [
        "|": 0, "&": 2, "<<": 3, ">>": 3, "+": 4, "-": 4, "−": 4, "*": 5, "×": 5, "·": 5, "/": 5, "÷": 5,
    ]
    private static let wordLevels: [String: Int] = [
        "xor": 1, "plus": 4, "and": 4, "with": 4, "minus": 4, "subtract": 4,
        "times": 5, "multiplied": 5, "mul": 5, "x": 5, "divide": 5, "divided": 5, "per": 5, "mod": 5,
    ]

    /// Skips noise, then consumes the next token if it is a binary operator of at least `minLevel`.
    private func acceptBinaryOp(minLevel: Int) throws -> (op: String, level: Int)? {
        let s = save()
        skipNoise()
        if let t = peek() {
            // "Rooms 2 & 3": with words on the line "&" means "and", which adds nothing up.
            let isAnd = t.text == "&" && (flags.prose > 0 || hasLabel || isPlainWord(at: pos + 1))
            if t.kind == .symbol, !isAnd, let level = Parser.symbolLevels[t.text], level >= minLevel {
                take(.op)
                return (t.text, level)
            }
            if t.kind == .word, matchVariable(at: pos) == nil, !isSharing(at: pos) {
                if let level = Parser.wordLevels[t.lower], level >= minLevel {
                    try rejectNumberedName()
                    take(.op)
                    return (t.lower, level)
                }
                if let spoken = spokenOperator(at: pos), spoken.level >= minLevel {
                    take(spoken.count, .op)
                    return (spoken.op, spoken.level)
                }
            }
        }
        restore(s)
        return nil
    }

    // MARK: Grammar

    /// Parses the whole line: one expression, with nothing that means something left over.
    func parseLine() throws -> Value {
        let value = try parseExpression()
        try requireWholeLine()
        return value
    }

    private func parseExpression() throws -> Value {
        // "+ 200", "× 3", "- 10%": a line that starts with an operator carries on from the answer above.
        if let above = continuationSeed() {
            let s = save()
            let value = try parseConversion(startingWith: above.value)
            if pos > 0 {
                flags.continues = true
                if above.isAggregate { flags.usedAggregate = true }
                return value
            }
            restore(s)
        }
        // "- Milk 3.50", "- 2 apples": a bullet, not a minus sign. A bare "- 200" is negative.
        if let t = peek(), t.kind == .symbol, Parser.bulletMarks.contains(t.text), let n = peek(1), n.spaceBefore {
            if t.text != "-" || continuesList(t.text) || (n.kind == .word && !canStartValue(at: 1)) || isSymbol(1, "[")
                || (allowsContinuation && !hasLabel && toks.indices.contains(where: isPlainWord)) {
                mark(0, .text)
                pos = 1
                if !hasLabel { bullet = t.text }
            }
        }
        if allowsContinuation { try skipListMarker() }
        lineStart = pos
        if toks.contains(where: { $0.kind == .symbol && ["<", ">", "≤", "≥"].contains($0.text) }) { try rejectConditional() }
        return try parseConversion()
    }

    /// True when the answer above is an item of a list with the same bullet: such a list never
    /// carries on from line to line.
    private func continuesList(_ mark: String) -> Bool {
        guard allowsContinuation, !hasLabel, let above = env.doc.continuation(before: env.lineIndex) else { return false }
        return env.doc.records[above.line].bullet == mark
    }

    /// The answer above, when this line starts with an operator and has something after it.
    private func continuationSeed() -> (value: Value, isAggregate: Bool)? {
        guard allowsContinuation, toks.count > 1 else { return nil }
        let first = toks[0], next = toks[1]
        /// "- Milk 3.50", "* Milk 3.50": a bullet in front of words.
        let bullet = next.spaceBefore && ((next.kind == .word && !canStartValue(at: 1)) || isSymbol(1, "[")
            || (first.kind == .symbol && Parser.bulletMarks.contains(first.text) && continuesList(first.text)))
        var starts = false
        if first.kind == .symbol {
            switch first.text {
            case "+", "/", "÷", "×": starts = true
            case "*": starts = !bullet
            // "-5" is a negative number; "- 5" takes five off.
            case "-", "−": starts = next.spaceBefore && !bullet
            default: break
            }
        } else if first.kind == .word, matchVariable(at: 0) == nil {
            starts = ["plus", "minus", "times"].contains(first.lower)
                || ((first.lower == "divided" || first.lower == "multiplied") && isWord(1, "by") && toks.count > 2)
        }
        guard starts, let above = env.doc.continuation(before: env.lineIndex) else { return nil }
        return (above.value, above.isAggregate)
    }

    func parseConversion(startingWith initial: Value? = nil) throws -> Value {
        let start = pos
        var left = try initial.map { try parseBinary(0, startingWith: $0) } ?? parseBitOr()
        try rejectInterest(after: left)
        while true {
            let s = save()
            if let r = try parseShareOf(left) { left = r; continue }
            skipNoise(keeping: Parser.conversionWords)
            if let share = try splitIfAny(left, start: start) { left = try parseBinary(0, startingWith: share); continue }
            guard let t = peek(), t.kind == .word, matchVariable(at: pos) == nil else { restore(s); break }
            if Words.conversions.contains(t.lower) {
                try rejectUnknownUnit(left, wordsFrom: s.pos)
                take(.keyword)
                // "$500 to rent money": a name in front of another word is not something to convert to.
                let isText = matchVariable(at: pos).map { isPlainWord(at: pos + $0.count) } ?? false
                // "old to new is what %": the second name is an amount, not a unit.
                if t.lower == "to", percentQuestionFollows(), let r = try parsePercentChange(left) { left = r; continue }
                if !isText, let r = try parseTarget(left) {
                    try rejectSecondTarget()
                    try rejectDatedRate(r)
                    skipTodaysDate(after: r)
                    // "sum in USD - 9%": arithmetic may carry on after a conversion.
                    left = try parseBinary(0, startingWith: r)
                    continue
                }
                if t.lower == "to", let r = try parsePercentChange(left) { left = r; continue }
                if t.lower == "to", let r = try parseRangeEnd(left) { left = r; continue }
                try rejectUnknownTarget(left, wordsFrom: s.pos)
            } else if t.lower == "until" || t.lower == "till" {
                take(.keyword)
                if let r = try parseRangeEnd(left) { left = r; continue }
            } else if t.lower == "is" {
                take(.keyword)
                if let r = try parseProportion(left) { left = r; continue }
                if let r = try parseIsForms(left) { left = r; continue }
            }
            restore(s)
            break
        }
        return left
    }

    private static let conversionWords: Set<String> = ["is", "until", "till", "split", "shared", "divided", "between", "over"]

    /// "split 4 ways" and the like, passing over the same words when they are only text ("over budget").
    private func splitIfAny(_ left: Value, start: Int) throws -> Value? {
        while let t = peek(), t.kind == .number || (t.kind == .word && ["split", "shared", "divided", "between", "over"].contains(t.lower)) {
            if let share = try parseSplit(left, start: start) { return share }
            guard t.kind == .word, matchVariable(at: pos) == nil else { return nil }
            skipProse()
            skipNoise(keeping: Parser.conversionWords)
        }
        return nil
    }

    func parseBitOr() throws -> Value { try parseBinary(0) }

    /// Products and quotients, but no "+", "-" or "and": one item of a list such as "5 and 10".
    func parseTerm() throws -> Value { try parseBinary(5) }

    /// One operand with anything written straight after it ("2 m 30 cm"), and no operators.
    func parseFactor(isDivisor: Bool = false) throws -> Value { try parseJuxta(isDivisor: isDivisor) }

    /// Precedence climbing over the binary operators. One function for every level keeps the
    /// stack shallow when groups are nested.
    private func parseBinary(_ minLevel: Int, startingWith initial: Value? = nil) throws -> Value {
        var left = try initial ?? parseShared()
        if minLevel > 5 { return left }
        var divided = false
        loop: while true {
            // "+ 1 month 3 days", "9am–5pm": what may follow a date is read in ParserDatePhrases.swift.
            if try continueDate(&left, minLevel) { continue }
            if let part = try parsePart(of: left) { left = part; divided = false; continue }
            let s = save()
            guard let (op, level) = try acceptBinaryOp(minLevel: minLevel) else {
                if divided, let product = try joinFactor(to: left) { left = product; continue }
                break
            }
            let hasNoun = flags.prose > s.flags.prose
            divided = false

            if ["multiplied", "divided", "divide"].contains(op), isWord(pos, "by") { take(.op) }
            let isDivision = ["/", "÷", "divide", "divided", "per"].contains(op)
            // A bare unit is a value right after "/" or "per": 100 km / h
            if isDivision { flags.bareUnitOK = op == "per" || !isUnknownLetter(after: left) }
            if op == "-", initial == nil, isNumberedItem(dash: pos - 1) { restore(s); break }
            let leftPer = flags.per
            flags.per = nil
            var right: Value
            do {
                right = try (level == 5 ? parseShared(isDivisor: isDivision || op == "mod") : parseBinary(level + 1))
            } catch is ParseFail { restore(s); break }
            flags.bareUnitOK = false
            guard let isMinus = level == 4 ? percentStep(op, left, &right) : false else { restore(s); break }
            if level == 4, !canAdd(left, right, op: op, leftHasNoun: hasNoun, before: s, isFirst: initial == nil) { restore(s); break }
            divided = isDivision || op == "mod"

            switch level {
            case 4:
                // "$100 per person + $20" could be for one person or for all of them.
                if case .percent = right { flags.per = leftPer } else if leftPer != flags.per { restore(s); break loop }
                left = try calc.add(left, right, sub: isMinus)
            case 5:
                if isDivision {
                    if let per = flags.per, per.size > 1 { restore(s); break loop }
                    flags.per = leftPer
                    left = try op == "/" ? partOfPercent(slash: s.pos, left) ?? calc.div(left, right) : calc.div(left, right)
                } else if op == "mod" {
                    left = try calc.mod(left, right)
                } else {
                    guard let product = try multiplied(left, right, left: leftPer, right: flags.per) else { restore(s); break loop }
                    left = product
                }
            default:
                left = try calc.bitwise(op, left, right)
            }
        }
        return left
    }

    /// "20% of 50" when the percentage was worked out ("50% / 2 of 10"), "3/4 of 100", "$20 off $100".
    private func parsePart(of left: Value) throws -> Value? {
        if case .percent(let p) = left { return try parsePercentOf(p) }
        guard let w = wordLower(pos), w == "of" || w == "off" else { return nil }
        return try w == "of" ? parseFractionOf(left) : parseMoneyOff(left)
    }

    /// "2 x1" where x1 is a name: times 1, or the name?
    private func rejectNumberedName() throws {
        guard toks[pos].lower == "x", let n = peek(1), n.kind == .number, !n.spaceBefore, env.doc.maxVarWords > 0 else { return }
        let name = toks[pos].text + n.text
        if env.doc.variable(name) != nil { throw EvalError("Write * to multiply, because \(name) is a name here") }
    }

    /// True when one of these words was passed over as text between token `start` and here.
    func passedOver(_ words: Set<String>, from start: Int) -> Bool {
        for m in marks.reversed() {
            if m.index < start { break }
            if m.index < pos, m.kind == .text, words.contains(toks[m.index].lower) { return true }
        }
        return false
    }

    /// "5 / y": after a plain number the letter is more likely an unknown name than a year.
    private func isUnknownLetter(after left: Value) -> Bool {
        guard case .quantity(let q) = left, q.unit.isNone else { return false }
        return pos < toks.count && toks[pos].kind == .word && toks[pos].text.count == 1
    }

    /// "1 - Milk 3.50": a numbered item, not a sum.
    private func isNumberedItem(dash: Int) -> Bool {
        let number = toks[lineStart]
        return dash == lineStart + 1 && number.kind == .number && number.isInt && number.digitCount <= 2 && isPlainWord(at: pos)
    }

    /// Says no to sums that only look like one because the numbers happen to share a line.
    private func canAdd(_ left: Value, _ right: Value, op: String, leftHasNoun: Bool, before s: State, isFirst: Bool) -> Bool {
        // "Team of 5 and budget $2000": "and" and "with" only add a percentage.
        if op == "and" || op == "with" {
            if case .percent = right { return true }
            return false
        }
        guard case .quantity(let a) = left, case .quantity(let b) = right else { return true }
        // "3 nights + $40", "500 mcg + 2 mg": a number with a noun of its own is not money or mg.
        let next = pos < toks.count ? toks[pos] : nil
        let rightHasNoun = next.map { $0.kind == .word && isPlainWord(at: pos) && !Words.remarks.contains($0.lower) } ?? false
        if a.unit.isNone, !b.unit.isNone, leftHasNoun { return false }
        if b.unit.isNone, !a.unit.isNone, rightHasNoun { return false }
        // "Day 1 - 3 hours", "Week 1 - $500", "Week 1 - 500": a numbered label and its value. The dash
        // is a minus only when the line reads as one ("Lunch 12 - 5").
        if op == "-" || op == "−", isFirst, s.flags.prose > 0, a.unit.isNone, s.pos > 0, toks[s.pos - 1].kind == .number,
           toks[s.pos - 1].isInt, toks[s.pos - 1].value == a.value {
            return b.unit.isNone && b.value <= a.value
        }
        return true
    }

    /// What the last value ended with, which decides whether a number straight after it multiplies.
    private enum Ending { case constant, name, bracket, other }

    private func ending() -> Ending {
        guard let last = marks.last, last.index == pos - 1 else { return .other }
        switch last.kind {
        case .constant: return .constant
        case .variable: return .name
        default: return last.kind == .op && isSymbol(last.index, ")") ? .bracket : .other
        }
    }

    /// "2 e": the number e after a value, on a line without prose.
    private func isEulerFactor(at i: Int) -> Bool {
        toks[i].lower == "e" && flags.prose == 0 && !hasLabel && eIsConstant(at: i)
    }

    /// True when what follows directly, with no word in between, multiplies the value before it:
    /// "2(3 + 4)", "2 pi", "pi 3^2", "(2 + 3)4". Names have their own rule.
    private func impliesProduct() -> Bool {
        guard let t = peek() else { return false }
        switch t.kind {
        case .number, .currency:
            let before = ending()
            return before == .constant || (before == .bracket && flags.prose == 0)
        case .symbol: return t.text == "("
        case .word: return isConstant(at: pos) || isEulerFactor(at: pos) || startsCall(at: pos)
        default: return false
        }
    }

    /// One operand and whatever is joined to it without an operator: a bracket or a constant
    /// ("6 (3)", "2 pi"), a name ("3 nights" where nights is a variable), the next part of a mixed
    /// measure ("1 m 20 cm"), or its price ("2 nights at $129", "3 people $40 each").
    /// As a divisor it stops before a product, which then ranks with the division.
    private func parseJuxta(isDivisor: Bool = false) throws -> Value {
        let start = pos
        var left = try parseUnary()
        var isMixed = false
        while let joined = try joinNext(to: left, start: start, isDivisor: isDivisor, isMixed: &isMixed) { left = joined }
        return left
    }

    /// `left` joined to what stands next to it, or nil, with the position restored, when nothing does.
    /// The cases are separate functions to keep the stack small when groups are nested.
    private func joinNext(to left: Value, start: Int, isDivisor: Bool, isMixed: inout Bool) throws -> Value? {
        guard case .quantity(let a) = left else { return nil }
        let s = save()
        skipNoise(keeping: ["at", "each", "by"])
        guard let t = peek() else { restore(s); return nil }
        let direct = flags.prose == s.flags.prose && pos == s.pos
        var joined: Value?
        if (t.kind == .word && t.lower == "at") || (t.kind == .symbol && t.text == "@"), startsValue(at: pos + 1) {
            joined = try joinPrice(a, atSign: t.text == "@", isMixed: isMixed)
        } else if direct, t.kind == .word, t.lower == "by", !a.unit.isNone {
            joined = try joinBy(a)
        } else if direct, impliesProduct() {
            joined = isDivisor ? nil : try joinProduct(a)
        } else if direct, depth == 0, isWord(pos, "and"), peek(1)?.kind == .number {
            // "1 hour and 20 minutes" is one length of time, outside a list of values.
            take(.op)
            joined = try operandIfAny().flatMap { try mixedMeasure(left, $0) }
            if joined != nil { isMixed = true }
        } else if t.kind == .number || t.kind == .currency {
            joined = try joinFigure(a, start: start, direct: direct, isMixed: &isMixed)
        } else if direct, t.kind == .word, matchVariable(at: pos) != nil {
            joined = try joinName(a, start: start, isDivisor: isDivisor)
        }
        if joined == nil { restore(s) }
        return joined
    }

    /// "2 nights at $129", "Milk 2 @ 3.50"
    private func joinPrice(_ a: Quantity, atSign: Bool, isMixed: Bool) throws -> Value? {
        take(.op)
        flags.per = nil
        guard case .quantity(var b)? = try operandIfAny() else { return nil }
        // "30 eggs at $12 per dozen"
        if let per = flags.per {
            guard a.unit.isNone else { return nil }
            b.value /= per.size
            flags.per = nil
        }
        guard let v = try priced(a, b, each: isWord(pos, "each"), atSign: atSign, mixed: isMixed) else { return nil }
        if isWord(pos, "each") { take(.op) }
        return v
    }

    /// "6 (3)", "2 pi", "pi 3^2", "(2 + 3)4"
    private func joinProduct(_ a: Quantity) throws -> Value? {
        let glued = !toks[pos].spaceBefore, isBracket = isSymbol(pos, "("), isWord = toks[pos].kind == .word
        let before = ending(), prose = flags.prose
        // "Dinner $50 (2)": a remark, not a product.
        if isBracket, !glued, prose > 0 { return nil }
        guard let right = try operandIfAny() else { return nil }
        let b: Quantity
        switch right {
        case .quantity(let q): b = q
        case .percent(let p) where isBracket && glued: b = Quantity(value: p / 100)
        default: return nil
        }
        // "$50(2 people)" is a remark, and "$4 (2 L)" is not a product.
        if isBracket || isWord, flags.prose > prose { return nil }
        if !isWord, !a.unit.isNone, !b.unit.isNone, before != .bracket || !isBracket { return nil }
        return .quantity(try calc.mulQ(a, b, invert: false))
    }

    /// "$40 each" after a count, "20 cm" after "1 m", or a number after a name after a number ("3 y 2").
    private func joinFigure(_ a: Quantity, start: Int, direct: Bool, isMixed: inout Bool) throws -> Value? {
        let spaced = toks[pos].spaceBefore, number = pos
        let afterName = ending() == .name && toks[start].kind != .word
        guard case .quantity(var b)? = try operandIfAny() else { return nil }
        if b.unit.isNone, let unit = impliedUnit(ofNumberAt: number) { b.unit = unit }
        if isWord(pos, "each"), let v = try priced(a, b, each: true, atSign: false, mixed: isMixed) {
            take(.op)
            return v
        }
        guard direct else { return nil }
        if let v = try mixedMeasure(.quantity(a), .quantity(b)) {
            isMixed = true
            return v
        }
        return afterName ? try namedProduct(a, b, spaced: spaced) : nil
    }

    /// "3 nights" where nights is a name.
    private func joinName(_ a: Quantity, start: Int, isDivisor: Bool) throws -> Value? {
        let t = toks[pos]
        // "3 x 4" once x has a value: times, or the name?
        if t.lower == "x", start == pos - 1, toks[start].kind == .number, startsValue(at: pos + 1) {
            if flags.prose > 0 || hasLabel { return nil }
            throw EvalError("Write * to multiply, because \(t.text) is a name here")
        }
        if isDivisor {
            // "1/2 rate": half the rate, or one over twice the rate?
            if flags.prose > 0 || hasLabel { return nil }
            throw EvalError("Add brackets to show what to divide by")
        }
        guard case .quantity(let b)? = try operandIfAny() else { return nil }
        return try namedProduct(a, b, spaced: t.spaceBefore)
    }

    /// The operand at the current position, or nil when there is none.
    private func operandIfAny() throws -> Value? {
        do { return try parseUnary() } catch is ParseFail { return nil }
    }

    /// "4/3 pi", "6/2(3)": multiplying without a sign ranks with "/", left to right. nil, with the
    /// position restored, when nothing of the kind follows.
    private func joinFactor(to left: Value) throws -> Value? {
        let s = save()
        guard impliesProduct(), !(isSymbol(pos, "(") && toks[pos].spaceBefore && flags.prose > 0) else { return nil }
        do {
            let right = try parseJuxta(isDivisor: true)
            if case .quantity = right, flags.prose == s.flags.prose { return try calc.mul(left, right) }
        } catch is ParseFail {}
        restore(s)
        return nil
    }

    /// A value beside a name: "3 nights", "3 hours rate". Two units must cancel, and an amount of
    /// money in front of a word ("$300 rent") is an amount for it, not a multiple of it.
    private func namedProduct(_ a: Quantity, _ b: Quantity, spaced: Bool) throws -> Value? {
        if !a.unit.isNone, !b.unit.isNone { return try cancelled(a, b) }
        if a.unit.currencySplit != nil, spaced { return nil }
        return try calc.mul(.quantity(a), .quantity(b))
    }

    /// "1 EUR in USD on 23 Dec 2026", when that is today: the date has done its job.
    private func skipTodaysDate(after converted: Value) {
        guard case .quantity(let q) = converted, q.unit.currencySplit != nil, isWord(pos, "on") else { return }
        let s = save()
        take(.keyword)
        if let date = parseDate(), date.hasDate { return }
        restore(s)
    }

    func parseUnary() throws -> Value {
        let s = save()
        var negative = false
        while let t = peek(), t.kind == .symbol, t.text == "-" || t.text == "−" || t.text == "+" {
            if t.text != "+" { negative.toggle() }
            take(.op)
        }
        do {
            let v = try parsePostfix()
            return negative ? try calc.negate(v) : v
        } catch is ParseFail {
            restore(s)
            throw ParseFail()
        }
    }

    /// An atom, an optional power, then scales, units, currencies and "%".
    private func parsePostfix() throws -> Value {
        var value = try parseAtom()
        var literal = flags.literalAtom
        flags.literalAtom = false

        try applyPowers(to: &value, isLiteral: &literal)
        guard case .quantity(var q) = value else { return value }

        var scaled = false
        loop: while let t = peek() {
            switch t.kind {
            case .symbol:
                guard q.unit.isNone, let percent = try percentage(from: q.value) else { break loop }
                return percent
            case .currency:
                // 10$ / 10 € — but "3 $120" keeps the symbol for the next amount
                if q.unit.isNone, let atom = try centCurrency(at: pos) {
                    take(.unit)
                    q = Quantity(value: q.value / 100, unit: Unit(atom))
                    continue
                }
                guard q.unit.isNone, let atom = currencyAtom(forSymbol: t.text),
                      !(pos + 1 < toks.count && toks[pos + 1].kind == .number && !toks[pos + 1].spaceBefore) else { break loop }
                take(.unit)
                q.unit = Unit(atom)
            case .word:
                if matchVariable(at: pos) != nil { break loop }
                if literal, isOrdinalSuffix(at: pos, for: q.value) { take(.number); continue }
                if literal, !scaled, q.unit.isNone, scaleFactor(at: pos) == nil, let factor = scaleBeforeMoney(at: pos) {
                    // "5B USD"
                    q.value *= factor
                    take(.number)
                    scaled = true
                    continue
                }
                if literal, !scaled, q.unit.isNone, let figure = self.scaled(q.value) {
                    // "2M^2" is the square of two million.
                    var value = Value.number(figure)
                    try applyPowers(to: &value, isLiteral: &literal)
                    q.value = calc.scalar(value)
                    scaled = true
                    continue
                }
                guard q.unit.isNone else { break loop }
                if let percent = try percentage(from: q.value) { return percent }
                if let atom = try centCurrency(at: pos) {
                    take(.unit)
                    q = Quantity(value: q.value / 100, unit: Unit(atom))
                    continue
                }
                guard let m = matchAmountUnit(at: pos) else { break loop }
                take(m.count, .unit)
                q.unit = try unitPower(m.unit)
            default:
                break loop
            }
        }

        // "50 km/h", "$20 per hour": a bare unit after "/" or "per" belongs to this quantity.
        if !q.unit.isNone {
            while let t = peek(), (t.kind == .symbol && t.text == "/") || (t.kind == .word && t.lower == "per" && matchVariable(at: pos) == nil) || isPerArticle(q),
                  let m = matchUnitTerm(at: pos + 1) {
                take(.op)
                take(m.count, .unit)
                let unit = try unitPower(m.unit)
                q = calc.inHours(q)
                // Joined as typed: "38 h/week" and "0.65 USD/AUD" stay rates.
                q.unit = q.unit.combined(with: unit, invert: true)
            }
            takePerNoun(after: q)
        }
        return .quantity(q)
    }

    /// "m^2" after a unit raises the unit, not the whole quantity.
    func unitPower(_ unit: Unit) throws -> Unit {
        // "4 m ^ 0.5": no unit has half a power, so say so rather than dropping the power.
        if isSymbol(pos, "^"), let n = peek(1), n.kind == .number, !n.isInt {
            throw EvalError(n.value == 0.5 ? "Can't take the square root of \(unit.label)" : "Can't raise \(unit.label) to that power")
        }
        guard isSymbol(pos, "^"), let n = peek(1), n.kind == .number, n.isInt, n.value >= 1, n.value <= 9 else { return unit }
        take(.unit)
        take(.unit)
        return unit.raised(Int(n.value))
    }

    /// The exponent after "^": signed operands without units, chained right to left (2^3^2 = 2^9).
    func parseExponent() throws -> Value {
        var terms: [(value: Value, negative: Bool)] = []
        while true {
            var negative = false
            while let t = peek(), t.kind == .symbol, t.text == "-" || t.text == "−" || t.text == "+" {
                if t.text != "+" { negative.toggle() }
                take(.op)
            }
            var term = try parseAtom()
            flags.literalAtom = false
            _ = try applyTightPowers(to: &term)
            // "2^10%"
            if case .quantity(let q) = term, q.unit.isNone, isSymbol(pos, "%"), !toks[pos].spaceBefore { take(.unit); term = .percent(q.value) }
            terms.append((term, negative))
            guard let t = peek(), t.kind == .symbol, t.text == "^" || t.text == "**" else { break }
            take(.op)
        }
        var result: Value?
        for term in terms.reversed() {
            var v = term.value
            if let exponent = result { v = try calc.power(v, exponent) }
            result = term.negative ? try calc.negate(v) : v
        }
        guard let result else { throw ParseFail() }
        return result
    }
}
