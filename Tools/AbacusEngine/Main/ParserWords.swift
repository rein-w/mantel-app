// Arithmetic the way people write it: "5 squared", "3 1/2", "two thirds of 90", "product of 3 and 4",
// "divide 12 by 4", "$50 less 10%". The parser calls in here from a few places; every function
// returns nil, with the position restored, when its words do not finish what they started.
import Foundation
import AbacusData

extension Words {
    /// Words that name a figure in "two thirds of" and "fifteen percent".
    static let numerals: [String: Double] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
        "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60,
        "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    /// The parts of a whole, singular and plural.
    static let parts: [String: Double] = [
        "half": 2, "halves": 2, "third": 3, "thirds": 3, "quarter": 4, "quarters": 4, "fourth": 4, "fourths": 4,
        "fifth": 5, "fifths": 5, "sixth": 6, "sixths": 6, "seventh": 7, "sevenths": 7, "eighth": 8, "eighths": 8,
        "ninth": 9, "ninths": 9, "tenth": 10, "tenths": 10,
    ]
    /// Scales in words, which stack: "2 hundred thousand".
    static let scales: [String: Double] = [
        "hundred": 1e2, "thousand": 1e3, "million": 1e6, "billion": 1e9, "trillion": 1e12,
    ]
    /// Fractions written as one character.
    static let fractions: [Character: Double] = [
        "½": 1 / 2, "⅓": 1 / 3, "⅔": 2 / 3, "¼": 1 / 4, "¾": 3 / 4, "⅕": 1 / 5, "⅖": 2 / 5, "⅗": 3 / 5, "⅘": 4 / 5,
        "⅙": 1 / 6, "⅚": 5 / 6, "⅐": 1 / 7, "⅛": 1 / 8, "⅜": 3 / 8, "⅝": 5 / 8, "⅞": 7 / 8, "⅑": 1 / 9, "⅒": 1 / 10,
    ]
    static let superscripts: [String: String] = [
        "⁰": "0", "¹": "1", "²": "2", "³": "3", "⁴": "4", "⁵": "5", "⁶": "6", "⁷": "7", "⁸": "8", "⁹": "9", "⁻": "-",
    ]
    /// The first words of the spoken sums in `parseSpokenSum`.
    static let sumHeads: Set<String> = Set(numerals.keys).union(parts.keys).union([
        "a", "double", "twice", "triple", "thrice", "quadruple", "negative", "minus", "product", "sum", "total", "difference", "quotient",
        "remainder", "multiply", "divide", "subtract", "add", "increase", "decrease", "reduce", "what", "percent", "percentage", "pct", "%",
    ])
    /// Verbs that take their first figure straight after them.
    static let sumVerbs: Set<String> = ["multiply", "divide", "subtract", "add", "increase", "decrease", "reduce"]
    static let multiples: [String: Double] = ["double": 2, "twice": 2, "triple": 3, "thrice": 3, "quadruple": 4]
    /// Operators in words that only count as such in front of a value.
    static let spokenOperators: Set<String> = [
        "less", "modulo", "over", "increased", "decreased", "reduced", "discounted", "after",
    ]
    /// Functions whose names are everyday words, so they need brackets to follow a value.
    static let everydayFunctions: Set<String> = ["round", "floor", "root", "fact", "factorial", "ceiling", "ceil", "log"]
}

extension Parser {
    // MARK: Brackets

