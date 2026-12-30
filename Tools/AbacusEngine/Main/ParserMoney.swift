// Money the way people type it: "$5K", "50c", "US $100", "$-5", "$100 per person", "$30 an hour",
// "$100 split 4 ways", and currency words that are also everyday English.
import Foundation
import AbacusData

extension Parser {
    // MARK: Scales

    private static let moneyScales: [String: Double] = [
        "k": 1e3, "K": 1e3, "m": 1e6, "M": 1e6, "MM": 1e6, "mm": 1e6, "b": 1e9, "B": 1e9, "T": 1e12,
    ]

    /// The scale after an amount of money: "$5K", "$1.5m", "$2MM", "$3 bn".
    func moneyScale(at i: Int) -> Double? {
        guard i < toks.count, toks[i].kind == .word, matchVariable(at: i) == nil else { return nil }
        if toks[i].lower == "mil" || toks[i].lower == "mio" || toks[i].lower == "mn" { return 1e6 }
        if let factor = scaleFactor(at: i), toks[i].text.count > 1 { return factor }
        guard let factor = Parser.moneyScales[toks[i].text] else { return nil }
        // "$5 K-mart"
        if i + 2 < toks.count, toks[i + 1].kind == .symbol, !toks[i + 1].spaceBefore, toks[i + 2].kind == .word, !toks[i + 2].spaceBefore,
           ["-", "&", "'", "’"].contains(toks[i + 1].text) { return nil }
        return factor
    }

    /// The scale between a number and its currency: "5K AUD", "1.5M USD", "2m €".
    func scaleBeforeMoney(at i: Int) -> Double? {
        guard i + 1 < toks.count, let factor = moneyScale(at: i), !toks[i].spaceBefore || toks[i].text == toks[i].text.uppercased() else { return nil }
        if toks[i + 1].kind == .currency { return i + 2 < toks.count && toks[i + 2].kind == .number ? nil : factor }
        return matchCurrency(at: i + 1) != nil ? factor : nil
    }

    // MARK: Cents

    /// The currency that "50c", "75 cents" or "99¢" is a hundredth of; nil when the word means something
    /// else. Beside euros it is euro cents. Beside money without cents the line is not understood.
    func centCurrency(at i: Int) throws -> Atom? {
        let t = toks[i]
        let isPlain = t.kind == .currency ? t.text == "¢" : t.lower == "cent" || t.lower == "cents"
        guard isPlain || (t.kind == .word && t.text == "c") else { return nil }
        // "$12 + 3 c flour"
        if !isPlain, i + 1 < toks.count, toks[i + 1].kind == .word, !Words.operators.contains(toks[i + 1].lower) { return nil }
        var codes = Set<String>()
        var hasTarget = false
        var next = 0
        while next < toks.count {
            let k = next, other = toks[k]
            next += 1
            guard k != i else { continue }
            var code: String?
            if other.kind == .currency { code = codeOfAmount(symbolAt: k) }
            else if other.kind == .word, other.text != "c", other.lower != "cents", matchVariable(at: k) == nil, let match = matchCurrency(at: k) {
                code = match.atom.currencyCode
                next = k + match.count
            }
            guard let code else { continue }
            if k > 0, let link = wordLower(k - 1), Words.conversions.contains(link) { hasTarget = true } else { codes.insert(code) }
        }
        if codes.isEmpty { return isPlain || hasTarget ? .currency(env.settings.defaultDollarCurrency) : nil }
        guard codes.count == 1, let code = codes.first, code == "EUR" || env.currencies.dollarCurrencyCodes.contains(code) else { throw ParseFail() }
        return .currency(code)
    }

    /// The currency of the amount whose symbol is token `k`. A code beside it decides: "USD $100",
    /// "$100 US"; it is then counted once, with the code. nil when a full code beside it speaks for it.
    private func codeOfAmount(symbolAt k: Int) -> String? {
        if toks[k].text == "$" {
            for i in [k - 1, k + 2] where toks.indices.contains(i) && toks[i].kind == .word && matchVariable(at: i) == nil {
                if let country = dollarCountry(at: i) { return country.currencyCode }
                if let code = matchCurrency(at: i)?.atom.currencyCode, env.currencies.dollarCurrencyCodes.contains(code) { return nil }
            }
        }
        return currencyAtom(forSymbol: toks[k].text)?.currencyCode
    }

    // MARK: A code beside a symbol

    /// Countries whose dollars are written "US $100" or "$100 US".
    private static let dollarCountries: Set<String> = ["US", "AU", "NZ", "CA", "HK", "SG"]
    private static let places: Set<String> = ["to", "in", "from", "for", "via", "around", "across", "the", "at", "near"]

