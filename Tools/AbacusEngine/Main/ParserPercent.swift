// Percentages the way people write them: "20% off 10% off 100", "20% more than 50", "$120 with 15%
// discount", "25% of what number is 90", "what percent of 200 is 50", "3 out of 4 as a percentage".
import Foundation
import AbacusData

extension Words {
    /// Words that make "18% tip on $45" an amount on top.
    static let addOns: Set<String> = [
        "tip", "tips", "gratuity", "tax", "taxes", "gst", "vat", "hst", "pst", "surcharge", "markup", "fee", "fees", "increase", "raise", "rise", "extra",
    ]
    /// In front of a percentage these leave "on" unclear: "Discount 20% on $50", "Interest 5% on $1000".
    static let unclearOn: Set<String> = [
        "discount", "save", "saving", "savings", "reduction", "rebate", "cashback", "interest", "commission", "lvr", "duty", "deposit", "yield",
        "rate", "loan",
    ]
    /// Words that ask for a sum without naming what the percentage is.
    static let questions: Set<String> = ["what", "what's", "whats", "is", "s", "calculate", "a", "an", "the", "of", "with", "plus", "and"]
    /// Between "20% off" and an amount these make the amount a condition: "20% off orders over $50".
    static let conditions: Set<String> = [
        "for", "when", "if", "in", "to", "over", "above", "under", "until", "till", "first", "next", "last", "any", "every", "at", "by", "from", "with", "after", "per",
    ]
    /// Rates that mean nothing without their figure: "GST on $110".
    static let rates: Set<String> = addOns.union(["discount", "commission", "interest", "lvr", "duty"])
    /// The words `startsSpokenSum` looks at.
    static let sumStarts: Set<String> = sumVerbs.union(rates).union(numerals.keys).union(parts.keys).union(["sum", "what", "percent", "percentage", "pct", "%"])
    /// "20% more than 50" and "20% less than 50".
    static let moreThan: Set<String> = ["more", "higher", "greater", "bigger", "larger"]
    static let lessThan: Set<String> = ["less", "lower", "smaller", "fewer", "cheaper"]
    static let rises: Set<String> = ["increase", "rise", "gain", "growth", "markup"]
    static let falls: Set<String> = ["decrease", "drop", "fall", "discount", "reduction"]
    /// Words that stop the search for "of", "on" or "off" after a percentage.
    static let percentLinks: Set<String> = Set(["of", "on", "off", "above", "below"]).union(moreThan).union(lessThan)
}

extension Parser {
    // MARK: Reading the parts

    /// The number of tokens of "%", "percent", "per cent", "pct" or "percentage" at `i`; 0 when there is none.
    func percentToken(at i: Int) -> Int {
        guard i < toks.count else { return 0 }
        let t = toks[i]
        if t.kind == .symbol { return t.text == "%" ? 1 : 0 }
        guard t.kind == .word else { return 0 }
        switch t.lower {
        case "percent", "pct", "percentage": return matchVariable(at: i) == nil ? 1 : 0
        case "per": return isWord(i + 1, "cent") ? 2 : 0
        default: return 0
        }
    }

    /// "%" and its spellings, "‰", "basis points" straight after a figure: the figure as a percentage.
    func percentage(from figure: Double) throws -> Value? {
        guard let t = peek() else { return nil }
        if t.kind == .symbol, t.text == "‰" { take(.unit); return .percent(figure / 10) }
        if t.kind == .word, t.lower == "basis", isWord(pos + 1, "points") || isWord(pos + 1, "point") { take(2, .unit); return .percent(figure / 100) }
        let count = percentToken(at: pos)
        guard count > 0 else { return nil }
        // "5 percentage points" are not 5%.
        if isWord(pos + count, "points") || isWord(pos + count, "point") { throw ParseFail() }
        take(count, .unit)
        var value = Value.percent(figure), isLiteral = false
        if let next = peek(), next.kind == .symbol || powerWords(at: pos) > 0 { try applyPowers(to: &value, isLiteral: &isLiteral) }
        return value
    }

