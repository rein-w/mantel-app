// Atoms (numbers, variables, references, functions, constants), conversion targets and percentage forms.
import Foundation
import AbacusData

extension Parser {
    // MARK: Atoms

    /// Parses one operand, skipping prose in front of it.
    ///
    /// A failure here means "no value starts at or after this position", which depends only on the
    /// position. Remembering it keeps speculative branches (a function name or an open parenthesis
    /// with nothing calculable after it) from re-scanning the same tail again and again.
    func parseAtom() throws -> Value {
        let start = pos
        let memoize = !flags.bareUnitOK
        steps += 1
        depth += 1
        defer { depth -= 1 }
        if steps > 50_000 || depth > Parser.maxDepth || stackIsLow { gaveUp = true }
        if gaveUp || (memoize && deadEnds.contains(start)) {
            flags.bareUnitOK = false
            flags.literalAtom = false
            throw ParseFail()
        }
        do {
            return try parseOperand()
        } catch let failure as ParseFail {
            if memoize { deadEnds.insert(start) }
            throw failure
        }
    }

    private func parseOperand() throws -> Value {
        var bareOK = flags.bareUnitOK
        flags.bareUnitOK = false
        flags.literalAtom = false
        let start = pos
        /// The words in front of the first value are a label (see `nameIsUsed`).
        let inLabel = depth == 1 && start == lineStart
        while let t = peek(), !gaveUp {
            switch t.kind {
            case .quoted, .tag:
                pos += 1
            case .date, .time:
                // "30:15": a length of time, as no clock shows it.
                if t.kind == .time, t.a >= 24 {
                    // "Score 45:30", "Ratio 100:30"
                    if flags.prose > 0, !toks.indices.contains(where: { $0 != pos && ($0 >= lineStart) && [.number, .time, .currency].contains(toks[$0].kind) }) { throw ParseFail() }
                    take(.date)
                    return .quantity(Quantity(value: Double(t.a * 3600 + t.b * 60 + max(t.c, 0)), unit: Unit(Std.clock)))
                }
                if let d = parseDate() { return .date(d) }
                mark(pos, .text)
                pos += 1
            case .number:
                if let d = parseDate() { return .date(d) }
                if let fraction = parseFractionOfUnit() { return fraction }
                take(.number)
                flags.literalAtom = true
                return .number(mixedFraction(whole: t) ?? t.value)
            case .currency:
                if let v = try parseCurrencyAmount() { return v }
                if bareOK, let atom = currencyAtom(forSymbol: t.text) {
                    take(.unit)
                    return .quantity(Quantity(value: 1, unit: Unit(atom)))
                }
                mark(pos, .text)
                pos += 1
            case .symbol:
                switch t.text {
                case "(":
                    let s = save()
                    take(.op)
                    do {
                        let v = try parseConversion()
                        if closers[s.pos] != s.pos { skipNoise() }
                        if isSymbol(pos, ")") { take(.op) } else if closers[s.pos] != s.pos { throw ParseFail() }
                        return v
                    } catch is ParseFail {
                        // "(with Bob)": skip the whole group as prose
                        restore(s)
                        let end = closers[pos]
                        // "(a + 3)": a sum that was not understood
                        if holdsValue(from: pos + 1, to: end) { throw ParseFail() }
                        for k in pos...end { mark(k, .text) }
                        pos = end + 1
                        flags.prose += 1
                    }
                case "-", "−", "+":
                    // "e-bike": a hyphen glued between two prose words
                    if t.text == "-", !t.spaceBefore, pos > 0, toks[pos - 1].kind == .word,
                       pos + 1 < toks.count, toks[pos + 1].kind == .word, !toks[pos + 1].spaceBefore,
                       !canStartValue(at: pos + 1) {
                        mark(pos, .text)
                        pos += 1
                        break
                    }
                    // "Coffee - $4.50": the dash ends the label
                    if pos > start, skipSeparator(inLabel: inLabel) { break }
                    if pos > start, isOperatorAfterWord() { throw ParseFail() }
                    let s = save()
                    take(.op)
                    do {
                        let v = try parseUnary()
                        return t.text == "+" ? v : try calc.negate(v)
                    } catch is ParseFail {
                        restore(s)
                        throw ParseFail()
                    }
                case "%":
                    // "% change from 40 to 50"
                    if let v = try parsePhrase() { return v }
                    throw ParseFail()
                default:
                    if skipSeparator(inLabel: inLabel) { break }
                    // "Fish & chips $12"
                    if t.text == "&", pos > start, isPlainWord(at: pos + 1) { mark(pos, .text); pos += 1; break }
                    // Operators and closers end the operand; any other symbol (punctuation, emoji) is prose.
                    if Parser.structuralSymbols.contains(t.text) { throw ParseFail() }
                    mark(pos, .text)
                    pos += 1
                }
            case .word:
                if inLabel, try skipLabelName() { break }
                if let v = try parseWordAtom(bareOK: bareOK) { return v }
                try skipLabelWord()
            }
            bareOK = false
        }
        throw ParseFail()
    }

