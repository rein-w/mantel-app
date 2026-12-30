// Values the engine computes with, and the arithmetic on them.
import Foundation
import AbacusData

struct Quantity: Sendable {
    var value: Double
    var unit: Unit = .none
    /// The two dates this length of time was measured between, while it is still exactly that
    /// span. Years and months are counted on the calendar from them (see `Calc.spanned`).
    var dates: DateSpan? = nil
    /// "1 month 3 days" as typed. Months differ in length, so a date moves by each part in turn.
    var parts: LengthParts? = nil
}

/// A class for the same reason as `DateSpan`.
final class LengthParts: Sendable {
    let list: [Quantity]
    init(_ list: [Quantity]) { self.list = list }
}

/// A class so that a quantity stays small: values are copied through every level of the parser,
/// and nested brackets have to fit on a small stack.
final class DateSpan: Sendable {
    let from: DateValue
    let to: DateValue

    init(from: DateValue, to: DateValue) { self.from = from; self.to = to }
}

struct DateValue: Sendable {
    var date: Date
    /// False for a bare time of day ("2:30 pm", "now").
    var hasDate: Bool
    var hasTime: Bool
    /// What was left open when the date was typed; the words around it may settle it.
    /// (Kept beside the flags, where it takes no extra room: see `DateSpan`.)
    var loose = Loose.no
    /// The zone the user named, if any; nil means the settings' zone.
    var zone: TimeZoneMatch?

    enum Loose: Sendable {
        case no
        /// "3 January": this year, unless "until" or "since" says otherwise.
        case year
        /// "Monday": the coming one, unless "since" says otherwise.
        case weekday
        /// "9am": some day at that time.
        case clock
        /// "today": the current date, which differs between places.
        case today
        /// The words name no real date ("29 Feb 2027"); see `broken`.
        case broken
    }

    init(date: Date, hasDate: Bool, hasTime: Bool, zone: TimeZoneMatch?, loose: Loose = .no) {
        self.date = date; self.hasDate = hasDate; self.hasTime = hasTime; self.zone = zone; self.loose = loose
    }

    /// Stands in for a date that cannot be right or was only half understood. The first use of it
    /// (`check`) reports the message; without one the line has no answer. The message travels in
    /// the unused zone label, so that a date does not grow.
    static func broken(_ message: String?) -> DateValue {
        DateValue(date: Date(timeIntervalSince1970: 0), hasDate: true, hasTime: false,
                  zone: message.flatMap { text in TimeZone(secondsFromGMT: 0).map { TimeZoneMatch(timeZone: $0, label: text) } },
                  loose: .broken)
    }

    func check() throws {
        guard loose == .broken else { return }
        if let message = zone?.label { throw EvalError(message) }
        throw ParseFail()
    }
}

enum Value: Sendable {
    case quantity(Quantity)
    /// 20% is stored as 20.
    case percent(Double)
    /// Kept by reference: the system types inside have no size known in advance, which would make
    /// copying any value, plain numbers included, several times slower.
    indirect case date(DateValue)

    static func number(_ x: Double) -> Value { .quantity(Quantity(value: x)) }

    /// Name used in error messages.
    var label: String {
        switch self {
        case .quantity(let q): return q.unit.label
        case .percent: return "%"
        case .date: return "a date"
        }
    }
}

/// How a number is written on its line ("in hex", "as sci").
enum NumberStyle: Sendable {
    case auto, decimal, hex, binary, octal, scientific

    static func keyword(_ word: String) -> NumberStyle? {
        switch word {
        case "hex", "hexadecimal": return .hex
        case "bin", "binary": return .binary
        case "oct", "octal": return .octal
        case "dec", "decimal": return .decimal
        case "sci", "scientific": return .scientific
        default: return nil
        }
    }
}

struct Calc {
    var ctx: UnitContext
    var timeZone: TimeZone

