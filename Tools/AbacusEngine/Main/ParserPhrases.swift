// Phrases that read like a sentence: "half of 90", "midpoint between 5 and 10",
// "days between April 3 and June 12", "random number between 1 and 6". Also the checks that turn
// lines Abacus cannot work out into a message, where it used to answer from the leftover numbers.
import Foundation
import AbacusData

extension Parser {
    // MARK: Phrases

    /// Parses a phrase starting at the current word. Returns nil, with the position restored, when
    /// the words do not finish the phrase, so "Half board 120" stays prose.
    func parsePhrase() throws -> Value? {
        let s = save()
        do {
            if let v = try parsePhraseCore() { return v }
        } catch is ParseFail {}
        restore(s)
        return nil
    }

    private static let listFunctions: [String: Function] = [
        "average": .average, "avg": .average, "mean": .average,
        "max": .max, "maximum": .max, "greater": .max, "greatest": .max, "larger": .max, "largest": .max,
        "bigger": .max, "biggest": .max,
        "min": .min, "minimum": .min, "lesser": .min, "least": .min, "smaller": .min, "smallest": .min,
    ]

    private func parsePhraseCore() throws -> Value? {
        let w = toks[pos].lower
        if let v = try parseUnitsInAmount() { return v }
        switch w {
        case "half", "third", "quarter":
            // "the third of 5 payments" is one of them, not a third.
            guard isWord(pos + 1, "of"), !(w != "half" && pos > 0 && isWord(pos - 1, "the")), !followsOrdinal else { return nil }
            take(2, .function)
            return try calc.div(try parseFactor(), .number(w == "half" ? 2 : w == "third" ? 3 : 4))
        case "midpoint":
            guard isWord(pos + 1, "between") || isWord(pos + 1, "of") else { return nil }
            take(2, .function)
            let items = try parseList()
            guard items.count == 2 else { throw ParseFail() }
            return try calc.div(try calc.add(items[0], items[1], sub: false), .number(2))
        case "remainder":
            guard isWord(pos + 1, "of") else { return try parseSpokenSum() }
            take(2, .function)
            let a = try parseFactor()
            guard isWord(pos, "divided") || isWord(pos, "mod") || isWord(pos, "over") || isSymbol(pos, "/") || isSymbol(pos, "÷") else {
                throw ParseFail()
            }
            take(.function)
            if isWord(pos, "by") { take(.function) }
            return try calc.mod(a, try parseFactor())
        case "random":
            var i = pos + 1
            if isWord(i, "number") || isWord(i, "integer") { i += 1 }
            let range = isWord(i, "from")
            guard range || isWord(i, "between") else { return nil }
            take(i - pos + 1, .function)
            let a = try parseFactor()
            guard isWord(pos, range ? "to" : "and") else { throw ParseFail() }
            take(.function)
            return try random(a, try parseFactor())
        default:
            if let fn = Parser.listFunctions[w] {
                guard isWord(pos + 1, "of") else { return nil }
                take(2, .function)
                let items = try parseList()
                guard items.count >= 2 else { throw ParseFail() }
                return try Functions.apply(fn, items, calc)
            }
            if let v = try parseSpokenSum() { return v }
            return try parseSpan()
        }
    }

    /// "5 and 10", "2, 4 and 9".
    func parseList() throws -> [Value] {
        var items = [try parseTerm()]
        while isWord(pos, "and") || isSymbol(pos, ",") {
            let s = save()
            take(.function)
            if isWord(pos, "and") { take(.function) }
            do { items.append(try parseTerm()) } catch is ParseFail { restore(s); break }
        }
        return items
    }