    /// "Interest rate 5%" where rate has a value: the name is only a word of the label.
    private func skipLabelName() throws -> Bool {
        guard let m = matchVariable(at: pos), !nameIsUsed(m.value, next: pos + m.count) else { return false }
        if matchVariable(at: pos + m.count) != nil { throw ParseFail() }
        for _ in 0..<m.count { skipProse() }
        return true
    }

    /// Passes over a word in front of a value, unless it shows that the line was not understood.
    private func skipLabelWord() throws {
        let t = toks[pos]
        // "Room(204)" is a name with a number; "pow(2, 3)" is a function Abacus does not have
        if t.text.first?.isUppercase != true || t.text == t.text.uppercased() { try rejectUnknownFunction() }
        if isSymbol(pos + 1, "("), !toks[pos + 1].spaceBefore, holdsValue(from: pos + 2, to: closers[pos + 1]) { throw ParseFail() }
        if changesNextValue(at: pos) || beginsPhrase(at: pos) { throw ParseFail() }
        skipProse()
    }

    /// "y + 1", "COVID-19": an operator after a word that has no value.
    private func isOperatorAfterWord() -> Bool {
        peek(1)?.spaceBefore ?? true || (!toks[pos].spaceBefore && toks[pos - 1].kind == .word)
    }

    /// True when a value or an operator stands between two tokens of a group.
    private func holdsValue(from: Int, to end: Int) -> Bool {
        guard from < end else { return false }
        let unused = [TokenKind?](repeating: nil, count: toks.count)
        return (from..<end).contains { isMeaningful($0, kinds: unused, afterValue: false) }
    }

    /// Passes over a spaced dash between a label and what follows it.
    private func skipSeparator(inLabel: Bool) -> Bool {
        guard inLabel, flags.prose > 0, let t = peek(), t.kind == .symbol, Parser.dashes.contains(t.text), t.spaceBefore,
              peek(1)?.spaceBefore ?? false else { return false }
        flags.separators.append(pos)
        mark(pos, .text)
        pos += 1
        return true
    }

    /// "$10", "$ 10", "$2k", "$30 CAD", "€(5 + 5)".
    func parseCurrencyAmount() throws -> Value? {
        let s = save(), symbol = toks[pos].text
        guard var atom = currencyAtom(forSymbol: symbol) else { return nil }
        take(.unit)
        // "$-1.50", "$ -20", "$+20"
        var isNegative = false
        if let sign = peek(), sign.kind == .symbol, ["-", "−", "+"].contains(sign.text), let n = peek(1), n.kind == .number, !n.spaceBefore {
            isNegative = sign.text != "+"
            take(.op)
        }
        guard let n = peek() else { restore(s); return nil }
        var amount: Double
        if n.kind == .number {
            take(.number)
            amount = n.value
            if let factor = moneyScale(at: pos) { amount *= factor; take(.number) }
        } else if n.kind == .symbol, n.text == "(" {
            do {
                let prose = flags.prose
                guard case .quantity(let q) = try parseAtom(), q.unit.isNone, !n.spaceBefore || flags.prose == prose else { restore(s); return nil }
                amount = q.value
            } catch is ParseFail {
                restore(s)
                return nil
            }
        } else {
            restore(s)
            return nil
        }
        // "$30 CAD": a symbol plus a code means the code
        if matchVariable(at: pos) == nil, let c = matchCurrency(at: pos) {
            let u = matchUnit(at: pos)
            if u == nil || c.count > u!.count || !u!.strong {
                take(c.count, .unit)
                atom = c.atom
            }
        } else if let country = takeCountryAfterAmount(symbol) {
            atom = country
        }
        return .quantity(Quantity(value: isNegative ? -amount : amount, unit: Unit(atom)))
    }