    private func dollarCountry(at i: Int) -> Atom? {
        guard i < toks.count, toks[i].kind == .word, Parser.dollarCountries.contains(toks[i].text),
              let info = env.currencies.currency(forSymbol: toks[i].text + "$") else { return nil }
        return .currency(info.code)
    }

    /// "USD $100", "NZ $50": the code says which dollars. The next token is a currency symbol. nil when
    /// the word is not such a code; a code and a symbol that disagree ("EUR $50") are not understood.
    func parseCodeBeforeSymbol() throws -> Value? {
        let t = toks[pos], symbol = toks[pos + 1].text
        guard toks.indices.contains(pos + 2) else { return nil }
        let atom: Atom
        // A code that is also a word ("TOP $5") is taken as the word.
        if t.text.count >= 3, let info = env.currencies.lookupCode(t.text), env.currencies.lookupCode(t.lower) != nil {
            atom = .currency(info.code)
        } else if symbol == "$", let country = dollarCountry(at: pos) {
            // "Flight to NZ $500" goes to a place; "Flight NZ $500" could be either.
            if pos > lineStart, let last = marks.last, last.index == pos - 1, last.kind == .text, let w = wordLower(pos - 1) {
                if Parser.places.contains(w) { return nil }
                throw ParseFail()
            }
            atom = country
        } else {
            return nil
        }
        let isDollar = env.currencies.dollarCurrencyCodes.contains(atom.currencyCode ?? "")
        guard symbol == "$" ? isDollar : currencyAtom(forSymbol: symbol) == atom else { throw ParseFail() }
        take(.unit)
        guard case .quantity(var q)? = try parseCurrencyAmount() else { throw ParseFail() }
        // "USD $30 CAD"
        guard let own = currencyAtom(forSymbol: symbol), q.unit == Unit(own) || q.unit == Unit(atom) else { throw ParseFail() }
        q.unit = Unit(atom)
        return .quantity(q)
    }

    /// "$100 US" at the end of the amount; in "$100 US trip" the word belongs to the trip.
    func takeCountryAfterAmount(_ symbol: String) -> Atom? {
        guard symbol == "$", let country = dollarCountry(at: pos), atBoundary(pos + 1) else { return nil }
        take(.unit)
        return country
    }

    // MARK: Currency words

    /// Everyday words that name nothing but money after a number.
    private static let plainMoneyWords: Set<String> = [
        "dollar", "dollars", "buck", "bucks", "quid", "franc", "francs", "peso", "pesos",
    ]
    private static let priceWords: Set<String> = ["*", "×", "x", "·", "/", "÷", "@", "at", "per", "each", "times", "by"]

    /// The unit or currency straight after a number. Codes that are also words ("try", "rub") count when
    /// the line goes on to convert to money, "pounds" is money beside other money, and words such as
    /// "won" and "real" only where the amount ends.
    func matchAmountUnit(at i: Int) -> (unit: Unit, count: Int)? {
        let match = matchUnitOrCurrency(at: i)
        let w = toks[i].lower
        if let match, match.count == 1 {
            if w == "pound" || w == "pounds" {
                // "100 pounds in pounds" says nothing about money.
                if isWord(i + 2, "pound") || isWord(i + 2, "pounds") { return match }
                return poundsAreMoney(at: i) ? (Unit(Atom.currency("GBP")), 1) : match
            }
            guard match.unit.currencySplit != nil, toks[i].text == w, env.currencies.isEverydayWord(w), !Parser.plainMoneyWords.contains(w) else { return match }
            return endsMoney(i + 1) ? match : nil
        }
        if match == nil, (3...5).contains(w.count), convertsToMoney(at: i + 1), let info = env.currencies.lookupCode(toks[i].text, allowingAmbiguous: true) {
            return (Unit(Atom.currency(info.code)), 1)
        }
        return match
    }

    /// True for "in USD" or "to $" at token `i`, with nothing more to the target.
    private func convertsToMoney(at i: Int) -> Bool {
        guard let link = wordLower(i), Words.conversions.contains(link), i + 1 < toks.count else { return false }
        if toks[i + 1].kind == .currency { return true }
        guard let target = matchCurrency(at: i + 1) else { return false }
        return !isSymbol(i + 1 + target.count, "/") && !isWord(i + 1 + target.count, "per")
    }

    private func endsMoney(_ i: Int) -> Bool {
        guard let w = wordLower(i) else { return atBoundary(i) }
        if Words.conversions.contains(w) { return convertsToMoney(at: i) }
        return atBoundary(i) || w == "for" || w == "each"
    }

