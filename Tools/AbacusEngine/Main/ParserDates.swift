// Dates and times: date words, day/month phrases, literals, times of day and time zones.
// What may surround a date ("+ 1 month 3 days", "in London", "3 days ago") is in ParserDatePhrases.swift.
import Foundation
import AbacusData

/// Which way to look for a date whose year (or week) was not typed. Days are written yyyymmdd.
enum DateAim {
    /// This year, or the coming weekday.
    case plain
    /// The first one on or after this day: "until", and the end of a span.
    case onOrAfter(Int)
    /// The last one on or before this day: "since", and the start of a span.
    case onOrBefore(Int)
}

typealias DayNumbers = (year: Int, month: Int, day: Int)

extension Parser {
    /// Parses a date or time at the current position. A successful parse marks the line as
    /// depending on the clock; a failed one leaves no trace, so ordinary lines stay reusable.
    ///
    /// Words that name no real date come back as a value marked `broken`, which is thrown as soon
    /// as the value is used (`continueDate`, or any date arithmetic).
    func parseDate() -> DateValue? {
        guard mayStartDate() else { return nil }
        do {
            return try readDate()
        } catch let e as EvalError {
            env.doc.touched = true
            return .broken(e.message)
        } catch {
            env.doc.touched = true
            return .broken(nil)
        }
    }

    private static let startWords = Set(Words.weekdays.keys).union(Words.weekdayAbbreviations.keys).union(Words.months.keys)
        .union(Words.dateWords).union(relativeWords).union(["time", "date", "midday", "the", "day"])

    /// A quick look at the first words, so that ordinary words and numbers cost next to nothing
    /// (neither time nor stack: this runs at the deepest level of nested brackets).
    private func mayStartDate() -> Bool {
        guard let t = peek() else { return false }
        switch t.kind {
        case .date, .time:
            return true
        case .number:
            guard let next = wordLower(pos + 1) else { return gluedMonth(at: pos + 1) != nil }
            if Words.months[next] != nil || ["st", "nd", "rd", "th", "of", "am", "pm", "a", "p", "noon", "midday", "midnight"].contains(next) { return true }
            return matchUnit(at: pos + 1)?.unit.dims == Dims(time: 1)
        case .word:
            if Parser.startWords.contains(t.lower) { return true }
            // "New York time"
            return (1...max(env.zones.maxPhraseWords, 1)).contains { isWord(pos + $0, "time") }
        default:
            return false
        }
    }

    /// Returns nil, with the position restored, when there is no date here. Throws when there is
    /// one that cannot be right or cannot be read to its end.
    func readDate(_ aim: DateAim = .plain) throws -> DateValue? {
        let s = save()
        guard mayStartDate() else { return nil }
        if let d = try readRelativeDate() ?? readMoment() ?? readCalendarDate(aim) {
            env.doc.touched = true
            return d
        }
        restore(s)
        return nil
    }

    // MARK: Now

    /// "now", "time", "time in Sydney", "date in Tokyo", "PST time".
    private func readMoment() throws -> DateValue? {
        guard let w = wordLower(pos) else { return nil }
        let s = save()
        var zone: TimeZoneMatch?
        if w == "now" {
            take(.date)
        } else if w == "time" || w == "date" {
            if w == "date" || pos + 1 < toks.count {
                guard isWord(pos + 1, "in") else { return nil }
                // "time in 3 hours", "date in 2 weeks"
                take(.date)
                let s2 = save()
                take(.keyword)
                if let run = try readDurations() {
                    guard dateEnds(at: pos) else { restore(s); return nil }
                    let base = w == "date" ? todayValue() : nowValue()
                    return try moved(base, by: run, back: false)
                }
                // "Time in meetings 3 hours" is prose.
                if try readZone(at: pos) == nil,
                   toks[pos...].contains(where: { [.number, .currency, .time, .date].contains($0.kind) }) {
                    restore(s)
                    return nil
                }
                restore(s2)
                if w == "date" { return todayValue() }
            } else {
                take(.date)
            }
        } else if (1...max(env.zones.maxPhraseWords, 1)).contains(where: { isWord(pos + $0, "time") }),
                  let z = matchZone(at: pos), isWord(pos + z.count, "time") {
            // "PST time", "New York time"
            zone = z.match
            take(z.count + 1, .date)
        } else {
            return nil
        }
        if zone == nil, let z = try readZone(at: pos) {
            take(z.count, .date)
            zone = z.match
            if isWord(pos, "time") { take(.date) }
        }
        guard dateEnds(at: pos) else { restore(s); return nil }
        var d = nowValue()
        d.zone = zone
        return d
    }