    /// Resolves the word at the current position: variables, references, functions, constants,
    /// dates, then (only where allowed) bare units. Returns nil when the word is prose.
    private func parseWordAtom(bareOK: Bool) throws -> Value? {
        let t = toks[pos]
        let w = t.lower

        if let m = matchVariable(at: pos) {
            take(m.count, .variable)
            return m.value
        }
        let start = pos
        if peek(1)?.kind == .currency, let v = try parseCodeBeforeSymbol() { return v }
        if let v = try parsePoweredName() { return v }
        if let v = try parseReference() { return v }
        if let v = try parseFunction() { return v }
        if let v = try parsePhrase() { return v }
        assert(pos == start, "A reader that finds nothing must go back to where it started")

        switch w {
        case "pi", "π":
            take(.constant)
            return .number(Double.pi)
        case "tau", "τ":
            take(.constant)
            return .number(2 * Double.pi)
        case "e":
            if eIsConstant(at: pos) { take(.constant); return .number(M_E) }
        default:
            break
        }

        if let d = parseDate() { return .date(d) }

        if bareOK, let m = matchUnitOrCurrency(at: pos) {
            take(m.count, .unit)
            return .quantity(Quantity(value: 1, unit: try unitPower(m.unit)))
        }

        // "USD 50", "EUR 1,200": only worth a lookup when a number follows the phrase
        var numberFollows = false
        for k in 1...max(env.currencies.maxPhraseWords, 1) where pos + k < toks.count {
            if toks[pos + k].kind == .number { numberFollows = true; break }
            if toks[pos + k].kind != .word { break }
        }
        if numberFollows, let c = matchCurrency(at: pos), matchUnit(at: pos) == nil, pos + c.count < toks.count,
           !(c.count == 1 && env.currencies.isEverydayWord(w)),
           toks[pos + c.count].kind == .number {
            take(c.count, .unit)
            var amount = toks[pos].value
            take(.number)
            if let factor = moneyScale(at: pos) { amount *= factor; take(.number) }
            return .quantity(Quantity(value: amount, unit: Unit(c.atom)))
        }
        return nil
    }

    /// A lone "e" is Euler's number only when it sits next to maths, never in prose.
    func eIsConstant(at i: Int) -> Bool {
        // "Vitamin e - 500"
        if i > 0, toks[i - 1].kind == .word, let last = marks.last, last.index == i - 1, last.kind == .text { return false }
        // "2 x e"
        if let last = marks.last, last.index == i - 1, last.kind == .op, toks[i - 1].lower == "x" { return true }
        // "2 e"
        if i > 0, i + 1 == toks.count, toks[i - 1].kind == .number, flags.prose == 0, !hasLabel { return true }
        let mathSymbols: Set<String> = ["+", "-", "−", "*", "×", "/", "÷", "^", "(", "**"]
        if i > 0 {
            let p = toks[i - 1]
            if p.kind == .symbol, mathSymbols.contains(p.text) { return true }
            if p.kind == .word, Functions.table[p.lower] != nil { return true }
        }
        guard i + 1 < toks.count else { return false }
        let n = toks[i + 1]
        guard n.kind == .symbol else { return false }
        if n.text == "-" {
            // "e-bike" is a word, "e - 1" is maths
            return n.spaceBefore || !(i + 2 < toks.count && toks[i + 2].kind == .word && !toks[i + 2].spaceBefore)
        }
        return ["+", "*", "×", "/", "÷", "^", ")", "**"].contains(n.text)
    }

    // MARK: References and aggregates