    /// "50 bps" that was just read: bits per second on its own, basis points beside an amount.
    private func basisPoints(_ v: Value) -> Double? {
        guard pos > 0, toks[pos - 1].lower == "bps", case .quantity(let q) = v, !q.unit.isNone else { return nil }
        return q.value / 100
    }

    /// How a percentage relates to what follows: "of", "on" (also "more than", "on top of") or "off"
    /// (also "less than", "off of").
    func percentLink(at i: Int) -> (mode: String, count: Int)? {
        guard let w = wordLower(i), Words.percentLinks.contains(w), matchVariable(at: i) == nil else { return nil }
        switch w {
        case "of": return ("of", 1)
        case "on": return ("on", isWord(i + 1, "top") && isWord(i + 2, "of") ? 3 : 1)
        case "off": return ("off", isWord(i + 1, "of") ? 2 : 1)
        case "above": return ("on", 1)
        case "below": return ("off", 1)
        default: return isWord(i + 1, "than") ? (Words.moreThan.contains(w) ? "on" : "off", 2) : nil
        }
    }

    /// The length of a percentage at `i` ("15%", "15 per cent", a name that holds one), or nil.
    func percentLength(at i: Int) -> Int? {
        guard i < toks.count else { return nil }
        if let m = matchVariable(at: i) { if case .percent = m.value { return m.count } else { return nil } }
        guard toks[i].kind == .number else { return nil }
        let count = percentToken(at: i + 1)
        return count > 0 ? count + 1 : nil
    }

    /// "off", "discount", "student discount" at `i`: how many words, or 0 when they take nothing off.
    func reductionLength(at i: Int) -> Int {
        for k in i..<min(i + 3, toks.count) {
            guard let w = wordLower(k) else { return 0 }
            if Words.reductions.contains(w) { return spokenOperator(at: k) == nil ? k - i + 1 : 0 }
            if !isPlainWord(at: k) { return 0 }
        }
        return 0
    }

    // MARK: A percentage of something

    /// One operand of a product: like `parseFactor`, with "10% of 50" and "10% off 10% off 100" read
    /// as one amount, so that "100 / 10% of 50" is 20.
    func parseShared(isDivisor: Bool = false) throws -> Value {
        let value = try parseFactor(isDivisor: isDivisor)
        if case .percent(let p) = value { return try parsePercentOf(p) ?? value }
        if let p = basisPoints(value), percentLink(at: pos) != nil { return try parsePercentOf(p) ?? value }
        return value
    }

    /// What "of", "on" or "off" and an amount make of the percentage `p` that was just read.
    func parsePercentOf(_ p: Double) throws -> Value? {
        guard pos < toks.count, toks[pos].kind == .word || toks[pos].kind == .tag || toks[pos].kind == .quoted else { return nil }
        let start = save()
        var factors: [Double] = []
        var last = p
        var base: Value?
        while base == nil {
            guard let mode = takePercentLink(isFirst: factors.isEmpty) else {
                if factors.isEmpty { return nil }
                base = .percent(last)
                break
            }
            factors.append(mode == "of" ? last / 100 : mode == "on" ? 1 + last / 100 : 1 - last / 100)
            let isQuestion = takeUnknown()
            let from = pos
            do {
                let right = try isQuestion ? parseBitOr() : parseFactor()
                if case .date = right { restore(start); return nil }
                if isQuestion { return try calc.div(right, .number(factors.reduce(1, *))) }
                // "25% of the what is 90" asks for something, but not in words Abacus knows.
                if passedOver(["what", "is"], from: from) || passedOver(Words.conditions, from: from) { restore(start); return nil }
                if case .percent(let next) = right { last = next } else { base = right }
            } catch is ParseFail {
                restore(start)
                return nil
            }
        }
        guard let base else { return nil }
        return try multiple(base, by: factors.reduce(1, *))
    }

