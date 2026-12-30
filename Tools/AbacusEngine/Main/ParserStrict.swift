// The rules that keep unrelated numbers apart. A line is an optional list marker, an optional
// label, one expression and an optional note. When anything meaningful is left unused, the line has
// no answer: a missing answer is better than a wrong one.
import Foundation
import AbacusData

extension Words {
    /// Words that work on the value after them; unread in front of or behind a value, they mean the
    /// line was not understood. (`and`, `with`, `per` and `x` have rules of their own.)
    static let sums: Set<String> = [
        "plus", "minus", "subtract", "times", "multiplied", "mul", "divide", "divided", "mod", "xor", "less",
    ]
    /// Words that change the figure straight after them ("half 90", "exp 1").
    static let beforeFigure: Set<String> = [
        "half", "double", "twice", "triple", "thrice", "quadruple", "negative", "square", "cube", "exp", "not",
    ]
    /// Words that change the figure straight before them ("3 dozen", "5 squared", "1 and a half").
    static let afterFigure: Set<String> = [
        "dozen", "dozens", "hundred", "hundreds", "thousand", "thousands", "million", "millions", "billion", "billions",
        "trillion", "trillions", "grand", "half", "halves", "third", "thirds", "quarter", "quarters",
        "squared", "cubed", "factorial", "pct", "sq",
    ]
    /// Words that begin a remark, so a number in front of them has no noun ("$420 + 35 for taxes").
    static let remarks: Set<String> = [
        "for", "at", "in", "on", "to", "from", "by", "of", "off", "each", "extra", "more", "total", "and", "with", "as",
        "per", "is", "a", "an", "the", "this", "that", "because", "since", "until", "till", "not", "or", "but", "then",
    ]
    /// Words that turn a percentage into a reduction ("$50 with 20% off").
    static let reductions: Set<String> = ["off", "discount", "reduction", "rebate", "less"]
    static let of: Set<String> = ["of", "on", "off"]
    static let conversions: Set<String> = ["in", "into", "to", "as"]
}

extension Parser {
    static let bulletMarks: Set<String> = ["-", "*", "•", "–"]
    static let dashes: Set<String> = ["-", "−", "–", "—", "‒", "―"]
    /// Symbols that always belong to a calculation, wherever they are left over.
    static let sumSymbols: Set<String> = [
        "+", "-", "−", "*", "**", "/", "×", "÷", "·", "^", "=", "%", "<", ">", "<<", ">>",
        "(", ")", "[", "]", "{", "}", "–", "—", "‒", "―",
    ]

    /// Passes over one word (or a piece of a group) that is only text.
    func skipProse() {
        mark(pos, .text)
        pos += 1
        flags.prose += 1
    }

    // MARK: List markers and bullets

    /// Where the line's content starts, after "1.", "2)", "(3)", "[x]" or "[ ]" at token `i`.
    func skipListMarker() throws {
        let i = pos
        func pass(_ count: Int) {
            for k in i..<(i + count) { mark(k, .text) }
            pos = i + count
        }
        func spaced(_ k: Int) -> Bool { k < toks.count && toks[k].spaceBefore }
        // "[x] 5 kg", "[ ] Milk 3.50"
        if isSymbol(i, "[") {
            let inside = wordLower(i + 1) == "x" ? 1 : 0
            if isSymbol(i + 1 + inside, "]"), spaced(i + 2 + inside) { pass(2 + inside) }
            return
        }
        // "1. Milk", "2) Bread"
        if i + 2 < toks.count, toks[i].kind == .number, toks[i].isInt, toks[i].digitCount <= 3,
           isSymbol(i + 1, ".") || isSymbol(i + 1, ")"), !toks[i + 1].spaceBefore, spaced(i + 2), !isOperatorToken(i + 2) {
            pass(2)
            return
        }
        // "(3) Eggs"; but "(3) km" is a length, and "(3) 5" could be a product.
        if i + 3 < toks.count, isSymbol(i, "("), toks[i + 1].kind == .number, toks[i + 1].isInt, toks[i + 1].digitCount <= 3,
           isSymbol(i + 2, ")"), spaced(i + 3) {
            let next = toks[i + 3]
            if next.kind == .number || next.kind == .currency { throw ParseFail() }
            if next.kind == .word, !isOperatorToken(i + 3), !Words.of.contains(next.lower), next.lower != "is",
               matchVariable(at: i + 3) == nil, matchUnitOrCurrency(at: i + 3) == nil, !isConstant(at: i + 3) { pass(3) }
        }
    }