    /// "[3 + 4]" and "{3 + 4}" group like "(3 + 4)", so matched pairs are read as round brackets.
    /// A tick box ("[ ]", "[x]") stays as it is, and so does everything when the pairs do not match.
    static func roundingBrackets(_ tokens: [Token]) -> [Token] {
        guard tokens.contains(where: { $0.kind == .symbol && ($0.text == "[" || $0.text == "{") }) else { return tokens }
        let partner = [")": "(", "]": "[", "}": "{"]
        var out = tokens
        var open: [Int] = []
        for (i, t) in tokens.enumerated() where t.kind == .symbol {
            if ["(", "[", "{"].contains(t.text) { open.append(i); continue }
            guard let opener = partner[t.text] else { continue }
            guard let o = open.popLast(), tokens[o].text == opener else { return tokens }
            let isTickBox = i == o + 1 || (i == o + 2 && tokens[o + 1].lower == "x")
            // "[1]" is a reference to a note, not a group.
            let isMarker = opener == "[" && i == o + 2 && tokens[o + 1].kind == .number
            if opener != "(", !isTickBox, !isMarker { out[o].text = "("; out[i].text = ")" }
        }
        return out
    }

    // MARK: What may follow

    /// True for a function name in front of its argument: "sqrt(16)", "√16", "sin 30°".
    func startsCall(at i: Int) -> Bool {
        guard i < toks.count, toks[i].kind == .word else { return false }
        let w = toks[i].lower
        if (w == "square" || w == "cube"), isWord(i + 1, "root") { return startsValue(at: isWord(i + 2, "of") ? i + 3 : i + 2) }
        guard Functions.table[w] != nil, matchVariable(at: i) == nil else { return false }
        if isSymbol(i + 1, "(") { return !Functions.needsParen.contains(w) || !toks[i + 1].spaceBefore }
        if Functions.needsParen.contains(w) || Words.everydayFunctions.contains(w) { return false }
        // "2 sqrt sqrt 16"
        return startsValue(at: i + 1) || (wordLower(i + 1).map { Functions.table[$0] != nil } ?? false && startsValue(at: i + 2))
    }

    /// True for a value as in `startsValue`, a function, or either with a sign in front.
    func startsFigure(at i: Int) -> Bool {
        guard i < toks.count else { return false }
        if startsValue(at: i) || startsCall(at: i) { return true }
        if toks[i].kind == .symbol, ["+", "-", "−"].contains(toks[i].text), i + 1 < toks.count, !toks[i + 1].spaceBefore {
            return startsValue(at: i + 1) || startsCall(at: i + 1)
        }
        if ["minus", "negative", "double", "twice", "triple"].contains(toks[i].lower), toks[i].kind == .word { return startsValue(at: i + 1) }
        return beginsPhrase(at: i)
    }

    /// True when the "x" at token `i` means times. "2 x -3" does; "2x-3" is algebra.
    func isTimes(at i: Int) -> Bool {
        let n = i + 1
        guard n < toks.count else { return false }
        if toks[n].kind == .symbol, ["+", "-", "−"].contains(toks[n].text) {
            return toks[i].spaceBefore && toks[n].spaceBefore && startsFigure(at: n)
        }
        return startsFigure(at: n) || (isWord(n, "e") && (n + 1 == toks.count || toks[n + 1].kind == .symbol))
    }

    /// An operator written in words: "$50 less $20", "17 modulo 5", "50 increased by 20%".
    func spokenOperator(at i: Int) -> (op: String, level: Int, count: Int)? {
        guard i < toks.count, toks[i].kind == .word, Words.spokenOperators.contains(toks[i].lower), matchVariable(at: i) == nil else { return nil }
        switch toks[i].lower {
        case "less": return startsFigure(at: i + 1) ? ("minus", 4, 1) : nil
        case "modulo": return startsFigure(at: i + 1) ? ("mod", 5, 1) : nil
        case "over":
            // "10 over 2" is a division; "$50 over 3 weeks" and "Won 10 over 2" may not be.
            guard flags.prose == 0, !hasLabel, i > 0, toks[i - 1].kind == .number || isSymbol(i - 1, ")"), i + 1 < toks.count else { return nil }
            let end = isSymbol(i + 1, "(") ? closers[i + 1] + 1 : i + 2
            guard toks[i + 1].kind == .number || isSymbol(i + 1, "("), end >= toks.count || toks[end].kind == .symbol else { return nil }
            return ("/", 5, 1)
        case "after":
            // "$120 after 15% discount"
            guard let count = percentLength(at: i + 1), reductionLength(at: i + 1 + count) > 0 else { return nil }
            return ("after", 4, 1)
        default:
            guard isWord(i + 1, "by"), startsFigure(at: i + 2) else { return nil }
            return (toks[i].lower == "increased" ? "plus" : "minus", 4, 2)
        }
    }

