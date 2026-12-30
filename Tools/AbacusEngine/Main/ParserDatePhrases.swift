// What may surround a date: lengths of time to add ("+ 1 month 3 days"), "3 days ago", places and
// "unix" after "in", clock spans written with a dash, and counts such as "days in February 2028".
import Foundation
import AbacusData

extension Parser {
    // MARK: Lengths of time

    private static let numberWords: [String: Double] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
        "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
    ]

    /// "3 weeks", "a week", "half an hour" at token `i`.
    private func durationPart(at i: Int) -> (part: Quantity, amountCount: Int, unitCount: Int)? {
        guard i < toks.count, matchVariable(at: i) == nil else { return nil }
        let amount: Double
        var count = 1
        if toks[i].kind == .number {
            amount = toks[i].value
        } else if isWord(i, "half"), isWord(i + 1, "a") || isWord(i + 1, "an") {
            amount = 0.5
            count = 2
        } else if let w = wordLower(i), let n = Parser.numberWords[w] {
            amount = n
        } else {
            return nil
        }
        guard matchVariable(at: i + count) == nil, let m = matchUnit(at: i + count),
              m.unit.singleAtom?.dims == Dims(time: 1) else { return nil }
        return (Quantity(value: amount, unit: m.unit), count, m.count)
    }

    /// A run of lengths of time, each kept in its own unit: "1 year, 2 months and 3 days". nil, with
    /// the position unchanged, when there is none.
    func readDurations() throws -> [Quantity]? {
        var parts: [Quantity] = []
        while true {
            var i = pos
            if !parts.isEmpty {
                if isSymbol(i, ",") { i += 1 }
                if isWord(i, "and") { i += 1 }
            }
            guard let next = durationPart(at: i) else {
                // "8h30": the minutes have no unit of their own.
                if !parts.isEmpty, let t = peek(), t.kind == .number {
                    let start = save()
                    take(.number)
                    if let unit = impliedUnit(ofNumberAt: pos - 1) { parts.append(Quantity(value: t.value, unit: unit)) } else { restore(start) }
                }
                break
            }
            // "2 days 3 days" is two amounts, not one.
            if parts.contains(where: { $0.unit == next.part.unit }) { throw ParseFail() }
            take(i - pos, .op)
            take(next.amountCount, .number)
            take(next.unitCount, .unit)
            parts.append(next.part)
        }
        return parts.isEmpty ? nil : parts
    }

    /// Adds the parts one after another, the largest unit first: "+ 1 month 3 days" is
    /// "+ 1 month + 3 days", on the calendar.
    func moved(_ d: DateValue, by parts: [Quantity], back: Bool) throws -> DateValue {
        var value = Value.date(d)
        for part in parts.sorted(by: { ($0.unit.singleAtom?.factor ?? 0) > ($1.unit.singleAtom?.factor ?? 0) }) {
            value = try calc.add(value, .quantity(part), sub: back)
        }
        guard case .date(let out) = value else { throw ParseFail() }
        return out
    }

    // MARK: Dates told from another date

    static let relativeWords = Set(numberWords.keys).union(["half", "in"])

    /// "3 days ago", "a week from today", "2 weeks after 3 March 2027", "in 3 days",
    /// "1 month 3 days + 1 Jan 2027". nil, with the position restored, when this is not one.
    func readRelativeDate() throws -> DateValue? {
        let s = save()
        // "in 3 days" only starts a line: "Cooked in 20 min" is a length of time.
        let leadingIn = pos == 0 && isWord(0, "in")
        guard durationPart(at: leadingIn ? 1 : pos) != nil else { return nil }
        if leadingIn { take(.keyword) }
        guard let parts = try? readDurations() else { restore(s); return nil }
        // Whole days count from today; hours and minutes from this moment.
        let wholeDays = parts.allSatisfy { ($0.unit.singleAtom?.factor ?? 0) >= Std.day.factor }
        let base = wholeDays ? todayValue() : nowValue()

        if leadingIn {
            if isWord(pos, "time") { take(.keyword) }
            guard dateEnds(at: pos) else { restore(s); return nil }
            return try moved(base, by: parts, back: false)
        }
        guard let link = peek() else { restore(s); return nil }
        switch link.kind == .word || link.kind == .symbol ? link.lower : "" {
        case "ago":
            take(.keyword)
            return try moved(base, by: parts, back: true)
        case "from", "after", "before":
            take(.keyword)
            if isWord(pos, "now"), dateEnds(at: pos + 1) {
                take(.date)
                return try moved(base, by: parts, back: link.lower == "before")
            }
            let start: DateValue
            if let m = matchVariable(at: pos) {
                guard case .date(let d) = m.value else { break }
                take(m.count, .variable)
                start = d
            } else if let d = try readDate() {
                start = d
            } else {
                break
            }
            // "3 days from Monday to Friday" is something else.
            if link.lower == "from", ["to", "until", "till"].contains(wordLower(pos) ?? "") { throw ParseFail() }
            return try moved(start, by: parts, back: link.lower == "before")
        case "+", "plus":
            take(.op)
            if let start = try readDate() { return try moved(start, by: parts, back: false) }
        default:
            break
        }
        restore(s)
        return nil
    }

    // MARK: After a date

    private static let minusSigns: Set<String> = ["-", "−", "–", "—", "minus"]
    private static let multipliers: Set<String> = ["*", "×", "·", "/", "÷", "^", "**", "%", "x", "times", "multiplied", "divided", "per"]

    /// What may directly follow a date: "+ 1 month 3 days", "- a week", or a dash that makes a span
    /// ("9am-5pm", "3 Apr – 12 Jun"). nil, with the position restored, leaves it to the ordinary
    /// operators. Also reports a date that turned out not to exist.
    func continueDate(_ d: DateValue, minLevel: Int) throws -> Value? {
        try afterDate(d, minLevel: minLevel)
    }

    /// The same for `parseBinary`, changing the value in place; false when nothing was read. It
    /// takes any value so that the caller, which is on the stack once per bracket, stays small.
    func continueDate(_ value: inout Value, _ minLevel: Int) throws -> Bool {
        guard case .date(let d) = value, let next = try afterDate(d, minLevel: minLevel) else { return false }
        value = next
        return true
    }

    private func afterDate(_ d: DateValue, minLevel: Int) throws -> Value? {
        try d.check()
        guard minLevel <= 4 else { return nil }
        let s = save()
        if let span = try dashSpan(d) { return span }
        if peek()?.isLongDash != true { skipNoise() }
        guard let sign = peek(), matchVariable(at: pos) == nil,
              ["+", "plus"].contains(sign.lower) || Parser.minusSigns.contains(sign.lower) else { restore(s); return nil }
        let back = Parser.minusSigns.contains(sign.lower)
        take(.op)

        let bracket = isSymbol(pos, "(") ? closers[pos] : nil
        if bracket != nil { take(.op) }
        if let parts = try readDurations(), bracket == nil || pos == bracket {
            if bracket != nil { take(.op) }
            if let next = peek() {
                // "+ 2 weeks * 3": the ordinary operators bind tighter than "+".
                if Parser.multipliers.contains(next.lower) {
                    guard parts.count == 1 else { throw ParseFail() }
                    restore(s)
                    return nil
                }
                // "+ 1h 30m": a second amount that is not a length of time.
                if [.number, .time, .date, .currency].contains(next.kind) { throw ParseFail() }
            }
            return .date(try moved(d, by: parts, back: back))
        }
        if bracket == nil, matchVariable(at: pos) == nil, let next = peek() {
            // "+ 2 sprints", "+ two": the bare number would count as days.
            let isNumberWord = next.kind == .word && Parser.numberWords[next.lower] != nil
            var afterNumber = false
            if next.kind == .number, let word = wordLower(pos + 1), matchVariable(at: pos + 1) == nil,
               scaleFactor(at: pos + 1) == nil, matchUnitOrCurrency(at: pos + 1) == nil,
               !isOrdinalSuffix(at: pos + 1, for: next.value), Words.months[word] == nil,
               !["am", "pm", "a", "p", "x", "until", "till", "percent", "noon", "midnight", "midday", "of"].contains(word) {
                afterNumber = !Words.operators.contains(word)
            }
            if isNumberWord || afterNumber { throw ParseFail() }
            // "1 Jan 2027 9am - 5pm": a span on that day, or a difference with today?
            if back, d.hasDate, d.hasTime, let other = try readDate(), !other.hasDate, other.loose == .clock { throw ParseFail() }
        }
        restore(s)
        return nil
    }

    /// "9am-5pm" glued, or any two dates or times with a longer dash.
    private func dashSpan(_ d: DateValue) throws -> Value? {
        guard let dash = peek(), dash.kind == .symbol, pos + 1 < toks.count else { return nil }
        let long = dash.isLongDash
        let glued = !long && dash.text == "-" && !dash.spaceBefore && !toks[pos + 1].spaceBefore
        guard long || glued, durationPart(at: pos + 1) == nil else { return nil }
        let s = save()
        let isClock = d.hasTime && (d.loose == .clock || d.hasDate)
        take(.op)
        if glued {
            guard isClock, let other = try readDate(), !other.hasDate, other.loose == .clock else { restore(s); return nil }
            // "17:00-9:00" may be a sum or a night shift; with am or pm it is a span.
            let spelled = toks[..<pos].contains { $0.kind == .word && ["am", "pm", "noon", "midnight", "midday", "m"].contains($0.lower) }
            if !spelled, !d.hasDate, other.date < d.date { throw ParseFail() }
        } else if try readDate() == nil {
            throw ParseFail()
        }
        restore(s)
        take(.keyword) // not a minus: see rejectRanges
        guard let span = try parseRangeEnd(.date(d)) else { throw ParseFail() }
        return span
    }

    // MARK: Conversions of dates

    /// What follows "in", "to" or "as" after a date ("in London", "in unix"), or "date" after a
    /// number of seconds. nil, with the position restored, when it is none of these.
    func parseDateTarget(_ left: Value) throws -> Value? {
        guard let t = peek(), matchVariable(at: pos) == nil else { return nil }
        guard case .date(let d) = left else {
            // "1700000000 as date": seconds since 1970. Small numbers ("500 to date") are something else.
            guard t.kind == .word, t.lower == "date", case .quantity(let q) = left, q.unit.isNone,
                  (1e8...253_402_300_799).contains(q.value) else { return nil }
            take(.keyword)
            return .date(DateValue(date: Date(timeIntervalSince1970: q.value), hasDate: true, hasTime: true, zone: nil))
        }
        try d.check()
        if t.kind == .word, t.lower == "unix" {
            take(.keyword)
            if isWord(pos, "time") || isWord(pos, "timestamp") { take(.keyword) }
            return .number(d.date.timeIntervalSince1970.rounded(.down))
        }
        let link = wordLower(pos - 1) ?? ""
        let name = capitalisedName(at: pos)
        guard let z = try readZone(at: pos) ?? bareOffset(at: pos) else {
            guard link == "in" || link == "into" || (d.zone != nil && name != nil) else { return nil }
            if let name { throw try unknownPlace(name.text, end: pos + name.count) }
            // "time in atlantis": nothing but a place can follow.
            if pos >= 2, ["time", "now", "date", "today"].contains(wordLower(pos - 2) ?? ""), t.kind == .word {
                throw try unknownPlace(toks[pos...].prefix { $0.kind == .word }.map(\.text).joined(separator: " "), end: pos)
            }
            return nil
        }
        // "in London Ontario": the known place is only the start of the name.
        if let name, name.count > z.count { throw try unknownPlace(name.text, end: pos + name.count) }
        take(z.count, .date)
        if isWord(pos, "time") { take(.date) }

        var out = d
        if d.hasTime {
            // "3pm Sydney in London on 1 Jul 2027": the day belongs to the time being converted.
            if !d.hasDate, d.loose == .clock {
                let s = save()
                if isWord(pos, "on") { take(.date) }
                if let day = try readDay(.plain) {
                    try setDay(&out, day.numbers)
                    out.hasDate = true
                    out.loose = day.loose
                } else {
                    restore(s)
                }
            }
            out.zone = z.match
            return .date(out)
        }
        // The current date in another place; any other date is the same day everywhere.
        guard d.loose == .today else {
            try rejectLeftoverValues(from: pos)
            throw EvalError("Add a time to convert a date between places")
        }
        guard let there = moment(dayNumbers(env.now, z.match), nil, nil) else { throw ParseFail() }
        out.date = there
        out.loose = .no
        return .date(out)
    }

    /// In a sentence with amounts still to come, a message about a place would be a false alarm.
    private func rejectLeftoverValues(from i: Int) throws {
        if toks[min(i, toks.count)...].contains(where: { $0.kind == .number || $0.kind == .currency }) { throw ParseFail() }
    }

    private func unknownPlace(_ name: String, end: Int) throws -> EvalError {
        try rejectLeftoverValues(from: end)
        return EvalError("Don't know the place '\(name)'")
    }

    // MARK: Counting

    /// "how many days in 6 weeks", "days in February 2028", "days left in 2026".
    /// Only at the start of a line or after "how many", so prose is left alone.
    func parseCount() throws -> Value? {
        let asked = pos == 2 && isWord(0, "how") && isWord(1, "many")
        guard pos == 0 || asked, matchVariable(at: pos) == nil, let m = matchUnitOrCurrency(at: pos) else { return nil }
        let s = save()
        // Other units: see parseUnitsInAmount.
        guard let atom = m.unit.singleAtom, atom.dims == Dims(time: 1) else { return nil }
        var i = pos + m.count
        if isWord(i, "are") { i += 1 }
        if isWord(i, "there") { i += 1 }
        let left = isWord(i, "left") || isWord(i, "remaining")
        if left { i += 1 }
        let hasIn = isWord(i, "in")
        guard hasIn || (left && isWord(i, "this")) else { return nil }
        for k in pos..<pos + m.count { mark(k, .unit) }
        for k in pos + m.count..<(hasIn ? i + 1 : i) { mark(k, .keyword) }
        pos = hasIn ? i + 1 : i

        if let period = try readPeriod() {
            return .quantity(try count(atom, m.unit, in: period, left: left))
        }
        if left { return .date(.broken(nil)) }

        // A quantity: "6 weeks", "a year", "2 inches".
        let amount: Quantity
        if let parts = try readDurations() {
            var total = parts[0]
            for part in parts.dropFirst() {
                guard case .quantity(let sum) = try calc.add(.quantity(total), .quantity(part), sub: false) else { throw ParseFail() }
                total = sum
            }
            amount = total
        } else if let t = peek(), t.kind == .number || t.kind == .currency, case .quantity(let q) = try parseFactor(), !q.unit.isNone {
            amount = q
        } else {
            // "days in 28": 28 what?
            let start = hasIn ? i + 1 : i
            let bare = start < toks.count && toks[start].kind == .number
            restore(s)
            return asked || bare ? .date(.broken(nil)) : nil
        }
        guard amount.unit.dims == m.unit.dims else {
            restore(s)
            if asked { throw EvalError("Can't convert \(amount.unit.label) to \(m.unit.label)") }
            return nil
        }
        if atom == Std.workday, amount.unit.singleAtom != Std.workday {
            // Five in every whole week; other lengths depend on where they start.
            guard let factor = amount.unit.singleAtom?.factor, Calc.months(in: amount.unit.singleAtom ?? Std.day) == nil,
                  (amount.value * factor / Std.week.factor).truncatingRemainder(dividingBy: 1) == 0 else {
                throw EvalError("Workdays only work with dates, like today + 10 workdays")
            }
            return .quantity(Quantity(value: amount.value * factor / Std.week.factor * 5, unit: m.unit))
        }
        return .quantity(try calc.convert(amount, to: m.unit))
    }

    /// A calendar month or year: its first day, and the first day after it.
    private typealias Period = (start: Date, end: Date)

    /// "2028", "February 2028", "Feb", "this month", "next year", "the year 2028".
    private func readPeriod() throws -> Period? {
        let s = save()
        let today = env.todayYMD
        var year = today.0, month: Int?
        if isWord(pos, "the") { take(.keyword) }
        if isWord(pos, "year") || (isWord(pos, "month") && isWord(pos + 1, "of")) { take(isWord(pos, "year") ? 1 : 2, .keyword) }

        func yearNumber(_ i: Int) -> Int? {
            guard i < toks.count, toks[i].kind == .number, toks[i].isInt, toks[i].digitCount == 4, toks[i].value >= 1,
                  matchVariable(at: i + 1) != nil || matchUnitOrCurrency(at: i + 1) == nil else { return nil }
            return Int(toks[i].value)
        }
        if let w = wordLower(pos), ["this", "next", "last"].contains(w), isWord(pos + 1, "year") || isWord(pos + 1, "month") {
            let step = w == "next" ? 1 : w == "last" ? -1 : 0
            if isWord(pos + 1, "year") {
                year += step
            } else {
                let index = today.0 * 12 + today.1 - 1 + step
                year = index / 12
                month = index % 12 + 1
            }
            take(2, .date)
        } else if let w = wordLower(pos), let named = Words.months[w], matchVariable(at: pos) == nil {
            month = named
            take(.date)
            if let typed = yearNumber(pos) {
                year = typed
                take(.date)
            }
        } else if let typed = yearNumber(pos) {
            year = typed
            take(.date)
        } else {
            restore(s)
            return nil
        }
        // "days in March 5" is not a month.
        if let next = peek(), next.kind != .symbol, !atBoundary(pos) { throw EvalError("Write a month and year, like February 2028") }
        guard let start = moment((year, month ?? 1, 1), nil, nil),
              let end = env.calendar.date(byAdding: month == nil ? DateComponents(year: 1) : DateComponents(month: 1), to: start) else {
            throw ParseFail()
        }
        return (start, end)
    }

    /// How many of a unit a month or year has; with `left`, from today to its last day.
    private func count(_ atom: Atom, _ unit: Unit, in period: Period, left: Bool) throws -> Quantity {
        let cal = env.calendar
        func before(_ date: Date) -> Date { cal.date(byAdding: .day, value: -1, to: date) ?? date }
        // Counted from the day before the first to the last day, as spans leave out their first day.
        var from = before(period.start)
        let to = before(period.end)
        if left {
            let today = env.startOfToday
            guard today >= period.start, today < period.end else { throw EvalError("That isn't the current month or year") }
            from = today
        }
        let span = try calc.add(.date(DateValue(date: to, hasDate: true, hasTime: false, zone: nil)),
                                .date(DateValue(date: from, hasDate: true, hasTime: false, zone: nil)), sub: true)
        guard case .quantity(var days) = span else { throw ParseFail() }
        if atom == Std.workday { return calc.spanned(days, to: unit) ?? days }
        if let perUnit = Calc.months(in: atom) {
            // A whole period is counted from its own first day, so February is one month.
            let months = left ? calc.months(from: from, to: to) : calc.months(from: period.start, to: period.end)
            return Quantity(value: months / perUnit, unit: unit)
        }
        days.dates = nil
        return try calc.convert(days, to: unit)
    }
}