    /// A symbol or word that joins two values (a sign glued to its number is not one).
    private func isOperatorToken(_ i: Int) -> Bool {
        guard i < toks.count else { return false }
        let t = toks[i]
        if t.kind == .word { return Words.operators.contains(t.lower) && matchVariable(at: i) == nil || (t.lower == "x" && startsValue(at: i + 1)) }
        guard t.kind == .symbol, t.text != "(", t.text != "[", Parser.sumSymbols.contains(t.text) || Parser.structuralSymbols.contains(t.text) else { return false }
        return !((t.text == "-" || t.text == "+") && i + 1 < toks.count && !toks[i + 1].spaceBefore)
    }

    /// A word with no meaning of its own: not a unit, name, operator, function or date word.
    func isPlainWord(at i: Int) -> Bool {
        guard i < toks.count, toks[i].kind == .word else { return false }
        let w = toks[i].lower
        return !Words.operators.contains(w) && !Words.of.contains(w) && !isConstant(at: i) && !canStartValue(at: i)
            && scaleFactor(at: i) == nil && matchUnitOrCurrency(at: i) == nil && w != "percent"
    }

    // MARK: Values and labels

    func isConstant(at i: Int) -> Bool {
        guard i < toks.count, toks[i].kind == .word else { return false }
        return ["pi", "π", "tau", "τ"].contains(toks[i].lower)
    }

    /// True when a value is written at token `i` itself, with no label in front of it.
    func startsValue(at i: Int) -> Bool {
        guard i < toks.count else { return false }
        let t = toks[i]
        switch t.kind {
        case .number, .currency: return true
        case .symbol:
            if t.text == "(" { return true }
            return (t.text == "-" || t.text == "−") && i + 1 < toks.count && !toks[i + 1].spaceBefore && startsValue(at: i + 1)
        case .word: return matchVariable(at: i) != nil || isConstant(at: i) || (Functions.table[t.lower] != nil && isSymbol(i + 1, "("))
        default: return false
        }
    }

    /// True when only tags, quotes and ordinary punctuation are left from token `i` on.
    private func isEnd(_ i: Int) -> Bool {
        toks[min(i, toks.count)...].allSatisfy { t in
            t.kind == .tag || t.kind == .quoted || (t.kind == .symbol && !Parser.sumSymbols.contains(t.text) && !Parser.structuralSymbols.contains(t.text))
        }
    }

    /// A name in front of the first number is a value only when the line goes on to use it:
    /// "nights * $135" does, "Interest rate 5%" does not. `i` is the token after the name.
    func nameIsUsed(_ value: Value, next i: Int) -> Bool {
        if isEnd(i) { return true }
        let t = toks[i]
        switch t.kind {
        case .tag, .quoted: return nameIsUsed(value, next: i + 1)
        case .symbol:
            if t.text == "!" { return !t.spaceBefore && nameIsUsed(value, next: i + 1) }
            if Words.superscripts[t.text] != nil { return !t.spaceBefore }
            // "rate-limiter"
            if t.text == "-", !t.spaceBefore, i + 1 < toks.count, !toks[i + 1].spaceBefore, isPlainWord(at: i + 1) { return false }
            return Parser.structuralSymbols.contains(t.text) || t.text == "@"
        case .word:
            let w = t.lower, n = i + 1
            var isPercent = false, isDate = false
            if case .percent = value { isPercent = true }
            if case .date = value { isDate = true }
            if w == "of", case .quantity(let q) = value, q.unit.isNone, isPart(q.value) { return startsValue(at: n) }
            if Words.conversions.contains(w) { return isDate || isTargetStart(n) || powerWords(at: i) > 0 }
            if w == "until" || w == "till" { return isDate }
            if w == "and" || w == "with" { return percentLength(at: n) != nil }
            if w == "is" { return isWord(n, "what") || isWord(n, "to") || percentLength(at: n) != nil }
            if w == "at" { return startsValue(at: n) }
            if w == "x" { return isTimes(at: i) }
            if isPercent, percentLink(at: i) != nil { return true }
            if spokenOperator(at: i) != nil || powerWords(at: i) > 0 || (w == "out" && isWord(n, "of")) { return true }
            if Words.of.contains(w) { return isPercent }
            return Words.operators.contains(w)
        default: return false
        }
    }