    func nowValue() -> DateValue { DateValue(date: env.evaluationTime, hasDate: false, hasTime: true, zone: nil) }

    func todayValue() -> DateValue {
        DateValue(date: env.untrackedStartOfToday, hasDate: true, hasTime: false, zone: nil, loose: .today)
    }

    // MARK: A day, a time of day, or both

    private func readCalendarDate(_ aim: DateAim) throws -> DateValue? {
        let s = save()
        let wordLed = toks[pos].kind == .word
        var day = try readDay(aim)
        var clock: (Int, Int, Int)?
        var zone: TimeZoneMatch?
        // Inside brackets a comma may separate two values: max(9am, today).
        let commaJoins = depth <= 1

        if day != nil {
            let s2 = save()
            if isWord(pos, "at") || (commaJoins && isSymbol(pos, ",")) { take(.date) }
            clock = try readClock()
            if clock == nil { restore(s2) }
        } else {
            clock = try readClock()
            guard clock != nil else { restore(s); return nil }
        }
        // A zone named after the time: "2:30 pm PST", "9am Sydney".
        func readZoneHere() throws {
            guard zone == nil, clock != nil else { return }
            if let z = try readZone(at: pos) ?? readOffset(hasDate: day != nil) {
                take(z.count, .date)
                zone = z.match
                if isWord(pos, "time") { take(.date) }
            }
        }
        try readZoneHere()
        // The day may also come second: "9am tomorrow", "3pm Sydney on 1 Jul 2027".
        if day == nil {
            let s2 = save()
            if isWord(pos, "on") || (commaJoins && isSymbol(pos, ",")) { take(.date) }
            day = try readDay(aim)
            if day == nil { restore(s2) } else { try readZoneHere() }
        }
        if clock != nil { try rejectUnknownPlaceBeforeConversion() }

        // "Friday dinner $40" is prose: a date word must end the operand.
        if wordLed, day?.complete != true, !dateEnds(at: pos) { restore(s); return nil }

        let numbers = day?.numbers ?? (env.todayYMD.0, env.todayYMD.1, env.todayYMD.2)
        guard let date = moment(numbers, clock, zone) else { throw EvalError(notADate(numbers)) }
        return DateValue(date: date, hasDate: day != nil, hasTime: clock != nil, zone: zone,
                         loose: day?.loose ?? .clock)
    }

    /// The moment a wall clock in that place shows this day and time.
    func moment(_ day: DayNumbers, _ clock: (Int, Int, Int)?, _ zone: TimeZoneMatch?) -> Date? {
        calc.calendar(zone).date(from: DateComponents(year: day.year, month: day.month, day: day.day,
                                                      hour: clock?.0 ?? 0, minute: clock?.1 ?? 0, second: clock?.2 ?? 0))
    }

    /// True when a date may end here: nothing more, a symbol, an operator, or a word that joins dates.
    func dateEnds(at i: Int) -> Bool {
        atBoundary(i) || ["until", "till", "inclusive"].contains(wordLower(i) ?? "")
    }

    // MARK: Days

    struct Day {
        var numbers: DayNumbers
        var loose = DateValue.Loose.no
        /// True when the year was typed, so words may follow it.
        var complete = false
    }

    static func dayKey(_ d: DayNumbers) -> Int { d.year * 10_000 + d.month * 100 + d.day }

    func dayNumbers(_ date: Date, _ zone: TimeZoneMatch? = nil) -> DayNumbers {
        let c = calc.calendar(zone).dateComponents([.year, .month, .day], from: date)
        return (c.year ?? 2000, c.month ?? 1, c.day ?? 1)
    }

    /// True when the calendar has this day: it reads back as it was written.
    func isRealDay(_ d: DayNumbers) -> Bool {
        guard (1...9999).contains(d.year), (1...12).contains(d.month), (1...31).contains(d.day),
              let date = moment(d, (12, 0, 0), nil) else { return false }
        return dayNumbers(date) == d
    }