    private func parseReference() throws -> Value? {
        let w = toks[pos].lower
        let doc = env.doc

        if w == "prev" || w == "previous" {
            // "Previous balance 500" is a label.
            if w == "previous", !atBoundary(pos + 1), wordLower(pos + 1) != nil, !isWord(pos + 1, "x") { return nil }
            guard let line = doc.previousLine(before: env.lineIndex) else {
                guard endsReference(pos + 1) else { return nil }
                take(.keyword)
                throw EvalError("Nothing above to use")
            }
            take(.keyword)
            return try answer(ofLine: line)
        }
        if w == "line", let n = peek(1), n.kind == .number, n.isInt {
            return try parseLineReference(n.value < 1e9 ? Int(n.value) : Int.max, words: 2)
        }
        if w.hasPrefix("line"), w.count > 4, let n = Int(w.dropFirst(4)) { return try parseLineReference(n, words: 1) }

        // "subtotal": everything since the last subtotal or heading.
        if w == "subtotal" || (w == "sub" && isWord(pos + 1, "total")) {
            // Set first, so that a subtotal that shows a message still ends its section.
            flags.isSubtotal = true
            if let v = try parseTotal(.sum, .subtotal, words: w == "sub" ? 2 : 1) { return v }
            flags.isSubtotal = false
            return nil
        }
        // "grand total": the subtotals so far, and the lines after them.
        if w == "grand", isWord(pos + 1, "total") {
            flags.isGrandTotal = true
            if let v = try parseTotal(.sum, .grandTotal, words: 2) { return v }
            flags.isGrandTotal = false
            return nil
        }

        guard let kind = Words.aggregates[w] else { return nil }
        // "total of #food"
        if isWord(pos + 1, "of"), pos + 2 < toks.count, toks[pos + 2].kind == .tag {
            return try parseTotal(kind, .tag(String(toks[pos + 2].text.dropFirst()).lowercased()), words: 3)
        }
        if w == "min", toks.count != 1 { return nil }
        return try parseTotal(kind, .block, words: 1)
    }

    /// The answer of line `index`, which is above this one.
    private func answer(ofLine index: Int) throws -> Value {
        guard let value = env.doc.records[index].value else { throw EvalError("Line \(index + 1) has a problem") }
        flags.across.lines.append(index)
        return value
    }

    /// True when a reference that finds nothing can be told apart from a sentence ("line 9 is long").
    private func endsReference(_ i: Int) -> Bool { atBoundary(i) && !isWord(i, "is") }

    /// "line 3" or "line3". The words are marked before any message, so the editor can still
    /// renumber the reference.
    private func parseLineReference(_ number: Int, words: Int) throws -> Value {
        env.doc.touched = true
        let index = number - 1
        let isAbove = index >= 0 && index < env.lineIndex && index < env.doc.records.count
        if !(isAbove && env.doc.records[index].kind == .value), !endsReference(pos + words) { throw ParseFail() }
        take(.keyword)
        if words == 2 { take(.number) }
        if number == env.lineIndex + 1 { throw EvalError("Line \(number) is this line") }
        if number == Int.max { throw EvalError("There is no line with that number") }
        guard number >= 1 else { throw EvalError("There is no line \(number)") }
        guard isAbove else { throw EvalError("Line \(number) comes later") }
        if env.doc.records[index].kind != .value, env.doc.records[index].kind != .error { throw EvalError("Line \(number) has no answer") }
        return try answer(ofLine: index)
    }

    /// A total written with `words` tokens. It must end the operand ("Total cost 500" is prose),
    /// and with nothing above to add up it is just a word in a sentence.
    private func parseTotal(_ kind: Aggregate, _ range: TotalRange, words: Int) throws -> Value? {
        let end = pos + words
        var isTag = false
        if case .tag = range { isTag = true }
        guard isTag || atBoundary(end) else { return nil }
        let found = env.doc.gather(range, before: env.lineIndex, adding: kind == .sum, skipping: factors(after: end))
        guard !found.values.isEmpty || (found.problem != nil && kind != .count) else {
            // "total + 5" with no total is not 5.
            if startsOperation(end) { throw ParseFail() }
            return nil
        }
        let s = save()
        take(isTag ? words - 1 : words, .keyword)
        if isTag {
            flags.usedTags.append(pos)
            take(.tag)
        }
        flags.usedAggregate = true
        flags.across.totals += 1
        if kind != .count, let problem = found.problem { throw EvalError(problem) }
        guard let value = try aggregate(kind, found.values) else {
            restore(s)
            if startsOperation(end) { throw ParseFail() }
            return nil
        }
        if kind == .sum { flags.across.sum = SumTaken(value: value, covers: found.covers) }
        return value
    }