    /// A number from `a` to `b`: whole when both ends are whole. The draw depends on the line's
    /// words and on how many random lines come before it, so it stays put until the line is edited.
    private func random(_ a: Value, _ b: Value) throws -> Value {
        guard case .quantity(let x) = a, case .quantity(var y) = b else { throw ParseFail() }
        if !x.unit.isNone, !y.unit.isNone, x.unit != y.unit { y = try calc.convert(y, to: x.unit) }
        let lo = min(x.value, y.value), hi = max(x.value, y.value)
        guard lo.isFinite, hi.isFinite else { throw ParseFail() }
        var hasher = Hasher()
        hasher.combine(env.doc.randomLines)
        for t in toks { hasher.combine(t.text) }
        let bits = UInt64(bitPattern: Int64(hasher.finalize()))
        flags.usedRandom = true
        env.doc.touched = true
        let unit = x.unit.isNone ? y.unit : x.unit
        if lo == lo.rounded(), hi == hi.rounded(), hi - lo < 9e15 {
            return .quantity(Quantity(value: lo + Double(bits % UInt64(hi - lo + 1)), unit: unit))
        }
        let fraction = Double(bits >> 11) / Double(UInt64(1) << 53)
        return .quantity(Quantity(value: lo + (hi - lo) * fraction, unit: unit))
    }

    // MARK: Spans of time

    /// "days between A and B", "weeks until A", "days since A", "workdays from A to B",
    /// "time between 9am and 5pm", "time difference between New York and London".
    private func parseSpan() throws -> Value? {
        // Most words begin no span. Finding out must stay cheap in stack: this runs for every word,
        // also at the deepest level of nested brackets.
        let links: Set<String> = ["between", "until", "till", "since", "from", "in", "left", "remaining"]
        guard (1...4).contains(where: { links.contains(wordLower(pos + $0) ?? "") }) else { return nil }
        return try readSpan()
    }

    private func readSpan() throws -> Value? {
        // Counts only start a line, or follow "how many" (and stay off the stack inside brackets).
        if pos == 0 || pos == 2, let counted = try parseCount() { return counted }
        var i = pos
        var unit: Unit?
        if isWord(i, "time"), isWord(i + 1, "difference") {
            i += 2
        } else if isWord(i, "time") || isWord(i, "difference") {
            i += 1
        } else if matchVariable(at: i) == nil, let m = matchUnit(at: i), m.unit.singleAtom?.dims == Dims(time: 1) {
            unit = m.unit
            i += m.count
            // "days left until 1 Jan"
            if isWord(i, "left"), isWord(i + 1, "until") || isWord(i + 1, "till") { i += 1 }
        } else {
            return nil
        }
        guard let link = wordLower(i), ["between", "until", "till", "since", "from"].contains(link) else { return nil }
        for k in pos..<i { mark(k, unit == nil ? .keyword : .unit) }
        mark(i, .keyword)
        pos = i + 1

        // Two places: how far apart their clocks are right now.
        if unit == nil, link == "between", let first = matchZone(at: pos), isWord(pos + first.count, "and"),
           let second = matchZone(at: pos + first.count + 1), atBoundary(pos + first.count + 1 + second.count) {
            take(first.count, .date)
            take(.keyword)
            take(second.count, .date)
            let moment = env.now
            let seconds = second.match.timeZone.secondsFromGMT(for: moment) - first.match.timeZone.secondsFromGMT(for: moment)
            return .quantity(Quantity(value: Double(seconds) / 3600, unit: Unit(Std.hour)))
        }

        // "hours between 9 and 5": bare numbers are not times, and adding them up would mislead.
        if pos + 2 < toks.count, toks[pos].kind == .number, isWord(pos + 1, link == "between" ? "and" : "to"),
           toks[pos + 2].kind == .number || toks[pos + 2].kind == .time {
            throw EvalError("Write dates or times, like 9am and 5pm")
        }
        // "years since 2020": the bare number would come back as the answer.
        if unit != nil, let n = peek(), n.kind == .number, n.isInt, atBoundary(pos + 1), gluedMonth(at: pos + 1) == nil {
            throw EvalError(n.digitCount == 4 ? "Write a full date, like 1 Jan \(n.text)" : "Write dates or times, like 9am and 5pm")
        }

        let today = Parser.dayKey(dayNumbers(env.startOfToday))
        var from: DateValue, to: DateValue
        switch link {
        case "between", "from":
            from = try parseDateOperand()
            guard isWord(pos, link == "between" ? "and" : "to") || (link == "from" && (isWord(pos, "until") || isWord(pos, "till"))) else {
                return .date(.broken(nil))
            }
            take(.keyword)
            do { to = try parseSpanEnd(after: &from) } catch is ParseFail { return .date(.broken(nil)) }
        case "since":
            from = try parseDateOperand(.onOrBefore(today))
            to = present(like: from)
            // "since 5pm Wednesday", typed on Wednesday morning
            try settleNow(&from, now: to.date, step: -1)
        default:
            to = try parseDateOperand(.onOrAfter(today))
            from = present(like: to)
            try settleNow(&to, now: from.date, step: 1)
        }
        return try span(from: from, to: to, in: unit, inclusive: takeInclusive())
    }