    /// True when the current word was reached by passing over text ("Whisky double 12").
    private var followsProse: Bool {
        guard let last = marks.last else { return false }
        return last.index == pos - 1 && last.kind == .text && toks[last.index].kind == .word
    }

    /// "Second half of 2026", "last quarter of 2025" are times, not sums.
    var followsOrdinal: Bool {
        guard pos > 0, let w = wordLower(pos - 1) else { return false }
        return ["first", "second", "third", "fourth", "last", "next", "this", "previous"].contains(w)
    }

    // MARK: Powers and factorials

    /// Applies "!", "²", "^2", "squared" and "to the power of 2" to `value`. `isLiteral` turns false
    /// when the result is no longer a figure that a scale word could follow.
    func applyPowers(to value: inout Value, isLiteral: inout Bool) throws {
        guard let first = peek(), first.kind == .symbol || first.kind == .word else { return }
        if try applyTightPowers(to: &value) {
            isLiteral = false
            // "3²^2": the square of 3², or 3 to the 2²?
            if isSymbol(pos, "^") || isSymbol(pos, "**"), Words.superscripts[toks[pos - 1].text] != nil { throw ParseFail() }
        }
        guard let t = peek() else { return }
        if t.kind == .symbol {
            guard t.text == "^" || t.text == "**" else { return }
            let s = save()
            take(.op)
            do { value = try calc.power(value, try parseExponent()) } catch is ParseFail { restore(s) }
            return
        }
        let count = powerWords(at: pos)
        guard count > 0 else { return }
        if case .quantity(let q) = value, q.unit.currencySplit != nil { return }
        let s = save()
        take(count, .op)
        if count == 1 {
            value = try calc.power(value, .number(t.lower == "squared" ? 2 : 3))
        } else {
            do { value = try calc.power(value, try parseExponent()) } catch is ParseFail { restore(s); return }
        }
        isLiteral = false
    }

    /// How many words raise the value in front of them: "squared", "to the power of".
    func powerWords(at i: Int) -> Int {
        guard let w = wordLower(i) else { return 0 }
        // "4 squared metres" are square metres.
        if w == "squared" || w == "cubed" { return matchVariable(at: i) == nil && !(matchUnit(at: i + 1)?.unit.isPureLength ?? false) ? 1 : 0 }
        guard w == "to" || w == "raised" else { return 0 }
        let to = w == "raised" ? i + 1 : i
        guard isWord(to, "to"), isWord(to + 1, "the"), isWord(to + 2, "power") else { return 0 }
        return to - i + (isWord(to + 3, "of") ? 4 : 3)
    }

    /// True when "squared" or "to the power of" stands between token `start` and here, or comes next.
    func usesPowerWords(from start: Int) -> Bool { (start...pos).contains { powerWords(at: $0) > 0 } }

    /// "5!" and "5²", which bind to the value itself, before any other power. Returns whether there was one.
    func applyTightPowers(to value: inout Value) throws -> Bool {
        guard let t = peek(), t.kind == .symbol, !t.spaceBefore else { return false }
        var applied = false
        if t.text == "!", !isSymbol(pos + 1, "="), case .quantity(let n) = value, n.unit.isNone {
            let isWhole = n.value == n.value.rounded()
            // "Milk 3.50!" is an exclamation; "Taxi 45!" may be one.
            if flags.prose > 0, pos + 1 == toks.count {
                if isWhole { throw ParseFail() }
                return false
            }
            guard isWhole, n.value >= 0 else { throw EvalError("Only whole numbers have a factorial") }
            take(.op)
            value = try Functions.apply(.fact, [value], calc)
            applied = true
        }
        var digits = ""
        var end = pos
        while end < toks.count, toks[end].kind == .symbol, !toks[end].spaceBefore, let d = Words.superscripts[toks[end].text] { digits += d; end += 1 }
        if let n = Double(digits) {
            take(end - pos, .op)
            value = try calc.power(value, .number(n))
            applied = true
        }
        return applied
    }