    private static let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    private func written(_ d: DayNumbers) -> String {
        (1...12).contains(d.month) ? "\(d.day) \(Parser.monthNames[d.month - 1]) \(d.year)" : "\(d.year)-\(d.month)-\(d.day)"
    }

    private func notADate(_ d: DayNumbers) -> String { written(d) + " isn't a date" }

    /// The year meant by two digits: from 80 years back to 19 years ahead.
    func fullYear(_ twoDigits: Int) -> Int {
        let earliest = env.todayYMD.0 - 80
        return earliest + ((twoDigits - earliest) % 100 + 100) % 100
    }

    private func dayFromToday(_ comps: DateComponents) -> DayNumbers? {
        env.calendar.date(byAdding: comps, to: env.untrackedStartOfToday).map { dayNumbers($0) }
    }

    /// The weekday `target` counted from `key`: 0 = that day or later, 1 = strictly later,
    /// -1 = strictly earlier, -2 = that day or earlier.
    private func weekday(_ target: Int, from start: Date, _ direction: Int) -> DayNumbers? {
        let current = env.calendar.component(.weekday, from: start)
        var delta: Int
        if direction >= 0 {
            delta = (target - current + 7) % 7
            if delta == 0 && direction == 1 { delta = 7 }
        } else {
            delta = -((current - target + 7) % 7)
            if delta == 0 && direction == -1 { delta = -7 }
        }
        return env.calendar.date(byAdding: .day, value: delta, to: start).map { dayNumbers($0) }
    }

    private func weekday(_ target: Int, _ aim: DateAim) -> DayNumbers? {
        func start(_ key: Int) -> Date { moment((key / 10_000, key / 100 % 100, key % 100), nil, nil) ?? env.untrackedStartOfToday }
        switch aim {
        case .plain: return weekday(target, from: env.untrackedStartOfToday, 0)
        case .onOrAfter(let key): return weekday(target, from: start(key), 0)
        case .onOrBefore(let key): return weekday(target, from: start(key), -2)
        }
    }

    /// The year for a day and month typed without one.
    func year(month: Int, day: Int, _ aim: DateAim) -> Int {
        switch aim {
        case .plain:
            return env.todayYMD.0
        case .onOrAfter(let key):
            // 29 February can be up to eight years away.
            return (key / 10_000...key / 10_000 + 8).first {
                isRealDay(($0, month, day)) && Parser.dayKey(($0, month, day)) >= key
            } ?? key / 10_000
        case .onOrBefore(let key):
            return (key / 10_000 - 8...key / 10_000).last {
                isRealDay(($0, month, day)) && Parser.dayKey(($0, month, day)) <= key
            } ?? key / 10_000
        }
    }

    /// A day on its own: "8 Jan 2027", "2027-01-08", "Friday", "Fri, 1 Jan 2027", "next week",
    /// "day after tomorrow", "March 2027". Returns nil, with the position restored, when there is none.
    func readDay(_ aim: DateAim) throws -> Day? {
        guard let t = peek() else { return nil }
        let s = save()
        if let typed = try readTypedDay() { return try settled(typed, aim, weekday: nil) }
        guard t.kind == .word else { return nil }
        let w = t.lower

        func offset(_ comps: DateComponents, words: Int, _ loose: DateValue.Loose = .no) -> Day? {
            guard let numbers = dayFromToday(comps) else { return nil }
            take(words, .date)
            return Day(numbers: numbers, loose: loose)
        }
        let the = w == "the" ? 1 : 0
        if isWord(pos + the, "day"), isWord(pos + the + 1, "after"), isWord(pos + the + 2, "tomorrow") {
            return offset(DateComponents(day: 2), words: the + 3)
        }
        if isWord(pos + the, "day"), isWord(pos + the + 1, "before"), isWord(pos + the + 2, "yesterday") {
            return offset(DateComponents(day: -2), words: the + 3)
        }
        switch w {
        case "today": return offset(DateComponents(day: 0), words: 1, .today)
        case "tomorrow": return offset(DateComponents(day: 1), words: 1)
        case "yesterday": return offset(DateComponents(day: -1), words: 1)
        case "next", "last", "this":
            guard let n = wordLower(pos + 1) else { return nil }
            let direction = w == "next" ? 1 : w == "last" ? -1 : 0
            if let target = Words.weekdays[n] ?? Words.weekdayAbbreviations[n] {
                guard let numbers = weekday(target, from: env.untrackedStartOfToday, direction) else { return nil }
                take(2, .date)
                return Day(numbers: numbers)
            }
            switch n {
            case "week": return offset(DateComponents(day: 7 * direction), words: 2)
            case "month": return offset(DateComponents(month: direction), words: 2)
            case "year": return offset(DateComponents(year: direction), words: 2)
            default: return nil
            }
        default:
            break
        }

        // "Friday, 1 Jan 2027": the weekday is a label for the date after it.
        if let target = Words.weekdays[w] ?? Words.weekdayAbbreviations[w] {
            take(.date)
            let s2 = save()
            if isSymbol(pos, ","), depth <= 1 { take(.date) }
            if isWord(pos, "the") { take(.date) }
            if let typed = try readTypedDay() { return try settled(typed, aim, weekday: target) }
            restore(s2)
            guard Words.weekdays[w] != nil, let numbers = weekday(target, aim) else { restore(s); return nil }
            return Day(numbers: numbers, loose: .weekday)
        }
        return try readMonthAlone()
    }