    /// True when the words after "in", "to" or "as" can be converted to.
    private func isTargetStart(_ i: Int) -> Bool {
        guard i < toks.count else { return false }
        let t = toks[i]
        if t.kind == .number || t.kind == .currency || (t.kind == .symbol && t.text == "%") { return true }
        guard t.kind == .word else { return false }
        return ["a", "per", "pct", "percent", "percentage", "number"].contains(t.lower) || NumberStyle.keyword(t.lower) != nil
            || matchVariable(at: i) != nil || matchUnitOrCurrency(at: i) != nil
    }

    /// "a = 100", then "3 times a week": before an ordinary word or a unit, "a" is the article.
    func isArticle(at i: Int) -> Bool {
        guard toks[i].lower == "a", i + 1 < toks.count else { return false }
        let n = toks[i + 1]
        guard n.kind == .word, n.spaceBefore, n.lower != "a", n.lower != "x" else { return false }
        return !Words.operators.contains(n.lower) && !Words.of.contains(n.lower) && n.lower != "is" && !isConstant(at: i + 1)
            && matchVariable(at: i + 1) == nil
    }

    /// A word that would change the value written straight after it, had it been understood:
    /// "hourly rat times 8", "half 90", "Milk x 2".
    func changesNextValue(at i: Int) -> Bool {
        let t = toks[i]
        if Words.beforeFigure.contains(t.lower) { return startsValue(at: i + 1) }
        // A capital makes it a name: "Disney Plus $12".
        guard t.text == t.lower else { return false }
        if t.lower == "multiplied" || t.lower == "divided" || t.lower == "divide", isWord(i + 1, "by") { return true }
        guard Words.sums.contains(t.lower) || t.lower == "per" || t.lower == "x" else { return false }
        return (t.lower == "x" ? isTimes(at: i) : startsValue(at: i + 1)) && !(t.lower == "plus" && i == lineStart)
    }

    /// "average of 2 + 2 and 6": the start of a phrase that was not understood is not a label.
    func beginsPhrase(at i: Int) -> Bool {
        let w = toks[i].lower
        if Words.sumStarts.contains(w), startsSpokenSum(at: i) { return true }
        guard Parser.phraseHeads.contains(w), i + 2 < toks.count else { return false }
        return isWord(i + 1, "of") || isWord(i + 1, "between") || isWord(i + 1, "when")
    }
    private static let phraseHeads: Set<String> = [
        "half", "third", "quarter", "midpoint", "remainder", "average", "avg", "mean", "max", "maximum", "min", "minimum",
        "halves", "thirds", "quarters", "percent", "product", "quotient", "difference", "greater", "greatest", "larger", "largest", "bigger", "biggest", "lesser", "least", "smaller", "smallest",
    ]

    // MARK: Count and price

    /// Joins a count or a measure to a price: "2 nights at $129", "3 people $40 each". Two sides that
    /// cancel by dividing are divided: "$900 at $30/hour". nil when it is not clearly a price.
    func priced(_ a: Quantity, _ b: Quantity, each: Bool, atSign: Bool, mixed: Bool) throws -> Value? {
        if a.unit.isNone {
            // "Dinner for 4 at 7": a bare whole number after "at" may be the time.
            if b.unit.isNone { return each || atSign || b.value != b.value.rounded() || b.value > 24 ? .quantity(try calc.mulQ(a, b, invert: false)) : nil }
            return each || b.unit.currencySplit != nil ? .quantity(try calc.mulQ(a, b, invert: false)) : nil
        }
        if b.unit.isNone { return nil }
        let money = Dims(currency: 1)
        if a.unit.dims == money, b.unit.dims == money { return .quantity(try calc.mulQ(a, b, invert: true)) }
        if let shared = try cancelled(a, b) { return shared }
        // "2 weeks at $500". Small units are left alone: nobody means $50 for every minute of
        // "90 min at $50", and "1 hour 30 minutes at $50" has two units to choose from.
        guard !mixed, b.unit.singleAtom?.dims == money, let atom = a.unit.parts.first?.atom, a.unit.parts.count == 1,
              a.unit.parts[0].exp > 0, atom.dims != money, atom.offset == 0, atom.dims != Dims(temperature: 1), atom.dims != Dims(angle: 1),
              !isSmall(a.unit) else { return nil }
        return .quantity(Quantity(value: a.value * b.value, unit: b.unit))
    }