    /// "x²" where x has a value, or "π²": the lexer keeps the square with the letters, as in "m²".
    func parsePoweredName() throws -> Value? {
        let t = toks[pos]
        guard let last = t.text.last, last == "²" || last == "³" else { return nil }
        let name = String(t.text.dropLast())
        let base: Value
        if let v = env.doc.variable(name) { base = v } else if name.lowercased() == "pi" || name == "π" { base = .number(Double.pi) }
        else if name == "e", flags.prose == 0, !hasLabel { base = .number(M_E) } else { return nil }
        take(.variable)
        return try calc.power(base, .number(last == "²" ? 2 : 3))
    }

    // MARK: Figures

    /// "3 1/2" and "1 ½" once the whole number has been taken: the value of both together.
    func mixedFraction(whole: Token) -> Double? {
        guard whole.isInt, let n = peek(), n.kind == .number, n.range.location == NSMaxRange(whole.range) + 1 else { return nil }
        if n.text.count == 1, let c = n.text.first, let part = Words.fractions[c] {
            take(.number)
            return whole.value + part
        }
        guard n.isInt, isSymbol(pos + 1, "/"), !toks[pos + 1].spaceBefore, let d = peek(2), d.kind == .number, d.isInt, !d.spaceBefore,
              n.value > 0, n.value < d.value, d.value <= 100, !(isSymbol(pos + 3, "/") && !toks[pos + 3].spaceBefore) else { return nil }
        // "Flour 1 1/2 cups" is a fraction, "Unit 3 1/2" is not.
        if flags.prose == 0 || matchUnit(at: pos + 3) != nil { flags.fractions.append(pos + 1) }
        take(3, .number)
        return whole.value + n.value / d.value
    }

    /// Scale words after a figure: "2 hundred thousand", "5 million 300 thousand", "2 dozen".
    /// Returns the factor and more, or nil when there is none.
    func scaled(_ figure: Double) -> Double? {
        guard pos < toks.count, toks[pos].kind == .word else { return nil }
        if let first = scaleFactor(at: pos) {
            var total = figure * first
            var last = first
            let inWords = Words.scales[toks[pos].lower] != nil
            take(.number)
            while inWords, let next = wordLower(pos).flatMap({ Words.scales[$0] }), next > last, matchVariable(at: pos) == nil {
                total *= next
                last = next
                take(.number)
            }
            // "5 million 300 thousand", "2 thousand 500": each step smaller than the one before.
            while inWords, figure == figure.rounded(), let n = peek(), n.kind == .number, n.isInt, n.value > 0, last >= 100 {
                if let step = wordLower(pos + 1).flatMap({ Words.scales[$0] }), step < last, n.value * step < last {
                    total += n.value * step
                    last = step
                    take(2, .number)
                } else if (last == 1000 && n.digitCount == 3 || last == 100 && n.digitCount == 2), isPlainEnd(pos + 1) {
                    total += n.value
                    last = 1
                    take(.number)
                } else { break }
            }
            return total
        }
        if toks[pos].lower == "dozen", matchVariable(at: pos) == nil { take(.number); return figure * 12 }
        return nil
    }

    /// Nothing, or a symbol, or an ordinary word: no unit, name or scale.
    private func isPlainEnd(_ i: Int) -> Bool { i >= toks.count || (toks[i].kind == .symbol && toks[i].text != "%") }

    /// `v` times a plain number. A percentage stays one.
    func multiple(_ v: Value, by factor: Double) throws -> Value {
        if case .percent(let p) = v { return .percent(p * factor) }
        return try calc.mul(v, .number(factor))
    }