    /// A day as typed; the year is nil when it was left out.
    private struct TypedDay {
        var year: Int?
        let month: Int
        let day: Int
        let source: String
    }

    /// Fills in the year, and checks the day exists and falls on the weekday written with it.
    private func settled(_ typed: TypedDay, _ aim: DateAim, weekday target: Int?) throws -> Day {
        guard (1...12).contains(typed.month) else { throw EvalError(typed.source + " isn't a date") }
        func weekdayOf(_ year: Int) -> Int? {
            let numbers = (year, typed.month, typed.day)
            guard isRealDay(numbers), let date = moment(numbers, nil, nil) else { return nil }
            return env.calendar.component(.weekday, from: date)
        }
        var year = typed.year ?? year(month: typed.month, day: typed.day, aim)
        // "Friday 1 January": the weekday tells which year is meant.
        if typed.year == nil, let target, weekdayOf(year) != target,
           let match = [year + 1, year - 1].first(where: { weekdayOf($0) == target }) { year = match }
        let numbers = (year, typed.month, typed.day)
        guard isRealDay(numbers) else { throw EvalError(notADate(numbers)) }
        if let target, let actual = weekdayOf(year), actual != target {
            let name = Words.weekdays.first { $0.value == actual }?.key.capitalized ?? ""
            throw EvalError("\(written(numbers)) is a \(name)")
        }
        return Day(numbers: numbers, loose: typed.year == nil && target == nil ? .year : .no, complete: typed.year != nil)
    }

    private func isDayNumber(_ n: Token) -> Bool {
        n.kind == .number && n.isInt && n.digitCount <= 2 && (1...31).contains(Int(n.value))
    }

    /// The month of "-Mar" or "/Mar", glued on both sides, with the sign at token `i`.
    func gluedMonth(at i: Int) -> Int? {
        guard isSymbol(i, "-") || isSymbol(i, "/"), !toks[i].spaceBefore,
              let w = wordLower(i + 1), !toks[i + 1].spaceBefore else { return nil }
        return Words.months[w]
    }