    func calendar(_ zone: TimeZoneMatch? = nil) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone?.timeZone ?? timeZone
        return cal
    }

    // MARK: Units

    /// A plain number adopts the target unit; otherwise the dimensions must match.
    func convert(_ q: Quantity, to unit: Unit) throws -> Quantity {
        if q.unit.isNone { return Quantity(value: q.value, unit: unit) }
        return Quantity(value: try ctx.convert(q.value, from: q.unit, to: unit), unit: unit)
    }

    /// Multiplies or divides two quantities. The unit they share cancels first (h/week × weeks → h),
    /// then units of the same kind (km/h × min → km). A rate typed with the same kind of unit above
    /// and below the line ("38 h/week", "0.65 USD/AUD") is never worked out against itself.
    func mulQ(_ a: Quantity, _ b: Quantity, invert: Bool) throws -> Quantity {
        if invert && b.value == 0 { throw EvalError("Can't divide by zero") }
        // "30:15 * $20" is an amount for every hour, not for every second.
        if (a.unit.singleAtom == Std.clock && !b.unit.isNone) || (b.unit.singleAtom == Std.clock && (invert || !a.unit.isNone)) {
            return try mulQ(inHours(a), inHours(b), invert: invert)
        }
        var value = invert ? a.value / b.value : a.value * b.value
        var left = a.unit.parts
        var right = b.unit.parts.map { UnitPart(atom: $0.atom, exp: invert ? -$0.exp : $0.exp) }

        /// True for "h/week" and time: the unit has that kind above and below the line.
        func isRatio(_ u: Unit, _ d: Dims) -> Bool {
            u.parts.contains { $0.exp > 0 && $0.atom.dims == d } && u.parts.contains { $0.exp < 0 && $0.atom.dims == d }
        }

        // 1. The very same unit on both sides.
        var shared: [Dims] = []
        for i in right.indices {
            guard let j = left.firstIndex(where: { $0.atom == right[i].atom }) else { continue }
            shared.append(right[i].atom.dims)
            left[j].exp += right[i].exp
            right[i].exp = 0
        }

        // An exchange rate that was typed only applies to its own two currencies: today's rate must
        // not be mixed in to make it fit another one.
        let typedRate = a.unit.isExchangeRate || b.unit.isExchangeRate
        if typedRate {
            let money = (left + right).filter { $0.atom.currencyCode != nil }
            let above = money.reduce(0) { $0 + max($1.exp, 0) }, below = money.reduce(0) { $0 - min($1.exp, 0) }
            if above > 1 || below > 1 {
                throw EvalError(invert ? "Can't divide \(a.unit.label) by \(b.unit.label)"
                                       : "Can't multiply \(a.unit.label) by \(b.unit.label)")
            }
        }

        // 2. Units of the same kind on opposite sides of the line.
        let dividesByOneUnit = invert && b.unit.singleAtom != nil
        for i in right.indices where right[i].exp != 0 {
            let p = right[i]
            if typedRate && p.atom.currencyCode != nil { continue }
            // "8 h/day × 5 days/week" is 40 h/week: once the days are gone, hours and weeks stay.
            // With no unit in common ("8 h/day × 2 weeks/month") the two nearest in size cancel.
            if isRatio(a.unit, p.atom.dims), isRatio(b.unit, p.atom.dims) {
                if shared.contains(p.atom.dims) { continue }
                shared.append(p.atom.dims)
                var best: (i: Int, j: Int, ratio: Double)?
                for k in right.indices where right[k].exp != 0 && right[k].atom.dims == p.atom.dims {
                    for j in left.indices where left[j].atom.dims == p.atom.dims && left[j].exp * right[k].exp < 0 {
                        let r = try ctx.ratio(right[k].atom, left[j].atom)
                        if best == nil || abs(log(r)) < abs(log(best!.ratio)) { best = (k, j, r) }
                    }
                }
                if let best {
                    value *= pow(best.ratio, Double(right[best.i].exp))
                    left[best.j].exp += right[best.i].exp
                    right[best.i].exp = 0
                }
                continue
            }
            // "40 h/week / 5 days" is 8 hours a week for each day, not hours divided by days.
            if dividesByOneUnit, a.unit.parts.contains(where: { $0.exp < 0 && $0.atom.dims == p.atom.dims }) { continue }
            if let j = left.firstIndex(where: { $0.exp != 0 && $0.atom.dims == p.atom.dims && ($0.exp > 0) != (p.exp > 0) }) {
                value *= pow(try ctx.ratio(p.atom, left[j].atom), Double(p.exp))
                left[j].exp += p.exp
                right[i].exp = 0
            } else if let j = left.firstIndex(where: { $0.exp != 0 && ($0.atom.dims.scaled($0.exp) + p.atom.dims.scaled(p.exp)).isNone }) {
                // g/m² × acres, Hz × s
                value *= try ctx.factor(Unit(parts: [p, left[j]]))
                left[j].exp = 0
                right[i].exp = 0
            }
        }

        // 3. Units of the same kind both above the line: 5 m × 3 ft is an area in m². Below the line
        // they stay as typed ("$/year·week").
        for i in right.indices where right[i].exp > 0 {
            guard let j = left.firstIndex(where: { $0.exp > 0 && $0.atom.dims == right[i].atom.dims }) else { continue }
            value *= pow(try ctx.ratio(right[i].atom, left[j].atom), Double(right[i].exp))
            left[j].exp += right[i].exp
            right[i].exp = 0
        }
        var unit = Unit(parts: (left + right).filter { $0.exp != 0 })

        // 4. Compound units that cancel as a whole: kg·m/s² ÷ N.
        func measures(_ u: Unit) -> Unit { Unit(parts: u.parts.filter { $0.atom.currencyCode == nil }) }
        let leftDims = measures(a.unit).dims, rightDims = measures(b.unit).dims
        if !leftDims.isNone, leftDims == rightDims.scaled(invert ? 1 : -1), !measures(unit).isNone {
            value *= try ctx.factor(measures(unit))
            unit = Unit(parts: unit.parts.filter { $0.atom.currencyCode != nil })
        }
        return try withWattHours(Quantity(value: value, unit: unit))
    }

    /// kW × h is kWh, kWh ÷ h is kW, and kWh ÷ kW is hours.
    private func withWattHours(_ q: Quantity) throws -> Quantity {
        var parts = q.unit.parts
        var value = q.value
        guard parts.count >= 2 else { return q }
        let time = Dims(time: 1)
        if let p = parts.firstIndex(where: { $0.exp == 1 && Std.watts.contains($0.atom) }),
           let t = parts.firstIndex(where: { $0.exp == 1 && $0.atom.dims == time && $0.atom != Std.workday }),
           let i = Std.watts.firstIndex(of: parts[p].atom) {
            value *= try ctx.ratio(parts[t].atom, Std.hour)
            parts[p].atom = Std.wattHours[i]
            parts.remove(at: t)
        } else if let e = parts.firstIndex(where: { $0.exp == 1 && Std.wattHours.contains($0.atom) }),
                  let i = Std.wattHours.firstIndex(of: parts[e].atom) {
            if let t = parts.firstIndex(where: { $0.exp == -1 && $0.atom == Std.hour }) {
                parts[e].atom = Std.watts[i]
                parts.remove(at: t)
            } else if let p = parts.firstIndex(where: { $0.exp == -1 && $0.atom.dims == Std.watt.dims }) {
                value *= Std.watts[i].factor / parts[p].atom.factor
                parts[e].atom = Std.hour
                parts.remove(at: p)
            }
        }
        return Quantity(value: value, unit: Unit(parts: parts))
    }

    static let moneyTimesMoney = "Can't multiply two amounts of money"

    // MARK: Arithmetic

    /// `sum` of two numbers, with the leftover of binary rounding removed. When they cancel to less
    /// than a millionth of a millionth of the larger one, the result is exactly 0. Otherwise, digits
    /// too small for the larger number to have held are dropped if a short decimal is left:
    /// 711.125 - 652.69 is 58.435, not 58.43499999999995, which would round to the wrong cent.
    static func settled(_ sum: Double, _ x: Double, _ y: Double) -> Double {
        let larger = max(abs(x), abs(y))
        if abs(sum) < 1e-12 * larger { return 0 }
        guard larger < 1e13, sum.isFinite, sum != sum.rounded() else { return sum }
        let places = 14 - Int(log10(larger).rounded(.down))
        let short = DecimalRounding.rounded(sum, places: places)
        // 2/3 has no short form, so it keeps every digit it has.
        return short == DecimalRounding.rounded(sum, places: places - 2) ? short : sum
    }

    /// A list added up without losing the small digits of a long column, then settled as above.
    static func sum(_ numbers: [Double]) -> Double {
        var total = 0.0, lost = 0.0, largest = 0.0
        for x in numbers {
            let next = total + x
            lost += abs(total) >= abs(x) ? (total - next) + x : (x - next) + total
            total = next
            largest = max(largest, abs(x), abs(next))
        }
        return total.isFinite && lost.isFinite ? settled(total + lost, largest, 0) : total
    }

    /// Longer spans in the units a calendar counts in: a fortnight is 14 days, a quarter 3 months,
    /// a decade 10 years.
    static func calendarSpan(_ q: Quantity) -> Quantity {
        guard let atom = q.unit.singleAtom else { return q }
        switch atom {
        case Std.fortnight: return Quantity(value: q.value * 14, unit: Unit(Std.day))
        case Std.quarter: return Quantity(value: q.value * 3, unit: Unit(Std.month))
        case Std.decade: return Quantity(value: q.value * 10, unit: Unit(Std.year))
        case Std.century: return Quantity(value: q.value * 100, unit: Unit(Std.year))
        case Std.millennium: return Quantity(value: q.value * 1000, unit: Unit(Std.year))
        default: return q
        }
    }

    func add(_ a: Value, _ b: Value, sub: Bool) throws -> Value {
        let sign = sub ? -1.0 : 1.0
        switch (a, b) {
        case (.quantity(let x), .quantity(let y)):
            func sum(_ other: Double) -> Double { Calc.settled(x.value + sign * other, x.value, other) }
            if x.unit.isNone { return .quantity(Quantity(value: sum(y.value), unit: y.unit)) }
            if y.unit.isNone || x.unit == y.unit {
                return .quantity(Quantity(value: sum(y.value), unit: x.unit))
            }
            guard x.unit.measuresSame(as: y.unit) else {
                throw EvalError(sub ? "Can't subtract \(y.unit.label) from \(x.unit.label)"
                                    : "Can't add \(x.unit.label) and \(y.unit.label)")
            }
            // "68 F - 20 C" could mean 32 °F or, as both are the same temperature, 0.
            if sub, x.unit.singleAtom?.offset != y.unit.singleAtom?.offset {
                throw EvalError("Write both temperatures in the same unit")
            }
            // "20 C + 9 F": a temperature in another unit is a change of that size (5 °C), not a reading.
            let converted = try ctx.convertDifference(y.value, from: y.unit, to: x.unit)
            return .quantity(Quantity(value: sum(converted), unit: x.unit))
        case (.quantity(let x), .percent(let p)):
            return .quantity(Quantity(value: x.value * (1 + sign * p / 100), unit: x.unit))
        case (.percent(let p), .percent(let q)):
            return .percent(Calc.settled(p + sign * q, p, q))
        case (.percent(let p), .quantity):
            return try add(.number(p / 100), b, sub: sub)
        // 3:45 + 4:10 + 0:20: a further clock time adds to the length of time so far.
        case (.quantity(let q), .date(let d)) where q.unit.singleAtom == Std.clock && isBareTime(d):
            return .quantity(Quantity(value: q.value + sign * secondsIntoDay(d), unit: q.unit))
        case (.date(let d), .quantity(let q)) where !sub && q.unit.singleAtom == Std.clock && isBareTime(d):
            return .quantity(Quantity(value: secondsIntoDay(d) + q.value, unit: q.unit))
        case (.date(let d), .quantity(let q)):
            return .date(try move(d, by: q, sign: sign))
        case (.quantity(let q), .date(let d)) where !sub:
            return .date(try move(d, by: q, sign: 1))
        case (.date(let d1), .date(let d2)) where sub:
            // "9am - 5pm": eight hours of work, or nine less seventeen?
            if d1.loose == .clock, d2.loose == .clock, isBareTime(d1), isBareTime(d2), d1.date < d2.date {
                throw EvalError("Write \"to\" for the time between, like 9am to 5pm")
            }
            return .quantity(try difference(d1, d2))
        // 1:30 + 0:45: two clock times add up to a length of time.
        case (.date(let d1), .date(let d2)) where isBareTime(d1) && isBareTime(d2):
            return .quantity(Quantity(value: secondsIntoDay(d1) + secondsIntoDay(d2), unit: Unit(Std.clock)))
        default:
            throw EvalError(sub ? "Can't subtract \(b.label) from \(a.label)" : "Can't add \(a.label) and \(b.label)")
        }
    }

    func mul(_ a: Value, _ b: Value) throws -> Value {
        switch (a, b) {
        case (.quantity(let x), .quantity(let y)):
            if x.unit.currencySplit != nil, y.unit.currencySplit != nil { throw EvalError(Calc.moneyTimesMoney) }
            return .quantity(try mulQ(x, y, invert: false))
        case (.quantity(let x), .percent(let p)), (.percent(let p), .quantity(let x)):
            return .quantity(Quantity(value: x.value * p / 100, unit: x.unit))
        case (.percent(let p), .percent(let q)):
            return .percent(p * q / 100)
        default:
            throw EvalError("Can't multiply \(a.label) and \(b.label)")
        }
    }

    func div(_ a: Value, _ b: Value) throws -> Value {
        switch (a, b) {
        case (.quantity(let x), .quantity(let y)):
            return .quantity(try mulQ(x, y, invert: true))
        case (.quantity(let x), .percent(let p)):
            if p == 0 { throw EvalError("Can't divide by zero") }
            return .quantity(Quantity(value: x.value / (p / 100), unit: x.unit))
        case (.percent(let p), .quantity(let y)):
            if y.value == 0 { throw EvalError("Can't divide by zero") }
            if y.unit.isNone { return .percent(p / y.value) }
            return .quantity(try mulQ(Quantity(value: p / 100), y, invert: true))
        case (.percent(let p), .percent(let q)):
            if q == 0 { throw EvalError("Can't divide by zero") }
            return .number(p / q)
        default:
            throw EvalError("Can't divide \(a.label) by \(b.label)")
        }
    }

    func mod(_ a: Value, _ b: Value) throws -> Value {
        guard case .quantity(let x) = a, case .quantity(let y) = b else {
            throw EvalError("Can't use mod with \(a.label) and \(b.label)")
        }
        var divisor = y.value
        if !x.unit.isNone && !y.unit.isNone { divisor = try ctx.convertDifference(y.value, from: y.unit, to: x.unit) }
        if divisor == 0 { throw EvalError("Can't divide by zero") }
        var rest = x.value.truncatingRemainder(dividingBy: divisor)
        // 1 mod 0.2 leaves 0.19999999999999996 in binary: a remainder that close to nothing or to the
        // whole divisor is 0. The rounding error of the divisor grows with how often it fits. Whole
        // numbers have no such error.
        if x.value != x.value.rounded() || divisor != divisor.rounded() {
            let slack = min(1e-6, max(1e-12, abs(x.value / divisor) * 4.5e-16)) * abs(divisor)
            if abs(rest) <= slack || abs(divisor) - abs(rest) <= slack { rest = 0 }
        }
        // The remainder has the sign of the divisor, as in a spreadsheet: -7 mod 3 is 2.
        if rest != 0, (rest < 0) != (divisor < 0) { rest += divisor }
        return .quantity(Quantity(value: rest, unit: x.unit.isNone ? y.unit : x.unit))
    }

    func power(_ a: Value, _ b: Value) throws -> Value {
        if case .quantity(let y) = b, !y.unit.isNone { throw EvalError("Can't raise to the power of \(y.unit.label)") }
        let e = scalar(b)
        switch a {
        case .quantity(let x):
            if x.unit.isNone { return .number(pow(x.value, e)) }
            if e > 1, x.unit.currencySplit != nil { throw EvalError(Calc.moneyTimesMoney) }
            let x = e == 1 ? x : inHours(x)
            if e == e.rounded(), abs(e) <= 12 {
                return .quantity(Quantity(value: pow(x.value, e), unit: x.unit.raised(Int(e))))
            }
            // (9 m²)^0.5 and (4 m²)^1.5: a root, then a whole power.
            for n in 2...6 where abs(e) <= 12 && abs(e * Double(n) - (e * Double(n)).rounded()) < 1e-12 {
                let r = try root(of: x, n)
                let k = (e * Double(n)).rounded()
                return .quantity(Quantity(value: pow(r.value, k), unit: r.unit.raised(Int(k))))
            }
            throw EvalError("Can't raise \(x.unit.label) to that power")
        case .percent(let p):
            return .number(pow(p / 100, e))
        case .date:
            throw EvalError("Can't raise a date to a power")
        }
    }

    /// The nth root of a quantity. The unit must have a root too: the square root of m² is m, and of
    /// ha (which is 10,000 m²) also m. There is no square root of a metre.
    func root(of q: Quantity, _ n: Int) throws -> Quantity {
        func rooted(_ x: Double) -> Double {
            if n == 2 { return x.squareRoot() }
            if n == 3 { return Foundation.cbrt(x) }
            return x < 0 && n % 2 != 0 ? -pow(-x, 1 / Double(n)) : pow(x, 1 / Double(n))
        }
        if q.value < 0, n % 2 == 0 {
            throw EvalError(n == 2 ? "Can't take the square root of a negative number" : "Can't take an even root of a negative number")
        }
        if q.unit.parts.allSatisfy({ $0.exp % n == 0 }) {
            return Quantity(value: rooted(q.value), unit: Unit(parts: q.unit.parts.map { UnitPart(atom: $0.atom, exp: $0.exp / n) }))
        }
        let d = q.unit.dims
        let base: [(atom: Atom, exp: Int)] = [
            (Std.kilogram, d.mass), (Std.metre, d.length), (Std.second, d.time), (Std.bit, d.data), (Std.radian, d.angle),
        ]
        guard !d.isNone, d.currency == 0, d.temperature == 0, base.allSatisfy({ $0.exp % n == 0 }) else {
            throw EvalError(n == 2 ? "Can't take the square root of \(q.unit.label)"
                            : n == 3 ? "Can't take the cube root of \(q.unit.label)" : "Can't take that root of \(q.unit.label)")
        }
        return Quantity(value: rooted(q.value * (try ctx.factor(q.unit))),
                        unit: Unit(parts: base.filter { $0.exp != 0 }.map { UnitPart(atom: $0.atom, exp: $0.exp / n) }))
    }

    func negate(_ a: Value) throws -> Value {
        switch a {
        case .quantity(let x): return .quantity(Quantity(value: -x.value, unit: x.unit))
        case .percent(let p): return .percent(-p)
        case .date: throw EvalError("Can't negate a date")
        }
    }

    func bitwise(_ op: String, _ a: Value, _ b: Value) throws -> Value {
        guard case .quantity(let x) = a, case .quantity(let y) = b, x.unit.isNone, y.unit.isNone,
              let l = Calc.integer(x.value), let r = Calc.integer(y.value) else {
            throw EvalError("\(op) needs whole numbers")
        }
        switch op {
        case "|": return .number(Double(l | r))
        case "&": return .number(Double(l & r))
        case "xor": return .number(Double(l ^ r))
        case "<<", ">>":
            if r < 0 { throw EvalError("Can't shift by a negative number") }
            if op == ">>" { return .number(r < 63 ? Double(l >> r) : l < 0 ? -1 : 0) }
            if l == 0 { return .number(0) }
            guard r < 63, (l << r) >> r == l else { throw EvalError("Result is too large") }
            return .number(Double(l << r))
        default: throw ParseFail()
        }
    }

    static func integer(_ x: Double) -> Int64? {
        guard x.isFinite, x == x.rounded(), abs(x) < 9.0e18 else { return nil }
        return Int64(x)
    }

    /// The bare number of a value: 20% counts as 0.2.
    func scalar(_ v: Value) -> Double {
        switch v {
        case .quantity(let q): return q.value
        case .percent(let p): return p / 100
        case .date(let d): return d.date.timeIntervalSince1970
        }
    }

    // MARK: Dates

    private func move(_ d: DateValue, by q: Quantity, sign: Double) throws -> DateValue {
        try (q.parts?.list ?? [q]).reduce(d) { try shift($0, by: Calc.calendarSpan($1), sign: sign) }
    }

    private func shift(_ d: DateValue, by q: Quantity, sign: Double) throws -> DateValue {
        try d.check()
        var out = d
        let cal = calendar(d.zone)
        let amount = q.value * sign
        var unit = q.unit
        if unit.isNone {
            guard d.hasDate else { throw EvalError("Say hours or minutes, like 9am + 2 hours") }
            unit = Unit(Std.day)
        }
        guard unit.dims == Dims(time: 1) else { throw EvalError("Can't add \(q.unit.label) to a date") }

        /// A whole number, allowing for rounding in "0.1 + 0.2" style sums.
        func whole(_ x: Double) throws -> Int? {
            guard abs(x) < 1e7 else { throw Calc.tooFar }
            let n = x.rounded()
            return abs(x - n) <= 1e-9 * max(1, abs(x)) ? Int(n) : nil
        }
        func moved(_ comps: DateComponents) throws -> DateValue {
            guard let date = cal.date(byAdding: comps, to: d.date), Calc.isReasonable(date) else { throw Calc.tooFar }
            out.date = date
            out.hasDate = true
            if out.loose == .clock || out.loose == .today { out.loose = .no }
            return out
        }

        if let atom = unit.singleAtom {
            if atom == Std.workday {
                guard let n = try whole(amount) else { throw EvalError("Use whole workdays") }
                out.date = Calc.addingWorkdays(n, to: d.date, cal)
                guard Calc.isReasonable(out.date) else { throw Calc.tooFar }
                out.hasDate = true
                if out.loose == .clock || out.loose == .today { out.loose = .no }
                return out
            }
            // Years, quarters and decades are whole numbers of months; they move along the calendar.
            if let perUnit = Calc.months(in: atom) {
                guard let n = try whole(amount * perUnit) else {
                    throw EvalError("Use whole months, or days, with a date")
                }
                return try moved(DateComponents(month: n))
            }
            if atom.factor >= Std.day.factor, let n = try whole(amount * atom.factor / Std.day.factor) {
                return try moved(DateComponents(day: n))
            }
        }
        let seconds = try ctx.convert(amount, from: unit, to: Unit(Std.second))
        out.date = d.date.addingTimeInterval(seconds)
        guard Calc.isReasonable(out.date) else { throw Calc.tooFar }
        if d.hasDate { out.hasTime = true }
        if out.loose == .today { out.loose = .no }
        return out
    }

    private static let tooFar = EvalError("That date is too far away")

    /// Years 1 to 9999: beyond them the year would be shown without its era or in five digits.
    private static func isReasonable(_ date: Date) -> Bool {
        (-62_135_769_600.0...253_402_300_800.0).contains(date.timeIntervalSince1970)
    }

    /// How many calendar months a unit is made of (a year is 12), or nil for days and shorter.
    static func months(in atom: Atom) -> Double? {
        guard atom.dims == Dims(time: 1), atom.factor >= Std.month.factor,
              atom.factor.truncatingRemainder(dividingBy: Std.month.factor) == 0 else { return nil }
        return atom.factor / Std.month.factor
    }

    /// A time of day with no date and no named zone ("1:30", "9am").
    private func isBareTime(_ d: DateValue) -> Bool { !d.hasDate && d.hasTime && d.zone == nil }

    /// "30:15" as 30.25 h, for anything other than adding up; other quantities stay as they are.
    func inHours(_ q: Quantity) -> Quantity {
        q.unit.singleAtom == Std.clock ? Quantity(value: q.value / 3600, unit: Unit(Std.hour)) : q
    }

    /// Clock times in a list read as lengths of time, so that the average of 1:30 and 2:30 is 2:00. A
    /// list that also holds something else is left as it is.
    func clockLengths(_ values: [Value]) -> [Value] {
        var lengths: [Value] = []
        for value in values {
            switch value {
            case .date(let d) where isBareTime(d): lengths.append(.quantity(Quantity(value: secondsIntoDay(d), unit: Unit(Std.clock))))
            case .quantity(let q) where q.unit.singleAtom == Std.clock: lengths.append(value)
            default: return values
            }
        }
        return lengths
    }

    private func secondsIntoDay(_ d: DateValue) -> Double {
        let c = calendar().dateComponents([.hour, .minute, .second], from: d.date)
        return Double((c.hour ?? 0) * 3600 + (c.minute ?? 0) * 60 + (c.second ?? 0))
    }

    private static func isWeekend(_ date: Date, _ cal: Calendar) -> Bool {
        let weekday = cal.component(.weekday, from: date)
        return weekday == 1 || weekday == 7
    }

    /// The date `n` working days away (Monday to Friday). From a weekend, counting starts at the
    /// working day behind you, so Saturday + 1 workday is Monday and Saturday - 1 workday is Friday.
    static func addingWorkdays(_ n: Int, to date: Date, _ cal: Calendar) -> Date {
        guard n != 0 else { return date }
        func moved(_ d: Date, _ days: Int) -> Date { cal.date(byAdding: .day, value: days, to: d) ?? d }
        let step = n > 0 ? 1 : -1
        var day = date
        while isWeekend(day, cal) { day = moved(day, -step) }
        day = moved(day, (n / 5) * 7)
        for _ in 0..<abs(n % 5) {
            day = moved(day, step)
            while isWeekend(day, cal) { day = moved(day, step) }
        }
        return day
    }

    /// Working days after `a`, up to and including `b`; negative when `b` is earlier.
    func workdays(from a: Date, to b: Date) -> Int {
        let cal = calendar()
        let start = cal.startOfDay(for: a), end = cal.startOfDay(for: b)
        if end < start { return -workdays(from: b, to: a) }
        let total = cal.dateComponents([.day], from: start, to: end).day ?? 0
        var count = (total / 7) * 5
        var day = cal.date(byAdding: .day, value: (total / 7) * 7, to: start) ?? start
        for _ in 0..<(total % 7) {
            day = cal.date(byAdding: .day, value: 1, to: day) ?? day
            if !Calc.isWeekend(day, cal) { count += 1 }
        }
        return count
    }

    /// Whole calendar months from `a` to `b`, plus the part of the month left over. The time of
    /// day only counts when `withTime` is true.
    func months(from a: Date, to b: Date, withTime: Bool = false) -> Double {
        let cal = calendar()
        let start = withTime ? a : cal.startOfDay(for: a), end = withTime ? b : cal.startOfDay(for: b)
        if end < start { return -months(from: b, to: a, withTime: withTime) }
        let whole = cal.dateComponents([.month], from: start, to: end).month ?? 0
        let anchor = cal.date(byAdding: .month, value: whole, to: start) ?? start
        let next = cal.date(byAdding: .month, value: whole + 1, to: start) ?? end
        // Counted in days when there is no time, so a daylight-saving change leaves no trace.
        func length(_ x: Date, _ y: Date) -> Double {
            withTime ? y.timeIntervalSince(x) : Double(cal.dateComponents([.day], from: x, to: y).day ?? 0)
        }
        let month = length(anchor, next)
        return Double(whole) + (month > 0 ? length(anchor, end) / month : 0)
    }

    /// A span between two dates in months, years or workdays, counted on the calendar. nil when the
    /// quantity is not such a span or the unit has a fixed length, so ordinary conversion applies.
    func spanned(_ q: Quantity, to unit: Unit) -> Quantity? {
        guard let dates = q.dates, let atom = unit.singleAtom else { return nil }
        let from = dates.from, to = dates.to
        if atom == Std.workday {
            return Quantity(value: Double(workdays(from: from.date, to: to.date)), unit: unit, dates: dates)
        }
        guard from.hasDate || to.hasDate, let perUnit = Calc.months(in: atom) else { return nil }
        let count = months(from: from.date, to: to.date, withTime: from.hasTime || to.hasTime)
        return Quantity(value: count / perUnit, unit: unit, dates: dates)
    }

    private func difference(_ a: DateValue, _ b: DateValue) throws -> Quantity {
        try a.check()
        try b.check()
        var out = Quantity(value: 0, unit: Unit(Std.day), dates: DateSpan(from: b, to: a))
        if !a.hasTime && !b.hasTime {
            let cal = calendar()
            let days = cal.dateComponents([.day], from: cal.startOfDay(for: b.date), to: cal.startOfDay(for: a.date)).day ?? 0
            out.value = Double(days)
            return out
        }
        let seconds = a.date.timeIntervalSince(b.date)
        let size = abs(seconds)
        let atom = size >= 86_400 ? Std.day : size >= 3600 ? Std.hour : size >= 60 || size == 0 ? Std.minute : Std.second
        out.value = seconds / atom.factor
        out.unit = Unit(atom)
        return out
    }
}