    /// The second date of a span, read in the light of the first. The first one changes when the
    /// second gives it a year: "20 Dec to 5 Jan 2027".
    private func parseSpanEnd(after from: inout DateValue) throws -> DateValue {
        try from.check()
        var to = try parseDateOperand(from.hasDate ? .onOrAfter(Parser.dayKey(dayNumbers(from.date, from.zone))) : .plain)
        while case .date(let later)? = try continueDate(to, minLevel: 4) { to = later }
        // "1 Mar 2019 to 5 Apr": this year or 2019?
        if to.loose == .year, from.loose == .no, from.date < env.now.addingTimeInterval(-366 * 86_400) {
            throw EvalError("Add a year to the second date")
        }
        if from.loose == .year, to.hasDate, to.loose == .no || to.loose == .today {
            let start = dayNumbers(from.date, from.zone)
            let year = year(month: start.month, day: start.day, .onOrBefore(Parser.dayKey(dayNumbers(to.date, to.zone))))
            try setDay(&from, (year, start.month, start.day))
        }
        return to
    }

    /// Reads a date, looking for a missing year in the direction the words give.
    private func parseDateOperand(_ aim: DateAim = .plain) throws -> DateValue {
        let s = save()
        // Words may come first: "days until our trip on 5 March".
        while let t = peek(), t.kind != .symbol, t.kind != .currency, matchVariable(at: pos) == nil {
            if let d = try readDate(aim) { return d }
            guard t.kind == .word, !Words.operators.contains(t.lower), Functions.table[t.lower] == nil else { break }
            mark(pos, .text)
            pos += 1
        }
        restore(s)
        guard case .date(var d) = try parseUnary() else { throw ParseFail() }
        // A named date ("start = 5 Jan") already shows its year on its own line.
        if d.loose == .year || d.loose == .weekday { d.loose = .no }
        return d
    }

    /// Today for a date, this moment for a time.
    private func present(like other: DateValue) -> DateValue {
        DateValue(date: other.hasTime ? env.now : env.startOfToday, hasDate: other.hasDate, hasTime: other.hasTime, zone: nil)
    }

    /// Puts a date or time on another day, keeping its time of day.
    func setDay(_ d: inout DateValue, _ day: DayNumbers) throws {
        let c = calc.calendar(d.zone).dateComponents([.hour, .minute, .second], from: d.date)
        guard isRealDay(day), let date = moment(day, (c.hour ?? 0, c.minute ?? 0, c.second ?? 0), d.zone) else { throw ParseFail() }
        d.date = date
    }

    /// Moves a date to its next or previous occurrence: a day for a time, a week for a weekday, a
    /// year for a day and month. A full date stays where it is.
    private func nudge(_ d: inout DateValue, by step: Int) throws {
        let comps: DateComponents
        switch d.loose {
        case .clock where !d.hasDate: comps = DateComponents(day: step)
        case .weekday: comps = DateComponents(day: 7 * step)
        case .year: comps = DateComponents(year: step)
        default: return
        }
        if let date = calc.calendar(d.zone).date(byAdding: comps, to: d.date) { d.date = date }
    }