    /// "8 Jan 2027", "8th of March", "January 8, 2027", "3-Mar-2027", "8/1/2027".
    private func readTypedDay() throws -> TypedDay? {
        guard let t = peek() else { return nil }
        var end = pos
        let month: Int, day: Int
        var year: Int?
        switch t.kind {
        case .date:
            take(.date)
            let written = t.lower.hasSuffix("t") ? String(t.text.dropLast()) : t.text
            return TypedDay(year: t.digitCount == 2 ? fullYear(t.a) : t.a, month: t.b, day: t.c, source: written)
        case .number:
            guard isDayNumber(t) else { return nil }
            day = Int(t.value)
            if let glued = gluedMonth(at: pos + 1) {
                // "3-Mar-2027"
                month = glued
                end = pos + 3
                if isSymbol(end, toks[pos + 1].text), !toks[end].spaceBefore, end + 1 < toks.count, toks[end + 1].kind == .number {
                    let n = toks[end + 1]
                    guard !n.spaceBefore, n.isInt, n.digitCount == 4 || n.digitCount == 2, n.value >= 1 else { throw ParseFail() }
                    year = n.digitCount == 2 ? fullYear(Int(n.value)) : Int(n.value)
                    end += 2
                }
            } else {
                var i = pos + 1
                if isOrdinalSuffix(at: i, for: t.value) { i += 1 }
                if isWord(i, "of") { i += 1 }
                guard let w = wordLower(i), let m = Words.months[w], matchVariable(at: i) == nil else { return nil }
                month = m
                end = i + 1
            }
        case .word:
            // "January 8, 2027": a month name needs a day number next to it
            guard let m = Words.months[t.lower], let n = peek(1), isDayNumber(n), clockLength(at: pos + 1) == nil else { return nil }
            // "May 27 2:30", "Feb 10": a day; "Mar 5 km" is not a date.
            if matchUnitOrCurrency(at: pos + 2) != nil, matchVariable(at: pos + 2) == nil { return nil }
            month = m
            day = Int(n.value)
            end = pos + 2
            if isOrdinalSuffix(at: end, for: n.value) { end += 1 }
        default:
            return nil
        }
        if year == nil, let found = try yearTyped(at: end) { year = found.year; end = found.end }
        let words = toks[pos..<end].map(\.text).joined(separator: " ")
        for k in pos..<end { mark(k, .date) }
        pos = end
        return TypedDay(year: year, month: month, day: day, source: words)
    }

    /// An optional comma and a year of four or two digits after a day and month. Any other number
    /// there is neither a year nor a time, and must not be dropped or multiplied in.
    private func yearTyped(at i: Int) throws -> (year: Int, end: Int)? {
        let comma = isSymbol(i, ",")
        let j = comma ? i + 1 : i
        guard j < toks.count, toks[j].kind == .number, clockLength(at: j) == nil else { return nil }
        let n = toks[j]
        let hasUnit = isSymbol(j + 1, "%") || (matchVariable(at: j + 1) == nil && matchUnitOrCurrency(at: j + 1) != nil)
        if n.isInt, n.digitCount == 4, n.value >= 1, !hasUnit { return (Int(n.value), j + 1) }
        // Inside brackets a comma may separate two values: max(5 Jan, 27).
        if comma, depth > 1 { return nil }
        if n.isInt, n.digitCount == 2, !hasUnit, !comma || atBoundary(j + 1) { return (fullYear(Int(n.value)), j + 1) }
        throw ParseFail()
    }

    /// "March 2027" is the first of that month. After other words the number may be an amount
    /// ("Rent for March 2000"), so then there is no answer.
    private func readMonthAlone() throws -> Day? {
        guard let t = peek(), let month = Words.months[t.lower], matchVariable(at: pos) == nil else { return nil }
        let end = isSymbol(pos + 1, "-") && !toks[pos + 1].spaceBefore ? pos + 2 : pos + 1
        guard end < toks.count, toks[end].kind == .number, toks[end].isInt, toks[end].digitCount == 4,
              (1900...2199).contains(Int(toks[end].value)) else { return nil }
        let year = Int(toks[end].value)
        guard dateEnds(at: end + 1) else {
            // "may 2000 people come"
            if t.text == "may" { return nil }
            throw ParseFail()
        }
        let joins: Set<String> = ["until", "till", "since", "between", "from", "before", "after", "of", "on", "by", "at", "left", "is", "the"]
        if pos > 0, let before = wordLower(pos - 1), !joins.contains(before), !Words.operators.contains(before),
           matchVariable(at: pos - 1) == nil { throw ParseFail() }
        take(end + 1 - pos, .date)
        return Day(numbers: (year, month, 1), complete: true)
    }

    // MARK: Times of day

    /// "am", "pm", "a.m." at token `i`: the hours to add and how many tokens it takes.
    private func meridiem(at i: Int) -> (hours: Int, count: Int)? {
        guard let w = wordLower(i) else { return nil }
        if w == "am" { return (0, 1) }
        if w == "pm" { return (12, 1) }
        guard w == "a" || w == "p", isSymbol(i + 1, "."), !toks[i + 1].spaceBefore,
              isWord(i + 2, "m"), !toks[i + 2].spaceBefore else { return nil }
        let dot = isSymbol(i + 3, ".") && !toks[i + 3].spaceBefore
        return (w == "a" ? 0 : 12, dot ? 4 : 3)
    }