    /// Takes "of", "on" or "off" after a percentage, with the word that names the percentage in
    /// front of it: "15% discount on $120" takes off, "18% tip on $45" adds, "80% LVR on $650,000"
    /// does neither.
    private func takePercentLink(isFirst: Bool) -> String? {
        let s = save()
        skipNoise(keeping: Words.percentLinks)
        guard let link = percentLink(at: pos) else { restore(s); return nil }
        // "$200 with 10% off with 10% GST": nothing follows this "off".
        if let next = wordLower(pos + link.count), Words.operators.contains(next), !startsFigure(at: pos + link.count) { restore(s); return nil }
        if let next = peek(link.count), next.kind == .symbol, next.text == "-" || next.text == "+", peek(link.count + 1)?.spaceBefore ?? true { restore(s); return nil }
        var mode = link.mode
        if flags.prose > s.flags.prose {
            if passedOver(Words.reductions, from: s.pos) {
                if mode == "of" { restore(s); return nil }
                mode = "off"
            } else if mode == "on", !passedOver(Words.addOns, from: s.pos) {
                restore(s)
                return nil
            }
        }
        // The label may say either: "Discount: 20% on $50", "Tip: 20% on $50".
        if isFirst, link.mode == "on", link.count == 1, flags.prose == s.flags.prose, percentToken(at: s.pos - 1) > 0 || isWord(s.pos - 1, "cent"), isUnclearOn(at: s.pos) {
            restore(s)
            return nil
        }
        take(link.count, .keyword)
        return mode
    }

    /// True when the words in front of the percentage before token `end` do not say that it is added.
    private func isUnclearOn(at end: Int) -> Bool {
        if hasLabel { return true }
        var isNamed = false, isAdded = false
        for m in marks where m.kind == .text && m.index < end && toks[m.index].kind == .word {
            let w = toks[m.index].lower
            if Words.unclearOn.contains(w) { return true }
            if Words.addOns.contains(w) { isAdded = true } else if !Words.questions.contains(w) { isNamed = true }
        }
        return isNamed && !isAdded
    }

    /// "what is", "what number is", "x is" after "25% of": the unknown that the rest of the line gives.
    private func takeUnknown() -> Bool {
        var end = pos
        if isWord(end, "what") {
            end += 1
            if let w = wordLower(end), ["number", "amount", "figure", "value", "price", "total"].contains(w), isWord(end + 1, "is") { end += 1 }
        } else if let w = wordLower(end), w.count == 1, w != "a", w != "e", matchVariable(at: end) == nil, startsFigure(at: end + 2) {
            end += 1
        } else { return false }
        guard isWord(end, "is") else { return false }
        take(end + 1 - pos, .keyword)
        return true
    }

    // MARK: Adding and taking off

    /// Settles what a percentage does after a word or a sign: "with 15% discount" takes it off,
    /// "and 18% tip" adds it. `right` becomes a percentage when it was written in basis points.
    /// nil when the words contradict each other ("+ 15% discount").
    func percentStep(_ op: String, _ left: Value, _ right: inout Value) -> Bool? {
        let isMinus = ["-", "−", "minus", "subtract"].contains(op)
        if let p = basisPoints(right) {
            if case .quantity(let q) = left, !q.unit.isNone, q.unit.currencySplit == nil { return isMinus }
            right = .percent(p)
        }
        guard case .percent = right else { return op == "after" ? nil : isMinus }
        let count = reductionLength(at: pos)
        guard count > 0 else { return op == "after" ? nil : isMinus }
        if op == "and" || op == "+" || op == "plus" { return nil }
        take(count, .keyword)
        return true
    }