    /// "100 pounds in USD", "5 pounds + £3". With a price on the line ("5 pounds * $3/lb") or no other
    /// money, pounds are a weight.
    private func poundsAreMoney(at i: Int) -> Bool {
        if convertsToMoney(at: i + 1) { return true }
        guard atBoundary(i + 1) else { return false }
        var hasMoney = false
        for (k, t) in toks.enumerated() where k != i {
            if t.kind == .symbol || t.kind == .word, Parser.priceWords.contains(t.lower) { return false }
            if t.kind == .currency { hasMoney = true }
            if t.kind == .word, t.lower != "pound", t.lower != "pounds", !hasMoney, matchCurrency(at: k) != nil { hasMoney = true }
        }
        return hasMoney
    }

    /// The currency that "in pounds" or "in try" stands for when money is converted.
    func moneyTarget(for left: Value) -> (unit: Unit, count: Int)? {
        guard case .quantity(let q) = left, q.unit.currencySplit != nil, let t = peek(), t.kind == .word, matchVariable(at: pos) == nil else { return nil }
        if t.lower == "pound" || t.lower == "pounds", !isWord(pos + 1, "sterling") { return (Unit(Atom.currency("GBP")), 1) }
        guard matchUnitOrCurrency(at: pos) == nil, atBoundary(pos + 1), let info = env.currencies.lookupCode(t.text, allowingAmbiguous: true) else { return nil }
        // "$20 to bob", "$50 in all"
        guard !["all", "one", "etc", "top", "near", "link", "op"].contains(t.lower) else { return nil }
        guard t.text == t.text.uppercased() || !isWord(pos - 1, "to") || (pos > 1 && toks[pos - 2].kind == .word) else { return nil }
        return (Unit(Atom.currency(info.code)), 1)
    }

    /// "$100 in real terms": an everyday word that goes on is not a currency to convert to.
    func isEverydayTarget() -> Bool {
        guard let w = wordLower(pos), env.currencies.isEverydayWord(w), !Parser.plainMoneyWords.contains(w) else { return false }
        return isPlainWord(at: pos + 1)
    }

    // MARK: "per person"

    /// What an amount is counted by when that is not a unit: "$100 per person", "$12 per dozen".
    struct PerNoun: Equatable {
        var noun: String
        /// How many of them the amount is for: 12 for "per dozen".
        var size: Double = 1
    }

    private static let nounSizes: [String: Double] = ["dozen": 12, "hundred": 100, "thousand": 1e3, "million": 1e6]

    /// Takes "per person" or "/ticket" after an amount of money. The noun is not a divisor and is not
    /// shown; it only keeps "$100 per person + $20" from being added up.
    func takePerNoun(after q: Quantity) {
        guard q.unit.currencySplit != nil, let t = peek(), let n = peek(1), n.kind == .word, n.text == n.lower, matchVariable(at: pos + 1) == nil else { return }
        let isSlash = isSymbol(pos, "/")
        guard isSlash || (t.kind == .word && t.lower == "per" && matchVariable(at: pos) == nil) else { return }
        let size = Parser.nounSizes[n.lower]
        // "$100 / discount" looks like a sum with a name that has no value.
        if isSlash, t.spaceBefore || n.spaceBefore || n.text.count < 3 { return }
        guard size != nil || (isPlainWord(at: pos + 1) && n.lower != "cent") else { return }
        take(.op)
        take(.unit)
        flags.per = PerNoun(noun: n.lower, size: size ?? 1)
    }

    /// "$30 an hour", "$60,000 a year": after money the article before a unit means "per".
    func isPerArticle(_ q: Quantity) -> Bool {
        guard let w = wordLower(pos), w == "a" || w == "an", q.unit.currencySplit?.rest.isNone == true, matchVariable(at: pos) == nil,
              let m = matchUnitTerm(at: pos + 1) else { return false }
        return m.unit.currencySplit == nil && toks[pos + 1].text.count > 1
    }

    /// Settles "per person" when an amount is multiplied: a plain count uses it up. nil when the two
    /// sides do not go together. `left` and `right` are what each side was counted by.
    func multiplied(_ a: Value, _ b: Value, left: PerNoun?, right: PerNoun?) throws -> Value? {
        flags.per = nil
        guard let per = left ?? right else { return try calc.mul(a, b) }
        guard left == nil || right == nil else { return nil }
        let count = left == nil ? a : b
        if case .percent = count { flags.per = per; return try calc.mul(a, b) }
        guard case .quantity(let n) = count else { return nil }
        guard n.unit.isNone else {
            // "$20 per hour per person * 3 hours" is still for one person.
            guard case .quantity(let product) = try calc.mul(a, b), product.unit.currencySplit?.rest.isNone == true else { return nil }
            flags.per = per
            return .quantity(product)
        }
        return try calc.div(try calc.mul(a, b), .number(per.size))
    }