    /// How many tokens a time of day at `i` takes, or nil when there is none: a number is only a
    /// time with "am" or "pm", or in "12 noon".
    private func clockLength(at i: Int) -> Int? {
        guard i < toks.count else { return nil }
        let t = toks[i]
        switch t.kind {
        case .time:
            return 1 + (meridiem(at: i + 1)?.count ?? 0)
        case .number:
            if t.isInt, t.value == 12, isWord(i + 1, "noon") || isWord(i + 1, "midday") || isWord(i + 1, "midnight") { return 2 }
            guard let m = meridiem(at: i + 1), t.isInt ? t.digitCount <= 2 : t.text.contains(".") && t.value < 100 else { return nil }
            // "Room 14 am I" is prose; "13pm" and "13 pm" are mistyped times.
            if toks[i + 1].spaceBefore, m.hours == 0, t.value > 12 { return nil }
            return 1 + m.count
        case .word:
            return ["noon", "midday", "midnight"].contains(t.lower) ? 1 : nil
        default:
            return nil
        }
    }

    /// "2:30 pm", "14:30", "5pm", "5.30pm", "12 noon".
    func readClock() throws -> (Int, Int, Int)? {
        guard let length = clockLength(at: pos), matchVariable(at: pos) == nil else { return nil }
        let t = toks[pos]
        let last = wordLower(pos + length - 1) ?? ""
        if last == "noon" || last == "midday" { take(length, .date); return (12, 0, 0) }
        if last == "midnight" { take(length, .date); return (0, 0, 0) }

        let m = meridiem(at: pos + 1)
        func fail() -> EvalError { EvalError("\(t.text)\(m?.hours == 12 ? "pm" : "am") isn't a time") }
        var hour = t.a, minute = t.b, second = max(t.c, 0)
        if t.kind == .number {
            hour = Int(t.value); minute = 0; second = 0
            if !t.isInt {
                // "5.30pm"
                let parts = t.text.split(separator: ".", omittingEmptySubsequences: false)
                guard parts.count == 2, parts[1].count == 2, let minutes = Int(parts[1]), minutes < 60 else { throw fail() }
                minute = minutes
            }
        }
        if let m {
            // "0:30am" is written now and then; "13pm" is a mistake.
            guard (1...12).contains(hour) || (hour == 0 && m.hours == 0 && t.kind == .time) else { throw fail() }
            hour = hour % 12 + m.hours
        }
        take(length, .date)
        return (hour, minute, second)
    }

    // MARK: Places

    /// The place or zone at token `i`, unless the word is a variable.
    func readZone(at i: Int) throws -> (match: TimeZoneMatch, count: Int)? {
        guard i < toks.count, matchVariable(at: i) == nil else { return nil }
        // "15:00Z"
        if toks[i].text == "Z", !toks[i].spaceBefore, i > 0, toks[i - 1].kind == .time,
           let utc = env.zones.lookup(phrase: "UTC") { return (utc, 1) }
        guard let z = matchZone(at: i) else { return nil }
        // "UTC+25": the number belongs to the zone, and there is no such zone.
        if z.count == 1, ["utc", "gmt"].contains(toks[i].lower), let n = offsetNumber(at: i + 1) {
            throw EvalError("\(toks[i].text)\(toks[i + 1].text)\(n.text) isn't a time zone")
        }
        return z
    }

    /// The number glued to a sign at token `i`, when it is an offset and not an amount of time to
    /// add ("now in UTC +2 hours").
    private func offsetNumber(at i: Int) -> Token? {
        guard i + 1 < toks.count, toks[i].kind == .symbol, ["+", "-", "−"].contains(toks[i].text), !toks[i + 1].spaceBefore,
              toks[i + 1].kind == .number || (toks[i + 1].kind == .time && toks[i + 1].c < 0) else { return nil }
        // "UTC-9am" and "9am UTC-5pm" are spans.
        if meridiem(at: i + 2) != nil { return nil }
        if toks[i + 1].kind == .number, matchUnit(at: i + 2) != nil { return nil }
        return toks[i + 1]
    }

    /// "utc+2", "utc +10", "gmt-3:30", "utc+5.5", "utc+0530" at token `i`.
    func matchOffset(at i: Int) -> (match: TimeZoneMatch, count: Int)? {
        guard ["utc", "gmt"].contains(wordLower(i) ?? ""), let zone = offsetZone(toks[i].text, signAt: i + 1) else { return nil }
        return (zone, 3)
    }