    private func isSmall(_ unit: Unit) -> Bool {
        guard let factor = try? calc.ctx.factor(unit) else { return false }
        switch unit.dims {
        case Dims(time: 1): return factor < 3600
        case Dims(mass: 1): return factor < (try? calc.ctx.factor(UnitTable.shared.lookup("oz")?.unit ?? unit)) ?? 0
        case Dims(length: 1): return factor <= 0.01
        case Dims(length: 3): return factor < 0.0001
        default: return false
        }
    }

    /// The product of two measures whose units cancel ("3 kg", "$5/kg"), or their quotient when
    /// only dividing cancels them ("$900", "$30/hour"). nil when neither does.
    func cancelled(_ a: Quantity, _ b: Quantity) throws -> Value? {
        let product = try calc.mulQ(a, b, invert: false)
        guard product.unit.parts.count < a.unit.parts.count + b.unit.parts.count else { return nil }
        func shares(sameSide: Bool) -> Bool {
            a.unit.parts.contains { p in
                b.unit.parts.contains { $0.atom.dims == p.atom.dims && (($0.exp > 0) == (p.exp > 0)) == sameSide }
            }
        }
        if shares(sameSide: false) { return .quantity(product) }
        // "5 km" and "2 km" share a unit, but nothing says to divide them.
        guard shares(sameSide: true), a.unit.dims != b.unit.dims else { return nil }
        return .quantity(try calc.mulQ(a, b, invert: true))
    }

    /// "1 m 20 cm", "2 weeks 3 days": the same kind of unit, each smaller than the one before.
    func mixedMeasure(_ left: Value, _ right: Value) throws -> Value? {
        guard case .quantity(let a) = left, case .quantity(let b) = right, !a.unit.isNone, a.unit.dims == b.unit.dims,
              a.unit.dims.currency == 0, a.unit.dims != Dims(temperature: 1), a.unit.parts.count == 1, b.unit.parts.count == 1,
              b.value >= 0, try calc.ctx.factor(a.unit) > calc.ctx.factor(b.unit) else { return nil }
        let first = try calc.ctx.convert(abs(a.value), from: a.unit, to: b.unit) + b.value
        var out = Quantity(value: a.value < 0 ? -first : first, unit: b.unit)
        if a.unit.dims == Dims(time: 1) {
            let sign = a.value < 0 ? -1.0 : 1.0
            out.parts = LengthParts((a.parts?.list ?? [a]) + [Quantity(value: b.value * sign, unit: b.unit)])
        }
        return .quantity(out)
    }

    // MARK: Unknown units

    /// "500 mcg in mg": the number has a unit Abacus does not know, so it must not simply become mg.
    /// `from` is where the number ended; the current token is "in", "to" or "as".
    func rejectUnknownUnit(_ left: Value, wordsFrom from: Int) throws {
        guard case .quantity(let q) = left, q.unit.isNone else { return }
        let words = (from..<pos).filter { toks[$0].kind == .word }.map { toks[$0].text }
        guard !words.isEmpty, let target = matchUnitTerm(at: pos + 1) else { return }
        let after = pos + 1 + target.count
        if after < toks.count, toks[after].kind == .word, !Words.operators.contains(toks[after].lower) { return }
        guard words.count <= 3 else { throw ParseFail() }
        throw EvalError("Don't know the unit '\(words.joined(separator: " "))'")
    }

    // MARK: The whole line

    /// Throws `ParseFail` when the expression did not use everything on the line that means something.
    func requireWholeLine() throws {
        var kinds = [TokenKind?](repeating: nil, count: toks.count)
        for m in marks where m.kind != .text { kinds[m.index] = m.kind }
        for i in flags.usedTags { kinds[i] = .tag }
        let first = kinds.firstIndex { $0 != nil } ?? toks.count
        // A separator is accounted for, but it is not a value.
        for i in flags.separators { kinds[i] = .text }
        for i in lineStart..<max(toks.count, lineStart) where kinds[i] == nil {
            if isMeaningful(i, kinds: kinds, afterValue: i > first) { throw ParseFail() }
        }
        try rejectRanges(kinds)
        try rejectPhoneNumbers(kinds)
        try rejectSizes(kinds)
    }

    /// Decides whether token `i`, which the expression did not use, matters. This is the one place
    /// that says what may be left over; `kinds` holds the kind of every token that was used.
    func isMeaningful(_ i: Int, kinds: [TokenKind?], afterValue: Bool) -> Bool {
        let t = toks[i]
        switch t.kind {
        case .number, .currency, .time, .date: return true
        case .tag, .quoted: return false
        case .symbol: return isMeaningfulSymbol(i, kinds: kinds)
        case .word: return isMeaningfulLeftoverWord(i, kinds: kinds, afterValue: afterValue)
        }
    }