    // MARK: Fractions of something

    func isPart(_ x: Double) -> Bool { x > 0 && x < 1 }

    /// "3/4 of 100", "0.5 of 90", "½ of $30": `left` was just read and the current word is "of".
    func parseFractionOf(_ left: Value) throws -> Value? {
        guard isWord(pos, "of"), pos > 0, case .quantity(let q) = left, q.unit.isNone else { return nil }
        // "half of 90" where half is a name for 0.5
        let isName = marks.last.map { $0.index == pos - 1 && $0.kind == .variable } ?? false
        guard toks[pos - 1].kind == .number || (isName && isPart(q.value)) else { return nil }
        let s = save()
        let isDivision = pos > 2 && isSymbol(pos - 2, "/") && toks[pos - 3].kind == .number && toks[pos - 3].isInt && toks[pos - 1].isInt
        guard isDivision || isName || isPart(toks[pos - 1].value) else { return nil }
        let before = pos - (isDivision ? 4 : 2)
        if before >= 0, ["/", "÷", "mod", "per", "divided", "by", "over", "^", "**"].contains(toks[before].lower) { return nil }
        let slash = pos - 2, hadProse = flags.prose > 0
        take(.op)
        while let w = wordLower(pos), ["the", "a", "my", "our", "your", "that"].contains(w), matchVariable(at: pos) == nil { skipProse() }
        guard startsFigure(at: pos) else { restore(s); return nil }
        do {
            let right = try parseShared()
            if case .date = right { restore(s); return nil }
            let result = try multiple(right, by: q.value)
            // "Page 3/4 of 100" is not a sum, "Deposit 1/3 of $900" is.
            if isDivision, case .quantity(let r) = result, !hadProse || !r.unit.isNone { flags.fractions.append(slash) }
            return result
        } catch is ParseFail {
            restore(s)
            return nil
        }
    }

    // MARK: Spoken sums

    /// "product of 3 and 4", "divide 12 by 4", "two thirds of 90", "double 45", "negative 5".
    func parseSpokenSum() throws -> Value? {
        let w = toks[pos].lower
        guard Words.sumHeads.contains(w) else { return nil }
        if let factor = Words.multiples[w] {
            guard !followsProse, startsFigure(at: pos + 1) else { return nil }
            take(.function)
            return try multiple(try parseFactor(), by: factor)
        }
        switch w {
        case "negative", "minus": return try parseSignWord()
        case "product", "sum", "total", "difference", "quotient": return try parseNamedSum(w)
        case "multiply", "divide", "subtract", "add", "increase", "decrease", "reduce": return try parseVerb(w)
        case "remainder": return try parseRemainderWhen()
        case "what": return try parseWhatPercent()
        case "percent", "percentage", "pct", "%": return try parsePercentChangePhrase()
        default: return try parsePartOf()
        }
    }

    /// "2 times minus 3", "negative 5 + 3"
    private func parseSignWord() throws -> Value? {
        guard !followsProse, startsFigure(at: pos + 1) else { return nil }
        take(.op)
        let start = pos
        let v = try parseUnary()
        // "minus 5 squared": -25 or 25?
        if usesPowerWords(from: start) { throw ParseFail() }
        return try calc.negate(v)
    }