    private func startsOperation(_ i: Int) -> Bool {
        guard i < toks.count else { return false }
        if toks[i].kind == .word { return Words.operators.contains(toks[i].lower) || toks[i].lower == "x" }
        // "sum-up": a hyphen inside a word.
        if toks[i].text == "-", !toks[i].spaceBefore, i + 1 < toks.count, toks[i + 1].kind == .word, !toks[i + 1].spaceBefore { return false }
        return toks[i].kind == .symbol && ["+", "-", "−", "*", "×", "·", "/", "÷", "^", "**", "%"].contains(toks[i].text)
    }

    /// Lines that set the plain numbers a total ending before token `i` is multiplied or divided
    /// by: in "total / guests" the guests are a factor, not one of the amounts.
    private func factors(after i: Int) -> Set<Int> {
        guard i < toks.count, ["*", "×", "·", "/", "÷", "x", "times", "multiplied", "divided", "per"].contains(toks[i].lower) else { return [] }
        let first = isWord(i + 1, "by") ? i + 2 : i + 1
        guard first < toks.count else { return [] }
        let last = isSymbol(first, "(") ? closers[first] : first
        var lines = Set<Int>()
        for k in first...last {
            guard let m = matchVariable(at: k), case .quantity(let q) = m.value, q.unit.isNone,
                  let line = env.doc.definingLine(of: m.name) else { continue }
            lines.insert(line)
        }
        return lines
    }

    private func aggregate(_ kind: Aggregate, _ values: [Value]) throws -> Value? {
        if kind == .count { return .number(Double(values.count)) }
        let tally = try Tally(values, ctx: calc.ctx, for: kind == .min || kind == .max ? .comparing : .adding,
                              dollar: env.settings.defaultDollarCurrency)
        guard tally.count > 0 else { return nil }
        switch kind {
        case .average: return tally.quantity(tally.sum / Double(tally.count))
        case .min: return tally.numbers.min().map(tally.quantity)
        case .max: return tally.numbers.max().map(tally.quantity)
        default: return tally.quantity(tally.sum)
        }
    }

    // MARK: Functions

    private func parseFunction() throws -> Value? {
        var name = toks[pos].lower
        var nameCount = 1
        if (name == "square" || name == "cube"), isWord(pos + 1, "root") {
            name = name == "square" ? "sqrt" : "cbrt"
            nameCount = isWord(pos + 2, "of") ? 3 : 2
        }
        guard let fn = Functions.table[name] else { return nil }
        let hasParen = isSymbol(pos + nameCount, "(")
        if Functions.needsParen.contains(name) && !hasParen { return nil }

        let s = save()
        take(nameCount, .function)
        do {
            // "log 2 (8)", "root 3 (8)"
            if name == "log" || name == "root", let n = peek(), n.kind == .number, isSymbol(pos + 1, "(") {
                take(.number)
                let args = try parseArguments(of: name)
                guard args.count == 1 else { restore(s); return nil }
                return try Functions.apply(name == "log" ? .log : .root, [.number(n.value), args[0]], calc)
            }
            let start = pos
            let args = hasParen ? try parseArguments(of: name) : [try parseUnary()]
            // "log 10 squared": the log of 100, or the square of log 10?
            if !hasParen, usesPowerWords(from: start) { throw EvalError("Add brackets to show what the power applies to") }
            return try Functions.apply(fn, args, calc)
        } catch is ParseFail {
            restore(s)
            return nil
        }
    }

    /// "(a; b; c)" — the opening parenthesis is the current token.
    private func parseArguments(of name: String) throws -> [Value] {
        try rejectUnclearCommas(name)
        take(.op)
        var args = [try parseConversion()]
        while let t = peek(), t.kind == .symbol, t.text == ";" || t.text == "," {
            take(.op)
            args.append(try parseConversion())
        }
        if isSymbol(pos, ")") { take(.op) }
        return args
    }

    // MARK: Conversion targets