    // MARK: Splitting

    private static let smallNumbers: [String: Double] = ["two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10]
    private static let splitLinks: Set<String> = ["between", "among", "amongst", "by", "across"]

    /// "$100 divided between 4": the word only divides once the whole amount is known.
    func isSharing(at i: Int) -> Bool {
        guard let w = wordLower(i) else { return false }
        return w == "divided" && (wordLower(i + 1).map { $0 != "by" && Parser.splitLinks.contains($0) } ?? false)
    }

    /// "$100 split 4 ways", "$100 between 4 people", "$100 over 4". `start` is where the value began.
    func parseSplit(_ left: Value, start: Int) throws -> Value? {
        guard case .quantity(let q) = left, let t = peek() else { return nil }
        let isMoney = q.unit.currencySplit != nil
        let s = save()
        if t.kind == .number {
            // "Split $100 4 ways", "$15 100 times"
            guard t.isInt, !q.unit.isNone, let w = wordLower(pos + 1), endsLine(pos + 2) else { return nil }
            let isWays = w == "ways" && toks[..<pos].contains { $0.lower == "split" }
            guard isWays || w == "times", isWholeAmount(from: start) else { return nil }
            take(.number)
            take(.op)
            return isWays ? try calc.div(left, .number(t.value)) : try calc.mul(left, .number(t.value))
        }
        guard let word = wordLower(pos), matchVariable(at: pos) == nil else { return nil }
        switch word {
        case "split", "shared", "divided":
            take(.op)
            if isWord(pos, "evenly") || isWord(pos, "equally") { take(.op) }
            if let link = wordLower(pos), Parser.splitLinks.contains(link) { take(.op) } else if word != "split" { restore(s); return nil }
        case "between" where isMoney, "over" where isMoney:
            take(.op)
        default: return nil
        }
        if isWord(pos, "the") { take(.op) }
        // "split three ways"
        if let t = peek(), t.kind == .word, isWord(pos + 1, "ways"), let n = Parser.smallNumbers[t.lower], matchVariable(at: pos) == nil, isWholeAmount(from: start) {
            take(2, .number)
            return try calc.div(left, .number(n))
        }
        // "split people ways", with a line above that says how many people there are
        if let m = matchVariable(at: pos), case .quantity(let n) = m.value, n.unit.isNone, splitEnds(at: pos + m.count),
           isWord(pos + m.count, "ways") || !isWord(pos - 1, "split"), isWholeAmount(from: start) {
            take(m.count, .variable)
            return try calc.div(left, m.value)
        }
        guard let n = peek(), n.kind == .number, n.isInt, splitEnds(at: pos + 1), isWholeAmount(from: start) else { restore(s); return nil }
        take(.number)
        var share = Quantity(value: n.value)
        // "$1200 over 12 months" is $100 a month.
        if let m = pos < toks.count && toks[pos].kind == .word && matchVariable(at: pos) == nil ? matchUnitOrCurrency(at: pos) : nil {
            guard word == "over", m.unit.currencySplit == nil else { restore(s); return nil }
            take(m.count, .unit)
            share.unit = m.unit
        }
        return try calc.div(left, .quantity(share))
    }

    /// The count must end there: "50/50", "60%", "3-4 ways" and "4 and 6" say something else.
    private func splitEnds(at i: Int) -> Bool {
        guard i < toks.count else { return true }
        let t = toks[i]
        switch t.kind {
        case .word: return !["and", "or", "to", "am", "pm", "percent", "pct", "of", "per"].contains(t.lower)
        case .symbol: return t.text == ")" || (t.text != "%" && t.spaceBefore) || !(Parser.sumSymbols.contains(t.text) || t.text == ":")
        case .tag, .quoted: return true
        default: return false
        }
    }

    /// False for "$20 + $100": split all of it, or only the second amount? A percentage on top
    /// ("$80 + 15% tip split 4 ways") belongs to the whole.
    private func isWholeAmount(from start: Int) -> Bool {
        var used: [Int: TokenKind] = [:]
        for m in marks { used[m.index] = m.kind }
        var k = start
        while k < pos {
            if isSymbol(k, "("), closers[k] > k { k = closers[k] + 1; continue }
            if used[k] == .op, k > start, ["+", "-", "−", "plus", "minus", "less"].contains(toks[k].lower), used[k - 1] != .op || isSymbol(k - 1, ")") {
                var isPercent = isSymbol(k + 2, "%") || isWord(k + 2, "percent")
                if let m = matchVariable(at: k + 1), case .percent = m.value { isPercent = true }
                if !isPercent { return false }
            }
            k += 1
        }
        return true
    }
}