    /// "product of 3 and 4", "sum of 1, 2 and 3", "difference between 10 and 4", "quotient of 12 and 4"
    private func parseNamedSum(_ w: String) throws -> Value? {
        let isBetween = w == "difference" && isWord(pos + 1, "between")
        guard isBetween || isWord(pos + 1, "of"), startsFigure(at: pos + 2) else { return nil }
        let s = save()
        take(2, .function)
        let items = try parseList()
        // "difference between 9am and 5pm" is a length of time.
        if items.contains(where: { if case .date = $0 { return true } else { return false } }) { restore(s); return nil }
        guard items.count >= 2, items.count == 2 || w == "product" || w == "sum" || w == "total" else { throw ParseFail() }
        let first = items[0], second = items[1]
        switch w {
        case "product": return try items.dropFirst().reduce(first) { try calc.mul($0, $1) }
        case "sum", "total": return try Functions.apply(.sum, items, calc)
        case "quotient": return try calc.div(first, second)
        default:
            // "difference between 120 and 150 as %": 25% of the one, 20% of the other.
            if isWord(pos, "as") || isWord(pos, "in"), percentToken(at: isWord(pos + 1, "a") ? pos + 2 : pos + 1) > 0 { throw ParseFail() }
            let size = try calc.add(first, second, sub: true)
            guard calc.scalar(size) < 0 else { return size }
            // The difference between 4 and 10 is 6; the difference of 4 and 10 may be -6.
            guard isBetween else { throw ParseFail() }
            return try calc.negate(size)
        }
    }

    /// "multiply 3 by 4", "divide 12 by 4", "subtract 3 from 10", "add 5 to 10", "increase 50 by 20%"
    private func parseVerb(_ w: String) throws -> Value? {
        guard startsFigure(at: pos + 1) else { return nil }
        take(.function)
        if w == "add" || w == "multiply" {
            let items = try parseList()
            if items.count > 1 { return try items.dropFirst().reduce(items[0]) { w == "add" ? try calc.add($0, $1, sub: false) : try calc.mul($0, $1) } }
            guard isWord(pos, w == "add" ? "to" : "by"), startsFigure(at: pos + 1) else { throw ParseFail() }
            take(.function)
            let other = try parseTerm()
            return w == "add" ? try calc.add(other, items[0], sub: false) : try calc.mul(items[0], other)
        }
        let first = try parseTerm()
        guard isWord(pos, w == "subtract" ? "from" : "by"), startsFigure(at: pos + 1) else { throw ParseFail() }
        take(.function)
        let second = try parseTerm()
        switch w {
        case "divide": return try calc.div(first, second)
        case "subtract": return try calc.add(second, first, sub: true)
        default: return try calc.add(first, second, sub: w != "increase")
        }
    }

    /// "remainder when 17 is divided by 5"
    private func parseRemainderWhen() throws -> Value? {
        guard isWord(pos + 1, "when") else { return nil }
        take(2, .function)
        let a = try parseFactor()
        guard isWord(pos, "is"), isWord(pos + 1, "divided"), isWord(pos + 2, "by") else { throw ParseFail() }
        take(3, .function)
        return try calc.mod(a, try parseFactor())
    }

    /// "two thirds of 90", "three-quarters of 100", "a third of 90", "fifteen percent"
    private func parsePartOf() throws -> Value? {
        var i = pos
        var count = 1.0
        let hasCount = Words.parts[toks[i].lower] == nil
        if hasCount {
            guard toks[i].lower == "a" || Words.numerals[toks[i].lower] != nil else { return nil }
            count = Words.numerals[toks[i].lower] ?? 1
            i += 1
            // "twenty five percent", "twenty-five percent"
            let dash = isSymbol(i, "-") ? 1 : 0
            if count >= 20, let unit = wordLower(i + dash).flatMap({ Words.numerals[$0] }), unit < 10 { count += unit; i += dash + 1 }
            let percent = percentToken(at: i)
            if percent > 0, toks[pos].lower != "a" {
                // "one hundred and twenty percent" is not 20%.
                if pos > 0, let w = wordLower(pos - 1), w == "and" || Words.numerals[w] != nil || Words.scales[w] != nil { throw ParseFail() }
                take(i - pos, .number)
                take(percent, .unit)
                return .percent(count)
            }
            if isSymbol(i, "-") { i += 1 }
        } else if i > 0, isWord(i - 1, "the") {
            // "the third of 5 payments"
            return nil
        }
        guard let word = wordLower(i), let part = Words.parts[word], isWord(i + 1, "of") else { return nil }
        // "two third of" is neither; "Fifth of 10" is a place in a row.
        guard hasCount ? (count == 1) != (word.hasSuffix("s") || word == "halves") : part <= 4 && !word.hasSuffix("s") && word != "halves" else { return nil }
        take(i + 2 - pos, .function)
        let whole = try parseFactor()
        return try calc.div(try multiple(whole, by: count), .number(part))
    }
}