    /// Parses what follows "in" / "to" / "as". Returns nil (position restored) when it is not a target.
    func parseTarget(_ left: Value) throws -> Value? {
        let s = save()
        guard let t = peek() else { return nil }

        // "as %", "as a % of B", "as a percent off B"
        var i = pos
        if isWord(i, "a") { i += 1 }
        let percent = percentToken(at: i)
        if percent > 0 {
            i += percent - 1
            for k in pos...i { mark(k, .keyword) }
            pos = i + 1
            if let link = percentLink(at: pos) {
                let s2 = save()
                take(link.count, .keyword)
                do {
                    let b = try parseBitOr()
                    return try percentRelation(left, b, link.mode)
                } catch is ParseFail {
                    restore(s2)
                }
            }
            switch left {
            case .quantity(let q) where q.unit.isNone: return .percent(q.value * 100)
            case .percent: return left
            default:
                guard atBoundary(pos) else { restore(s); return nil }
                throw EvalError("Can't show \(left.label) as a percentage")
            }
        }
        // "25% as decimal", "25% as a number"
        if case .percent(let p) = left, isWord(i, "decimal") || isWord(i, "number"), atBoundary(i + 1) {
            take(i + 1 - pos, .keyword)
            return .number(p / 100)
        }

        // "to 2 dp", "to 2 decimals", "to 2 decimal places"
        if t.kind == .number, t.isInt, let w = wordLower(pos + 1),
           ["dp", "decimals", "decimal", "digits"].contains(w) {
            if case .date = left { return nil }
            guard t.value <= 15 else { throw EvalError("At most 15 decimal places") }
            take(.number)
            take(.keyword)
            if isWord(pos, "places") || isWord(pos, "place") { take(.keyword) }
            flags.fixedDecimals = Int(t.value)
            return left
        }

        // Places and "unix" after a date or time, "date" after a number (ParserDatePhrases.swift)
        if let converted = try parseDateTarget(left) { return converted }
        if case .date = left { return nil }

        guard t.kind == .word || t.kind == .currency else { return nil }

        // A variable holding a quantity works as a unit: "60 kg in box"
        if t.kind == .word, let m = matchVariable(at: pos) {
            guard case .quantity(let held) = m.value, held.value != 0, held.value.isFinite,
                  case .quantity(let q) = left else { return nil }
            take(m.count, .variable)
            let factor = held.value * (try calc.ctx.factor(held.unit))
            let currency = env.currencies.lookup(phrase: m.name)?.code
            let atom = Atom("var:" + m.name, m.name, held.unit.dims, factor, currencyCode: held.unit.dims == Dims(currency: 1) ? currency : nil)
            if q.unit.isNone { return .quantity(Quantity(value: q.value / held.value, unit: Unit(atom))) }
            guard q.unit.dims == held.unit.dims else { throw EvalError("Can't convert \(q.unit.label) to \(m.name)") }
            return .quantity(Quantity(value: q.value * (try calc.ctx.factor(q.unit)) / factor, unit: Unit(atom)))
        }

        if t.kind == .word, let style = NumberStyle.keyword(t.lower) {
            if case .date = left { return nil }
            take(.keyword)
            try ValueFormatter.check(left, canBeShownAs: style)
            flags.style = style
            return left
        }

        if isEverydayTarget() { return nil }
        if var unit = try parseUnitExpression(startingWith: moneyTarget(for: left)) {
            if unit.singleAtom == Std.em, isWord(pos - 1, "rem") { unit = Unit(Std.rem) }
            switch left {
            case .quantity(let q):
                // "$30 per hour in EUR" stays a price per hour.
                if unit.singleAtom?.currencyCode != nil, let rest = q.unit.currencySplit?.rest, !rest.isNone { unit = unit.combined(with: rest, invert: false) }
                return .quantity(try calc.spanned(q, to: unit) ?? calc.convert(q, to: unit))
            case .percent: throw EvalError("Can't convert % to \(unit.label)")
            case .date: break
            }
        }
        restore(s)
        return nil
    }