    private func isMeaningfulSymbol(_ i: Int, kinds: [TokenKind?]) -> Bool {
        let t = toks[i]
        switch t.text {
        case "(":
            // "(with Bob)": brackets around plain words; the words are judged on their own.
            return closers[i] == i
        case ")":
            return openers[i].map { kinds[$0] != nil } ?? true
        case "-":
            // "e-bike": a hyphen inside a word.
            return !(i > 0 && !t.spaceBefore && toks[i - 1].kind == .word && i + 1 < toks.count
                     && toks[i + 1].kind == .word && !toks[i + 1].spaceBefore)
        case "!":
            // "2^3!", "(-1)!", "3!!": a factorial that was not worked out.
            guard i > 0 else { return false }
            // "5 !" on its own: 5, or its factorial?
            if t.spaceBefore { return flags.prose == 0 && !hasLabel && toks[i - 1].kind == .number && kinds[i - 1] != nil }
            return isSymbol(i - 1, ")") || (isSymbol(i - 1, "!") && kinds[i - 1] != nil)
                || (i > 1 && toks[i - 1].kind == .number && (isSymbol(i - 2, "^") || isSymbol(i - 2, "**")))
        default:
            if Parser.sumSymbols.contains(t.text) || t.text == "‰" { return true }
            // "6' in cm", "the 90's"
            if t.text == "'" || t.text == "’" { return i > 0 && !t.spaceBefore && toks[i - 1].kind == .number }
            guard let c = t.text.first, let scalar = c.unicodeScalars.first, !scalar.isASCII else { return false }
            // "½", "²", "≤", "±"; arrows are only decoration.
            return c.isNumber || (scalar.properties.generalCategory == .mathSymbol && !(0x2190...0x21FF).contains(scalar.value))
        }
    }

    private func isMeaningfulLeftoverWord(_ i: Int, kinds: [TokenKind?], afterValue: Bool) -> Bool {
        let t = toks[i]
        // "500mcg", "2x", "0b102": an unknown ending glued to a number.
        if i > 0, !t.spaceBefore, toks[i - 1].kind == .number { return true }
        // "Milk 3.50 x2"
        if t.lower.first == "x", t.lower.count > 1, t.lower.dropFirst().allSatisfy(\.isNumber) { return true }
        // "10 s²"
        if let end = t.text.last, end == "²" || end == "³" { return true }
        guard afterValue else { return false }
        // "5K AUD": 5 kelvin, or 5,000 dollars?
        if t.text.count == 3, t.text == t.text.uppercased(), kinds[i - 1] == .unit, toks[i - 1].kind == .word, matchCurrency(at: i) != nil { return true }
        guard t.text == t.lower else { return false }
        // "2 x-3": algebra, or 2 times -3?
        if t.lower == "x", toks[i - 1].kind == .number, i + 1 < toks.count, toks[i + 1].kind == .symbol { return true }
        let last = isEnd(i + 1)
        if Words.sums.contains(t.lower) { return !(last && (t.lower == "times" || t.lower == "less")) }
        func used(_ k: Int) -> Bool { k >= 0 && kinds[k] != nil }
        if Words.afterFigure.contains(t.lower) {
            return used(i - 1) || (i > 2 && ["a", "one"].contains(wordLower(i - 1)) && isWord(i - 2, "and") && used(i - 3))
        }
        // "12 in in ft", "200 + 10 per cent": a conversion or a percentage that was not worked out.
        if Words.conversions.contains(t.lower) {
            if isWord(i + 1, "in") { return true }
            if let target = matchUnitTerm(at: i + 1), atBoundary(i + 1 + target.count) { return true }
        }
        if t.lower == "per", isWord(i + 1, "cent") { return true }
        // "$200 with GST": how much GST?
        if t.lower == "with", used(i - 1), let next = wordLower(i + 1), ["gst", "vat", "tax", "hst", "pst"].contains(next) { return true }
        // "$85 hours" where hours has a value: a multiple of it, or only its noun?
        if used(i - 1), !isSymbol(i - 1, "%"), !isWord(i - 1, "percent"), matchVariable(at: i) != nil { return true }
        // "$135 at nights": a price the wrong way round
        if t.lower == "at", startsValue(at: i + 1) { return true }
        // "20% of salary": the operator is there but its value is not.
        if Words.of.contains(t.lower), used(i - 1), i + 1 < toks.count, toks[i + 1].kind == .word || isSymbol(i + 1, "-") || isSymbol(i + 1, "+") {
            if isSymbol(i - 1, "%") || isWord(i - 1, "percent") { return true }
            if let m = matchVariable(at: i - 1), case .percent = m.value { return true }
        }
        return false
    }