    /// "$20 off $100": the current word is "off" and money was just read.
    func parseMoneyOff(_ left: Value) throws -> Value? {
        guard isWord(pos, "off"), pos + 1 < toks.count, toks[pos + 1].kind == .currency,
              case .quantity(let a) = left, a.unit.currencySplit != nil else { return nil }
        let s = save()
        take(.op)
        do {
            guard case .quantity(let b) = try parseFactor(), b.unit.dims == a.unit.dims else { restore(s); return nil }
            return try calc.add(.quantity(b), left, sub: true)
        } catch is ParseFail {
            restore(s)
            return nil
        }
    }

    /// "1/2%" and "3/4%" mean half and three quarters of a percent, not 1 divided by 2%. `slash` is
    /// where the "/" stands. nil when this is another kind of division; throws when it is unclear.
    func partOfPercent(slash: Int, _ left: Value) throws -> Value? {
        guard slash > 0, slash + 2 < pos + 1, isSymbol(slash, "/"), !toks[slash].spaceBefore, toks[slash - 1].kind == .number, toks[slash - 1].isInt,
              toks[slash + 1].kind == .number, toks[slash + 1].isInt, !toks[slash + 1].spaceBefore, percentToken(at: slash + 2) > 0 else { return nil }
        let n = toks[slash - 1].value, d = toks[slash + 1].value
        guard n < d, d <= 16 else { return nil }
        guard case .quantity(let q) = left, q.value == n, q.unit.isNone else { throw ParseFail() }
        return .percent(n / d)
    }

    // MARK: Questions

    /// A relative to B: "of" = A/B, "on" = the increase from B to A, "off" = the decrease from B to A.
    /// A change is measured against the size of the start: from -50 to -40 is up by 20%.
    func percentRelation(_ a: Value, _ b: Value, _ mode: String) throws -> Value {
        guard case .quantity(let ratio) = try calc.div(a, b), ratio.unit.isNone else {
            throw EvalError("Can't compare \(a.label) and \(b.label)")
        }
        let sign = calc.scalar(b) < 0 ? -1.0 : 1.0
        switch mode {
        case "on": return .percent((ratio.value - 1) * 100 * sign)
        case "off": return .percent((1 - ratio.value) * 100 * sign)
        default: return .percent(ratio.value * 100)
        }
    }

    /// True when "is what %" comes later on the line, so that "old to new" are two amounts.
    func percentQuestionFollows() -> Bool {
        guard pos + 2 < toks.count else { return false }
        return (pos + 1..<toks.count - 1).contains { isWord($0, "is") && isWord($0 + 1, "what") && percentToken(at: $0 + 2) > 0 }
    }

    /// "A to B is what %"
    func parsePercentChange(_ left: Value) throws -> Value? {
        let s = save()
        do {
            let b = try parseBitOr()
            skipNoise(keeping: ["is"])
            let count = percentToken(at: pos + 2)
            guard isWord(pos, "is"), isWord(pos + 1, "what"), count > 0 else { restore(s); return nil }
            take(2 + count, .keyword)
            // "50 to 40 is what % decrease": 20%, not -20%.
            if let w = wordLower(pos), Words.falls.contains(w) { take(.keyword); return try percentRelation(b, left, "off") }
            if let w = wordLower(pos), Words.rises.contains(w) { take(.keyword) }
            return try percentRelation(b, left, "on")
        } catch is ParseFail {
            restore(s)
            return nil
        }
    }

    /// "A is what % of B" and "A is 20% of what" ("is" already consumed).
    func parseIsForms(_ left: Value) throws -> Value? {
        let s = save()
        do {
            if isWord(pos, "what") {
                let count = percentToken(at: pos + 1)
                guard count > 0, let link = questionLink(at: pos + 1 + count) else { return nil }
                take(1 + count + link.count, .keyword)
                return try percentRelation(left, try parseBitOr(), link.mode)
            }
            guard case .percent(let p) = try parseUnary(), let link = percentLink(at: pos), isWord(pos + link.count, "what") else { restore(s); return nil }
            take(link.count + 1, .keyword)
            let factor = link.mode == "of" ? p / 100 : link.mode == "on" ? 1 + p / 100 : 1 - p / 100
            return try calc.div(left, .number(factor))
        } catch is ParseFail {
            restore(s)
            return nil
        }
    }