    /// A compound unit such as "km/h" or "$/hour".
    private func parseUnitExpression(startingWith given: (unit: Unit, count: Int)? = nil) throws -> Unit? {
        guard let first = given ?? matchUnitTerm(at: pos) else { return nil }
        take(first.count, .unit)
        var unit = try unitPower(first.unit)
        while let t = peek() {
            let divide = (t.kind == .symbol && t.text == "/") || (t.kind == .word && t.lower == "per")
            let multiply = t.kind == .symbol && (t.text == "*" || t.text == "·" || t.text == "×")
            // "L/100km", "kWh per 100 km"
            if divide, t.kind == .word || !t.spaceBefore, let n = peek(1), n.kind == .number, n.isInt, n.value == 100,
               let km = matchUnitTerm(at: pos + 2), km.unit.singleAtom == Std.kilometre {
                take(.op)
                take(1 + km.count, .unit)
                unit = unit.combined(with: Unit(Std.hundredKilometres), invert: true)
                continue
            }
            guard divide || multiply, let m = matchUnitTerm(at: pos + 1) else { break }
            take(.op)
            take(m.count, .unit)
            unit = unit.combined(with: try unitPower(m.unit), invert: divide)
        }
        return unit
    }
}

// MARK: - Functions

enum Function {
    case sqrt, cbrt, root, abs, log, log2, ln, exp, fact, round, ceil, floor
    case sec, csc, cot
    case sin, cos, tan, asin, acos, atan, sinh, cosh, tanh
    case min, max, sum, average, fromunix
}

enum Functions {
    static let table: [String: Function] = [
        "sqrt": .sqrt, "√": .sqrt, "cbrt": .cbrt, "∛": .cbrt, "root": .root, "abs": .abs,
        "log": .log, "log10": .log, "log2": .log2, "ln": .ln, "exp": .exp, "fact": .fact, "factorial": .fact,
        "round": .round, "ceil": .ceil, "ceiling": .ceil, "floor": .floor,
        "sin": .sin, "cos": .cos, "tan": .tan, "sec": .sec, "csc": .csc, "cosec": .csc, "cot": .cot,
        "arcsin": .asin, "asin": .asin, "arccos": .acos, "acos": .acos, "arctan": .atan, "atan": .atan,
        "sinh": .sinh, "cosh": .cosh, "tanh": .tanh,
        "min": .min, "max": .max, "minimum": .min, "maximum": .max,
        "sum": .sum, "total": .sum, "average": .average, "avg": .average, "mean": .average,
        "fromunix": .fromunix,
    ]

    /// Names that are only functions when written with parentheses (otherwise units or aggregates).
    static let needsParen: Set<String> = [
        "min", "max", "minimum", "maximum", "sum", "total", "average", "avg", "mean", "fromunix", "exp",
        "sec", "csc", "cosec", "cot",
    ]

    static let completionWords: [String] = [
        "sqrt", "cbrt", "root", "abs", "log", "ln", "fact", "round", "ceil", "floor",
        "sin", "cos", "tan", "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh", "min", "max", "fromunix",
    ]