/// The figures a total, average, minimum or maximum is taken over.
///
/// The total takes the unit of the first value that has one, and the others are converted into it.
/// In a total of money, plain numbers count as that money, just as "$840 + 405" is $1,245: someone
/// who writes "Taxi 45" under "Flights $840" means 45 dollars. Beside any other unit a plain number
/// could mean anything, so it is refused, as are kinds of unit that do not go together and a
/// missing exchange rate. Nothing is ever left out in silence except percentages and dates on
/// lines of their own: those are not amounts. When every value is a percentage, so is the total.
struct Tally {
    /// How the figures are used, which decides the wording of a refusal and what may be left out.
    enum Purpose { case adding, comparing }

    var unit: Unit = .none
    var numbers: [Double] = []
    private var isPercent = false

    /// `listed` is true for the arguments of a function, where each value was put there on purpose
    /// and none may be left out. `dollar` is the currency that "$" stands for in messages.
    init(_ values: [Value], ctx: UnitContext, for purpose: Purpose, listed: Bool = false, dollar: String? = nil) throws {
        var quantities: [Quantity] = []
        var percents: [Double] = []
        for value in values {
            switch value {
            case .quantity(let q): quantities.append(q)
            case .percent(let p): percents.append(p)
            case .date: break
            }
        }
        guard quantities.allSatisfy({ $0.value.isFinite }), percents.allSatisfy(\.isFinite) else { throw EvalError("Result is too large") }
        let dates = values.count - quantities.count - percents.count

        func refusal(_ a: String, _ b: String) -> EvalError {
            EvalError(purpose == .adding ? "Can't add \(a) and \(b)" : "Can't compare \(a) with \(b)")
        }
        if listed, dates > 0, dates < values.count { throw refusal("a date", quantities.isEmpty ? "a percentage" : "a number") }
        if !percents.isEmpty, !quantities.isEmpty, listed || (purpose == .comparing && quantities.allSatisfy(\.unit.isNone)) {
            throw refusal("a percentage", "a number")
        }
        if quantities.isEmpty {
            if percents.count == values.count { numbers = percents; isPercent = true }
            return
        }

        func name(_ unit: Unit) -> String {
            if let code = unit.singleAtom?.currencyCode, code == dollar { return "$" }
            return unit.label
        }
        unit = quantities.first { !$0.unit.isNone }?.unit ?? .none
        if let other = quantities.first(where: { !$0.unit.isNone && $0.unit.dims != unit.dims })?.unit {
            throw EvalError(purpose == .adding ? "Can't add \(name(unit)) and \(name(other)) in one total"
                                               : "Can't compare \(name(unit)) with \(name(other))")
        }
        // "30:15" is a length of time and "12:30" a time of day: leaving either out would mislead.
        if dates > 0, unit.singleAtom == Std.clock { throw EvalError("Can't add times of day and lengths of time") }
        let isMoney = unit.dims == Dims(currency: 1)
        for q in quantities {
            if q.unit == unit {
                numbers.append(q.value)
            } else if q.unit.isNone {
                guard isMoney else {
                    throw EvalError(purpose == .adding ? "Can't add a plain number to \(name(unit))"
                                                       : "Can't compare a plain number with \(name(unit))")
                }
                numbers.append(q.value)
            } else {
                numbers.append(try ctx.convert(q.value, from: q.unit, to: unit))
            }
        }
    }

    var count: Int { numbers.count }
    var sum: Double { Calc.sum(numbers) }
    func quantity(_ x: Double) -> Value { isPercent ? .percent(x) : .quantity(Quantity(value: x, unit: unit)) }
}