    /// What follows "is what %": "of", "more than", "out of", "increase on", "discount off".
    private func questionLink(at i: Int) -> (mode: String, count: Int)? {
        if let link = percentLink(at: i) { return link }
        guard let w = wordLower(i) else { return nil }
        if w == "out", isWord(i + 1, "of") { return ("of", 2) }
        guard let next = wordLower(i + 1), ["on", "from", "over", "off"].contains(next) else { return nil }
        return Words.rises.contains(w) ? ("on", 2) : Words.falls.contains(w) ? ("off", 2) : nil
    }

    /// "3 out of 4 as a percentage", "30 of 150 is what %", "1 in 4 as %": `left` was just read.
    func parseShareOf(_ left: Value) throws -> Value? {
        guard let w = wordLower(pos), w == "out" || w == "of" || w == "in" else { return nil }
        let count = w == "out" ? 2 : 1
        guard w != "out" || isWord(pos + 1, "of"), startsValue(at: pos + count), case .quantity = left else { return nil }
        let s = save()
        take(count, .keyword)
        do {
            let whole = try parseTerm()
            var end = pos
            if isWord(end, "is"), isWord(end + 1, "what") { end += 2 } else if let to = wordLower(end), Words.conversions.contains(to) {
                end += isWord(end + 1, "a") ? 2 : 1
            } else { restore(s); return nil }
            let percent = percentToken(at: end)
            guard percent > 0, questionLink(at: end + percent) == nil else { restore(s); return nil }
            take(end + percent - pos, .keyword)
            return try percentRelation(left, whole, "of")
        } catch is ParseFail {
            restore(s)
            return nil
        }
    }

    /// "what percent of 200 is 50", "what % is 50 of 200", "what is to 20 as 50 is to 100"
    func parseWhatPercent() throws -> Value? {
        if isWord(pos + 1, "is"), isWord(pos + 2, "to") {
            take(3, .keyword)
            let b = try parseTerm()
            guard isWord(pos, "as") else { throw ParseFail() }
            take(.keyword)
            let c = try parseTerm()
            guard isWord(pos, "is"), isWord(pos + 1, "to") else { throw ParseFail() }
            take(2, .keyword)
            return try calc.div(try calc.mul(b, c), try parseTerm())
        }
        let count = percentToken(at: pos + 1)
        guard count > 0 else { return nil }
        take(1 + count, .keyword)
        if isWord(pos, "is") {
            take(.keyword)
            let part = try parseTerm()
            guard let link = questionLink(at: pos) else { throw ParseFail() }
            take(link.count, .keyword)
            return try percentRelation(part, try parseTerm(), link.mode)
        }
        guard isWord(pos, "of") else { throw ParseFail() }
        take(.keyword)
        let whole = try parseTerm()
        guard isWord(pos, "is") else { throw ParseFail() }
        take(.keyword)
        return try percentRelation(try parseTerm(), whole, "of")
    }

    /// "percent change from 40 to 50", "% increase from 40 to 50"
    func parsePercentChangePhrase() throws -> Value? {
        guard changePhraseBegins(at: pos), let word = wordLower(pos + 1) else { return nil }
        guard isWord(pos + 2, "from") else { throw ParseFail() }
        take(3, .function)
        let start = try parseTerm()
        guard isWord(pos, "to") else { throw ParseFail() }
        take(.function)
        return try percentRelation(try parseTerm(), start, Words.falls.contains(word) ? "off" : "on")
    }

    /// "percent change", "percentage difference", "% increase" at `i`.
    func changePhraseBegins(at i: Int) -> Bool {
        guard percentToken(at: i) == 1, let w = wordLower(i + 1), i + 3 < toks.count else { return false }
        return w == "change" || w == "difference" || Words.rises.contains(w) || Words.falls.contains(w)
    }
}