    static func apply(_ fn: Function, _ args: [Value], _ calc: Calc) throws -> Value {
        guard let first = args.first else { throw ParseFail() }
        let x = calc.scalar(first)

        /// Applies a function to the number and keeps the unit.
        func keepingUnit(_ f: (Double) -> Double) -> Value {
            switch first {
            case .quantity(let q): return .quantity(Quantity(value: f(q.value), unit: q.unit))
            case .percent(let p): return .percent(f(p))
            case .date: return first
            }
        }
        /// The argument in radians: degrees are converted, plain numbers are radians already.
        func radians() throws -> Double {
            if case .quantity(let q) = first, q.unit.dims == Dims(angle: 1) {
                return try calc.ctx.convert(q.value, from: q.unit, to: Unit(Std.radian))
            }
            return x
        }
        func clean(_ y: Double) -> Value { .number(abs(y) < 1e-15 ? 0 : y) }
        func angle(_ y: Double) -> Value { .quantity(Quantity(value: y, unit: Unit(Std.radian))) }
        /// Root of a quantity, unit included.
        func rooted(_ n: Int, _ f: (Double) -> Double) throws -> Value {
            guard case .quantity(let q) = first, !q.unit.isNone else { return .number(f(x)) }
            return .quantity(try calc.root(of: q, n))
        }

        switch fn {
        case .sqrt:
            if x < 0 { throw EvalError("Can't take the square root of a negative number") }
            return try rooted(2) { $0.squareRoot() }
        case .cbrt:
            return try rooted(3) { Foundation.cbrt($0) }
        case .root:
            guard args.count == 2 else { throw ParseFail() }
            let value = calc.scalar(args[1])
            if x == 0 { throw EvalError("Can't take the zeroth root") }
            if case .quantity(let q) = args[1], !q.unit.isNone {
                guard x == x.rounded(), x >= 1, x <= 12 else { throw EvalError("Can't take that root of \(q.unit.label)") }
                return .quantity(try calc.root(of: q, Int(x)))
            }
            if value < 0 {
                if x == x.rounded(), Swift.abs(x) < 1e9, Int(x) % 2 != 0 { return .number(-pow(-value, 1 / x)) }
                throw EvalError("Can't take an even root of a negative number")
            }
            return .number(pow(value, 1 / x))
        case .abs:
            return keepingUnit { Swift.abs($0) }
        case .log:
            if args.count == 2 {
                let value = calc.scalar(args[1])
                guard x > 0, x != 1, value > 0 else { throw EvalError("Can't take the logarithm of that") }
                return .number(Foundation.log(value) / Foundation.log(x))
            }
            guard x > 0 else { throw EvalError("Can't take the logarithm of zero or less") }
            return .number(log10(x))
        case .log2:
            guard x > 0 else { throw EvalError("Can't take the logarithm of zero or less") }
            return .number(Foundation.log2(x))
        case .ln:
            guard x > 0 else { throw EvalError("Can't take the logarithm of zero or less") }
            return .number(Foundation.log(x))
        case .exp:
            return .number(Foundation.exp(x))
        case .fact:
            guard x >= 0, x <= 170 else { throw EvalError("Can't take the factorial of that") }
            return .number(x == x.rounded() ? (1...Swift.max(1, Int(x))).reduce(1.0) { $0 * Double($1) } : tgamma(x + 1))
        case .round:
            if args.count >= 2 {
                let places = calc.scalar(args[1])
                guard places == places.rounded(), Swift.abs(places) <= 15 else { throw EvalError("Can't round to that many places") }
                return keepingUnit { DecimalRounding.rounded($0, places: Int(places)) }
            }
            return keepingUnit { DecimalRounding.rounded($0, places: 0) }
        case .ceil:
            return keepingUnit { DecimalRounding.ceil($0) }
        case .floor:
            return keepingUnit { DecimalRounding.floor($0) }
        case .sin:
            return clean(Foundation.sin(try radians()))
        case .cos:
            return clean(Foundation.cos(try radians()))
        case .tan, .sec, .csc, .cot:
            let angle = try radians(), sine = Foundation.sin(angle), cosine = Foundation.cos(angle)
            // At 90° the cosine is 0, apart from the rounding of pi, and tan has no value.
            if Swift.abs(fn == .tan || fn == .sec ? cosine : sine) <= Swift.max(1, Swift.abs(angle)) * 4.5e-16 {
                throw EvalError("\(fn) has no value at that angle")
            }
            return clean(fn == .tan ? sine / cosine : fn == .cot ? cosine / sine : 1 / (fn == .sec ? cosine : sine))
        case .asin:
            guard Swift.abs(x) <= 1 else { throw EvalError("arcsin needs a number from -1 to 1") }
            return angle(Foundation.asin(x))
        case .acos:
            guard Swift.abs(x) <= 1 else { throw EvalError("arccos needs a number from -1 to 1") }
            return angle(Foundation.acos(x))
        case .atan:
            return angle(Foundation.atan(x))
        case .sinh:
            return .number(Foundation.sinh(x))
        case .cosh:
            return .number(Foundation.cosh(x))
        case .tanh:
            return .number(Foundation.tanh(x))
        case .min, .max, .sum, .average:
            let tally = try Tally(calc.clockLengths(args), ctx: calc.ctx, for: fn == .min || fn == .max ? .comparing : .adding, listed: true)
            guard tally.count > 0 else { throw ParseFail() }
            switch fn {
            case .min: return tally.quantity(tally.numbers.min() ?? 0)
            case .max: return tally.quantity(tally.numbers.max() ?? 0)
            case .sum: return tally.quantity(tally.sum)
            default: return tally.quantity(tally.sum / Double(tally.count))
            }
        case .fromunix:
            guard x.isFinite, Swift.abs(x) < 1e12 else { throw ParseFail() }
            return .date(DateValue(date: Date(timeIntervalSince1970: x), hasDate: true, hasTime: true, zone: nil))
        }
    }
}