// MARK: - Splitting the line

extension Lexer {
    /// The many ways an operator is typeset, as the one the grammar knows.
    static let plainOperators: [Character: String] = [
        "–": "-", "—": "-", "‒": "-", "―": "-", "‐": "-", "‑": "-", "﹣": "-", "－": "-",
        "∗": "*", "⋅": "·", "∙": "·", "✕": "×", "✖": "×", "⨯": "×", "∕": "/", "⁄": "/", "➗": "÷",
    ]

    /// True when a digit follows the "x" at `i - 1` and a number or a closing bracket comes before
    /// it, so that the "x" means times. After a 0 it may be a mistyped hex number.
    func startsFactor(_ i: Int, end: Int, after last: Token?) -> Bool {
        guard i < end, chars[i] >= "0", chars[i] <= "9" || chars[i] == ".", let last else { return false }
        if last.kind == .number { return last.text != "0" }
        return last.kind == .symbol && [")", "]", "}", "%"].contains(last.text)
    }

    /// Functions that take a list of values.
    static let listTakers: Set<String> = [
        "min", "max", "minimum", "maximum", "sum", "total", "average", "avg", "mean", "log", "root",
    ]

    /// "max(100,200)" holds two numbers, not 100,200. A comma inside a number separates arguments
    /// when it is the only kind of comma there and no group starts with a 0 ("max(1,000)").
    static func separatingArguments(_ tokens: [Token]) -> [Token] {
        guard tokens.contains(where: { $0.kind == .number && !$0.isInt && $0.text.utf8.contains(UInt8(ascii: ",")) }) else { return tokens }
        var out: [Token] = []
        out.reserveCapacity(tokens.count + 4)
        var split = Set<Int>()
        for (i, t) in tokens.enumerated() where t.kind == .word && listTakers.contains(t.lower) {
            guard let inside = arguments(tokens, open: i + 1), inside.grouped.count == 1, !inside.hasSeparator, let k = inside.grouped.first,
                  tokens[k].text.split(separator: ",").dropFirst().allSatisfy({ !$0.hasPrefix("0") }) else { continue }
            split.insert(k)
        }
        guard !split.isEmpty else { return tokens }
        for (i, t) in tokens.enumerated() {
            guard split.contains(i) else { out.append(t); continue }
            var at = t.range.location
            for (n, part) in t.text.split(separator: ",").enumerated() {
                if n > 0 {
                    out.append(Token(kind: .symbol, text: ",", lower: ",", range: NSRange(location: at, length: 1), spaceBefore: false))
                    at += 1
                }
                var number = Token(kind: .number, text: String(part), lower: String(part), range: NSRange(location: at, length: part.count),
                                   spaceBefore: n == 0 && t.spaceBefore)
                number.value = Double(part) ?? 0
                number.isInt = part.allSatisfy(\.isNumber)
                number.digitCount = number.isInt ? part.count : 0
                out.append(number)
                at += part.count
            }
        }
        return out
    }

    /// The numbers with commas in them directly inside the bracket at `open`, and whether anything
    /// already separates its arguments. nil when there is no bracket.
    static func arguments(_ tokens: [Token], open: Int) -> (grouped: [Int], hasSeparator: Bool, isTight: Bool)? {
        guard open < tokens.count, tokens[open].kind == .symbol, ["(", "[", "{"].contains(tokens[open].text) else { return nil }
        var depth = 0
        var grouped: [Int] = []
        var hasSeparator = false, isTight = false
        // Nobody writes an argument list longer than this; the limit keeps hostile lines quick.
        for i in open..<min(open + 400, tokens.count) {
            let t = tokens[i]
            if t.kind == .symbol {
                if ["(", "[", "{"].contains(t.text) { depth += 1 }
                if [")", "]", "}"].contains(t.text) { depth -= 1; if depth == 0 { break } }
                if depth == 1, t.text == ";" || t.text == "," {
                    hasSeparator = true
                    if t.text == ",", i + 1 < tokens.count, !tokens[i + 1].spaceBefore { isTight = true }
                }
            } else if depth == 1, t.kind == .number, t.text.contains(",") { grouped.append(i) }
        }
        return (grouped, hasSeparator, isTight)
    }
}