    private func offsetZone(_ prefix: String, signAt i: Int) -> TimeZoneMatch? {
        guard let n = offsetNumber(at: i) else { return nil }
        var digits = n.text
        if n.kind == .number, !n.isInt {
            // "5.5" hours, "5.75" hours
            let minutes = n.value * 60
            guard n.value < 15, minutes == minutes.rounded() else { return nil }
            digits = "\(Int(minutes) / 60):" + String(format: "%02d", Int(minutes) % 60)
        }
        return env.zones.lookup(phrase: prefix + toks[i].text + digits)
    }

    /// A bare offset after a time: "2027-03-04T14:30+10:00", "9am +10:00". `+ 0:45` after a time is
    /// a sum, and "9:00-10:00" a span, so those are left alone.
    private func readOffset(hasDate: Bool) -> (match: TimeZoneMatch, count: Int)? {
        guard pos > 0, let sign = peek(), let n = offsetNumber(at: pos) else { return nil }
        let twoDigitHours = n.text.prefix { $0 != ":" }.count == 2
        guard twoDigitHours || (n.isInt && n.digitCount == 4) else { return nil }
        let joined = pos > 1 && toks[pos - 2].kind == .date && toks[pos - 2].lower.hasSuffix("t")
        if n.kind == .number {
            guard joined else { return nil }
        } else if !joined {
            let plus = sign.text == "+"
            if !sign.spaceBefore, !(plus && hasDate) { return nil }
            // "15:00 +10:00" on its own may be a sum of two clock times.
            let afterMeridiem = wordLower(pos - 1) == "am" || wordLower(pos - 1) == "pm"
            let converted = ["in", "to", "into"].contains(wordLower(pos + 2) ?? "") && matchZone(at: pos + 3) != nil
            guard hasDate || afterMeridiem || converted else { return nil }
        }
        return offsetZone("UTC", signAt: pos).map { ($0, 2) }
    }

    /// "in +10:00"
    func bareOffset(at i: Int) -> (match: TimeZoneMatch, count: Int)? {
        guard let n = offsetNumber(at: i), n.kind == .time else { return nil }
        return offsetZone("UTC", signAt: i).map { ($0, 2) }
    }

    /// The capitalised words at `i` that could be a place's name: "Atlantis", "Port-au-Prince".
    func capitalisedName(at i: Int) -> (text: String, count: Int)? {
        func isName(_ k: Int) -> Bool {
            guard k < toks.count, toks[k].kind == .word, let first = toks[k].text.first, first.isUppercase else { return false }
            let w = toks[k].lower
            return Words.months[w] == nil && Words.weekdays[w] == nil && Words.weekdayAbbreviations[w] == nil
                && !Words.operators.contains(w) && !Words.dateWords.contains(w) && w != "time" && matchVariable(at: k) == nil
        }
        guard isName(i), !["the", "a", "an", "my", "our"].contains(toks[i].lower), matchUnitOrCurrency(at: i) == nil else { return nil }
        var text = toks[i].text
        var j = i + 1
        while j < toks.count {
            if isName(j) {
                text += " " + toks[j].text
                j += 1
            } else if toks[j].kind == .symbol, ["-", "'", "’"].contains(toks[j].text), !toks[j].spaceBefore,
                      j + 1 < toks.count, toks[j + 1].kind == .word, !toks[j + 1].spaceBefore {
                text += toks[j].text + toks[j + 1].text
                j += 2
            } else {
                break
            }
        }
        return (text, j - i)
    }

    /// "3pm Atlantis in Sydney": dropping the unknown place would convert the wrong time.
    private func rejectUnknownPlaceBeforeConversion() throws {
        func converts(_ i: Int) -> Bool { ["in", "to", "into"].contains(wordLower(i) ?? "") && matchZone(at: i + 1) != nil }
        if let name = capitalisedName(at: pos), converts(pos + name.count) {
            throw EvalError("Don't know the place '\(name.text)'")
        }
        // "3pm meeting in Sydney" may mean a meeting there at three o'clock their time.
        for count in 1...3 where converts(pos + count) {
            let between = toks[pos..<pos + count]
            if between.allSatisfy({ $0.kind == .word && !Words.operators.contains($0.lower) }) { throw ParseFail() }
        }
    }
}