    /// "5-10 people", "24/7 support", "2024-25 season": figures joined by a hyphen or a slash, on a
    /// line with words, are a range, a name or a date. A line that is only the sum still calculates.
    private func rejectRanges(_ kinds: [TokenKind?]) throws {
        var hasRange = false
        for i in toks.indices.dropLast(2) where toks[i].kind == .number && toks[i + 2].kind == .number {
            guard toks[i + 1].kind == .symbol, ["-", "/"].contains(toks[i + 1].text), !flags.fractions.contains(i + 1), !toks[i + 1].spaceBefore, !toks[i + 2].spaceBefore else { continue }
            // "$120/4 people" can only be a division.
            if toks[i + 1].text == "/", i > 0, toks[i - 1].kind == .currency { continue }
            hasRange = true
            break
        }
        // "5 Jan-8 Jan" is from one to the other, not one less the other. The dash of a date, a place
        // or a span that was understood ("3-Mar-2027", "New-York", "9am-5pm") is not a minus.
        for i in toks.indices.dropLast(1) where i > 0 && isSymbol(i, "-") && !toks[i].spaceBefore && !toks[i + 1].spaceBefore {
            if kinds[i] == .op, kinds[i - 1] == .date, kinds[i + 1] == .date { throw ParseFail() }
        }
        guard hasRange else { return }
        if hasLabel { throw ParseFail() }
        var inTarget = false
        for (i, t) in toks.enumerated() where i >= lineStart {
            if t.kind == .word {
                switch kinds[i] {
                case .keyword: inTarget = Words.conversions.contains(t.lower) || (inTarget && t.lower != "of")
                case .op, .function, .variable, .constant: if t.lower != "per" { inTarget = false }
                case .unit where inTarget: break
                default: throw ParseFail()
                }
            } else if t.kind == .number || t.kind == .symbol && !["/", "*", "·", "×", "^", "%"].contains(t.text) {
                inTarget = false
            }
        }
    }

    /// "ABN 51 824 753 556": groups of digits after a label are a reference number unless a unit
    /// or a currency says otherwise.
    private func rejectPhoneNumbers(_ kinds: [TokenKind?]) throws {
        var label = hasLabel
        for (i, t) in toks.enumerated() where i >= lineStart {
            if t.kind == .word, kinds[i] == nil { label = true }
            guard label, t.kind == .number, t.text.contains(where: \.isWhitespace) else { continue }
            let marked = (i > 0 && kinds[i - 1] == .unit) || (i + 1 < toks.count && kinds[i + 1] == .unit)
            if !marked { throw ParseFail() }
        }
    }
}

/// Web and email addresses are text, whatever digits and symbols they hold.
enum LinkText {
    private static let pattern = try? NSRegularExpression(
        pattern: #"(?<![^\s(<\[])(?:[A-Za-z][A-Za-z0-9+.-]*://\S+|www\.\S+|[^\s@(<]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}[^\s)>]*)"#)

    /// The tokens with each address folded into a single word.
    static func folded(_ tokens: [Token], in source: String) -> [Token] {
        guard source.contains("://") || source.contains("www.") || source.contains("@"), let pattern else { return tokens }
        let line = source as NSString
        let links = pattern.matches(in: source, range: NSRange(location: 0, length: line.length)).map(\.range)
        guard !links.isEmpty else { return tokens }
        var out: [Token] = []
        for t in tokens {
            guard t.kind != .quoted, let link = links.first(where: { $0.location <= t.range.location && NSMaxRange(t.range) <= NSMaxRange($0) }) else {
                out.append(t)
                continue
            }
            var start = t.range.location
            if let last = out.last, last.range.location >= link.location { start = last.range.location; out.removeLast() }
            let range = NSRange(location: start, length: NSMaxRange(t.range) - start)
            let text = "link:" + line.substring(with: range)
            out.append(Token(kind: .word, text: text, lower: text.lowercased(), range: range, spaceBefore: true))
        }
        return out
    }
}