extension Parser {
    /// "max(1,500,2,500)": two numbers or four? The bracket is the current token.
    func rejectUnclearCommas(_ name: String) throws {
        guard Lexer.listTakers.contains(name) || name == "round", let inside = Lexer.arguments(toks, open: pos), !inside.grouped.isEmpty else { return }
        if inside.isTight || (!inside.hasSeparator && inside.grouped.count > 1) { throw EvalError("Put a space after the comma between two numbers") }
    }

    /// "Tiles 10x10", "10x10 cm" and "10-15%" are a size and a range: neither has one clear answer.
    func rejectSizes(_ kinds: [TokenKind?]) throws {
        guard toks.count > 2 else { return }
        var isSize = false
        for i in 1..<(toks.count - 1) where !toks[i].spaceBefore && !toks[i + 1].spaceBefore {
            let a = toks[i - 1], b = toks[i + 1]
            guard a.kind == .number, b.kind == .number else { continue }
            if toks[i].kind == .symbol, toks[i].text == "-", a.value < b.value, i + 2 < toks.count, percentToken(at: i + 2) > 0 { throw ParseFail() }
            guard toks[i].kind == .word, toks[i].lower == "x", a.isInt, b.isInt else { continue }
            if i + 2 < toks.count, let m = matchUnit(at: i + 2), m.unit.isPureLength { throw ParseFail() }
            isSize = true
        }
        if isSize, toks.indices.contains(where: { $0 >= lineStart && toks[$0].kind == .word && kinds[$0] == nil }) { throw ParseFail() }
        // "v1.2.3"
        for i in toks.indices.dropFirst(2) where toks[i].kind == .number && isSymbol(i - 1, ".") && !toks[i].spaceBefore && !toks[i - 1].spaceBefore {
            if toks[i - 2].kind == .word, toks[i - 2].text.last?.isNumber ?? false { throw ParseFail() }
        }
        // "10%-15%"
        for i in toks.indices where i > 1 && isSymbol(i, "-") && !toks[i].spaceBefore && i + 2 < toks.count && !toks[i + 1].spaceBefore {
            if percentToken(at: i - 1) == 1, toks[i - 2].kind == .number, toks[i + 1].kind == .number, percentToken(at: i + 2) > 0,
               toks[i - 2].value < toks[i + 1].value { throw ParseFail() }
        }
    }

    /// True when a sum in words begins at `i`: "multiply 3", "what % of", "GST on $110".
    func startsSpokenSum(at i: Int) -> Bool {
        let w = toks[i].lower
        if Words.sumVerbs.contains(w) { return startsValue(at: i + 1) }
        if w == "sum" { return isWord(i + 1, "of") && startsValue(at: i + 2) }
        if w == "what" { return percentToken(at: i + 1) > 0 || (isWord(i + 1, "is") && isWord(i + 2, "to")) }
        if Words.numerals[w] != nil {
            let k = isSymbol(i + 1, "-") ? i + 2 : i + 1
            return wordLower(k).map { Words.parts[$0] != nil && isWord(k + 1, "of") } ?? false
        }
        if changePhraseBegins(at: i) { return true }
        if Words.parts[w] != nil { return isWord(i + 1, "of") && startsValue(at: i + 2) }
        // "GST on $110": how much GST?
        return isWord(i + 1, "on") && startsValue(at: i + 2)
    }
}