    /// "until 9am" is the next 9am, "since 5pm" the last 5pm.
    private func settleNow(_ d: inout DateValue, now: Date, step: Int) throws {
        guard d.hasTime else { return }
        func passed(_ x: DateValue) -> Bool { step > 0 ? x.date < now : x.date > now }
        if passed(d) { try nudge(&d, by: step) }
        guard d.loose == .clock, !d.hasDate else { return }
        if passed(d) { try nudge(&d, by: step) }
        // A place across the date line can be more than a day away.
        while true {
            var nearer = d
            try nudge(&nearer, by: -step)
            if passed(nearer) { return }
            d = nearer
        }
    }

    /// Settles bare times against the other end of a span: they are on the same day, and the end is
    /// never before the start ("10pm to 2am" runs past midnight).
    private func settleTimes(_ a: inout DateValue, _ b: inout DateValue) throws {
        try a.check()
        try b.check()
        let looseA = a.loose == .clock && !a.hasDate, looseB = b.loose == .clock && !b.hasDate
        guard looseA || looseB else { return }
        // "9am to 5pm Sydney": is the 9am in Sydney too?
        if looseA, looseB, (a.zone == nil) != (b.zone == nil) {
            let offsetA = calc.calendar(a.zone).timeZone.secondsFromGMT(for: a.date)
            guard offsetA == calc.calendar(b.zone).timeZone.secondsFromGMT(for: b.date) else {
                throw EvalError("Say which place each time is in")
            }
        }
        if a.hasDate != b.hasDate {
            // "1 Jan 2027 9am to 5pm": the bare time is on the other end's day.
            guard a.hasTime, b.hasTime else { throw ParseFail() }
            if looseB, a.hasDate { try setDay(&b, dayNumbers(a.date, a.zone)) }
            if looseA, b.hasDate { try setDay(&a, dayNumbers(b.date, b.zone)) }
        }
        for _ in 0..<3 where b.date < a.date {
            if looseB { try nudge(&b, by: 1) } else { try nudge(&a, by: -1) }
        }
    }

    /// "inclusive" after a span counts the first day too.
    private func takeInclusive() -> Bool {
        guard isWord(pos, "inclusive") else { return false }
        take(.keyword)
        return true
    }

    private func span(from start: DateValue, to end: DateValue, in unit: Unit?, inclusive: Bool = false) throws -> Value {
        var a = start, b = end
        try settleTimes(&a, &b)
        if inclusive {
            guard a.hasDate, b.hasDate, !a.hasTime, !b.hasTime else { throw EvalError("Only whole days can be inclusive") }
            // Workdays leave out the first day of a span, other units the last moment of it.
            let backwards = b.date < a.date
            func shifted(_ d: inout DateValue, _ days: Int) {
                d.date = env.calendar.date(byAdding: .day, value: days, to: d.date) ?? d.date
            }
            if unit?.singleAtom == Std.workday { shifted(&a, backwards ? 1 : -1) } else { shifted(&b, backwards ? -1 : 1) }
        }
        let natural = try calc.add(.date(b), .date(a), sub: true)
        guard let unit, case .quantity(let difference) = natural else { return natural }
        if let counted = calc.spanned(difference, to: unit) { return .quantity(counted) }
        var converted = try calc.convert(difference, to: unit)
        converted.dates = difference.dates
        return .quantity(converted)
    }

    /// "9am to 5pm", "April 3 to June 12": the time from the left side to the date that follows.
    func parseRangeEnd(_ left: Value) throws -> Value? {
        guard case .date(var from) = left else { return nil }
        // A named date already shows its year on its own line.
        if from.loose == .year || from.loose == .weekday, (0..<pos).contains(where: { matchVariable(at: $0) != nil }) { from.loose = .no }
        let s = save()
        let to: DateValue
        do { to = try parseSpanEnd(after: &from) } catch is ParseFail { restore(s); return nil }
        return try span(from: from, to: to, in: nil, inclusive: takeInclusive())
    }

    /// "A is to B as C is to what", "A is to B as what is to D" ("is" already consumed).
    func parseProportion(_ left: Value) throws -> Value? {
        guard isWord(pos, "to") else { return nil }
        let s = save()
        take(.keyword)
        do {
            let b = try parseBitOr()
            guard isWord(pos, "as") else { restore(s); return nil }
            take(.keyword)
            if isWord(pos, "what"), isWord(pos + 1, "is"), isWord(pos + 2, "to") {
                take(3, .keyword)
                let d = try parseBitOr()
                return try calc.div(try calc.mul(left, d), b)
            }
            let c = try parseBitOr()
            // "10 is to 20 as 50 is to x"
            let isUnknown = isWord(pos + 2, "what") || (isWord(pos + 2, "x") && matchVariable(at: pos + 2) == nil)
            guard isWord(pos, "is"), isWord(pos + 1, "to"), isUnknown else { restore(s); return nil }
            take(3, .keyword)
            return try calc.div(try calc.mul(c, b), left)
        } catch is ParseFail {
            restore(s)
            return nil
        }
    }

    // MARK: Lines Abacus cannot work out

    /// "if 5 > 3 then 10 else 20".
    func rejectConditional() throws {
        guard isWord(0, "if"), matchVariable(at: 0) == nil,
              toks.contains(where: { $0.kind == .word && $0.lower == "then" }) else { return }
        throw EvalError("if … then isn't supported yet")
    }

    /// "$5000 at 6% for 10 years": the amount alone would be a misleading answer.
    func rejectInterest(after left: Value) throws {
        guard case .quantity = left, isWord(pos, "at"), pos + 3 < toks.count, toks[pos + 1].kind == .number,
              percentToken(at: pos + 2) > 0, let next = wordLower(pos + 2 + percentToken(at: pos + 2)),
              ["for", "over", "after", "compounded", "compounding"].contains(next) else { return }
        throw EvalError("Interest over time isn't supported yet")
    }

    /// "1 EUR in USD on 4 Jan 1999": only today's rates are known.
    func rejectDatedRate(_ converted: Value) throws {
        guard case .quantity(let q) = converted, q.unit.currencySplit != nil, isWord(pos, "on") else { return }
        let s = save()
        pos += 1
        let date = parseDate()
        restore(s)
        if let date, date.hasDate, !env.calendar.isDate(date.date, inSameDayAs: env.evaluationTime) {
            throw EvalError("Only today's exchange rates are available")
        }
    }

    /// "pow(2, 3)": a name glued to a bracket of sums is a function Abacus does not have. A bracket
    /// holding ordinary words, as in "Dinner(4 people)", is still prose.
    func rejectUnknownFunction() throws {
        let name = toks[pos]
        let open = pos + 1
        guard isSymbol(open, "("), !toks[open].spaceBefore, closers[open] > open + 1,
              name.text.allSatisfy(\.isLetter), matchUnitOrCurrency(at: pos) == nil else { return }
        var hasValue = false
        var i = open + 1
        while i < closers[open] {
            let t = toks[i]
            switch t.kind {
            case .number, .currency, .time, .date:
                hasValue = true
            case .word:
                if let m = matchVariable(at: i) {
                    hasValue = true
                    i += m.count - 1
                } else if let m = matchUnitOrCurrency(at: i) {
                    i += m.count - 1
                } else if Functions.table[t.lower] == nil, !["pi", "π", "tau", "τ", "e"].contains(t.lower) {
                    return
                }
            default:
                break
            }
            i += 1
        }
        if hasValue { throw EvalError("Unknown function \(name.text)") }
    }
}
