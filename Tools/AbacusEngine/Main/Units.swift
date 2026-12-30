// The dimensional unit system: atoms (single named units), units (products of atom powers)
// and the context needed to turn a unit into a factor (exchange rates, CSS em/ppi).
import Foundation
import AbacusData

/// A failure the user should see, e.g. "Can't add km and kg".
struct EvalError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// "Nothing calculable here": the line (or the speculative branch) is just text.
struct ParseFail: Error {}

/// Exponents of the base dimensions.
struct Dims: Hashable, Sendable {
    var length = 0, mass = 0, time = 0, temperature = 0, data = 0, angle = 0, currency = 0

    static let none = Dims()
    var isNone: Bool { self == Dims.none }

    static func + (a: Dims, b: Dims) -> Dims {
        Dims(length: a.length + b.length, mass: a.mass + b.mass, time: a.time + b.time,
             temperature: a.temperature + b.temperature, data: a.data + b.data,
             angle: a.angle + b.angle, currency: a.currency + b.currency)
    }

    func scaled(_ k: Int) -> Dims {
        Dims(length: length * k, mass: mass * k, time: time * k, temperature: temperature * k,
             data: data * k, angle: angle * k, currency: currency * k)
    }
}

enum AtomKind: Hashable, Sendable {
    /// `factor` is a constant.
    case fixed
    /// Factor comes from the exchange-rate table.
    case currency(String)
    /// CSS pixel: depends on `ppi`.
    case pixel
    /// CSS em: depends on `em` and `ppi`.
    case em
}

/// One named unit: "km", "h", "USD", or a user variable used as a unit.
struct Atom: Hashable, Sendable {
    let id: String
    let symbol: String
    /// Display form for values other than 1, for word-like units ("days").
    let plural: String?
    let dims: Dims
    /// Multiplier to the SI base of `dims` (ignored unless `kind == .fixed`).
    let factor: Double
    /// Added after scaling, for temperatures.
    let offset: Double
    let kind: AtomKind
    /// Set when the atom should be displayed as money.
    let currencyCode: String?

    init(_ id: String, _ symbol: String, _ dims: Dims, _ factor: Double, plural: String? = nil,
         offset: Double = 0, kind: AtomKind = .fixed, currencyCode: String? = nil) {
        self.id = id; self.symbol = symbol; self.dims = dims; self.factor = factor
        self.plural = plural; self.offset = offset; self.kind = kind; self.currencyCode = currencyCode
    }

    static func == (a: Atom, b: Atom) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    static func currency(_ code: String) -> Atom {
        let c = code.uppercased()
        return Atom("cur:" + c, c, Dims(currency: 1), 1, kind: .currency(c), currencyCode: c)
    }
}

struct UnitPart: Hashable, Sendable {
    var atom: Atom
    var exp: Int
}

/// A product of atom powers, e.g. km¹·h⁻¹. Empty means a plain number.
struct Unit: Hashable, Sendable {
    var parts: [UnitPart] = []

    static let none = Unit()

    init() {}
    init(parts: [UnitPart]) { self.parts = parts }
    init(_ atom: Atom, _ exp: Int = 1) { parts = [UnitPart(atom: atom, exp: exp)] }

    var isNone: Bool { parts.isEmpty }

    var dims: Dims {
        var d = Dims.none
        for p in parts { d = d + p.atom.dims.scaled(p.exp) }
        return d
    }

    /// The atom when the unit is exactly one atom to the power one.
    var singleAtom: Atom? { parts.count == 1 && parts[0].exp == 1 ? parts[0].atom : nil }

    /// Dimensions of the part above the line only: time for "h/week".
    private var topDims: Dims {
        parts.reduce(Dims.none) { $1.exp > 0 ? $0 + $1.atom.dims.scaled($1.exp) : $0 }
    }

    /// True when the two units measure the same thing, so one converts into the other. "h/week" and
    /// "km/m" both have no dimensions overall, but they are not the same kind of rate.
    func measuresSame(as other: Unit) -> Bool {
        dims == other.dims && (!dims.isNone || topDims == other.topDims)
    }

    /// A price of one currency in another, such as USD/EUR.
    var isExchangeRate: Bool {
        parts.contains { $0.exp > 0 && $0.atom.currencyCode != nil } && parts.contains { $0.exp < 0 && $0.atom.currencyCode != nil }
    }

    var isPureLength: Bool { singleAtom?.dims == Dims(length: 1) }

    func raised(_ n: Int) -> Unit {
        if n == 0 { return .none }
        return Unit(parts: parts.map { UnitPart(atom: $0.atom, exp: $0.exp * n) })
    }

    /// Structural product or quotient: identical atoms merge, nothing is converted.
    func combined(with other: Unit, invert: Bool) -> Unit {
        var out = parts
        for p in other.parts {
            let e = invert ? -p.exp : p.exp
            if let i = out.firstIndex(where: { $0.atom == p.atom }) { out[i].exp += e } else { out.append(UnitPart(atom: p.atom, exp: e)) }
        }
        out.removeAll { $0.exp == 0 }
        return Unit(parts: out)
    }

    /// Splits off a single currency atom (power one) from the rest, for money formatting.
    var currencySplit: (code: String, rest: Unit)? {
        let money = parts.filter { $0.atom.currencyCode != nil }
        guard money.count == 1, money[0].exp == 1, let code = money[0].atom.currencyCode else { return nil }
        return (code, Unit(parts: parts.filter { $0.atom.currencyCode == nil }))
    }

    private static func superscript(_ n: Int) -> String {
        switch n {
        case 1: return ""
        case 2: return "²"
        case 3: return "³"
        default: return "^\(n)"
        }
    }

    /// The unit as shown after a number: "km/h", "m²", "days".
    func text(plural: Bool = false) -> String {
        if parts.count == 2, parts[0].exp == 1, parts[1].exp == -1, parts[1].atom == Std.hour {
            if parts[0].atom == Std.mile { return "mph" }
            if parts[0].atom == Std.nauticalMile { return "kn" }
        }
        if parts.count == 2, parts[0].exp == 1, parts[1].exp == -1, parts[0].atom == Std.mile {
            if parts[1].atom == Std.gallon { return "mpg" }
            if parts[1].atom == Std.imperialGallon { return "mpg UK" }
        }
        if let a = singleAtom { return plural ? (a.plural ?? a.symbol) : a.symbol }
        let top = parts.filter { $0.exp > 0 }.map { $0.atom.symbol + Unit.superscript($0.exp) }.joined(separator: "·")
        let bottom = parts.filter { $0.exp < 0 }.map { $0.atom.symbol + Unit.superscript(-$0.exp) }.joined(separator: "·")
        return bottom.isEmpty ? top : top + "/" + bottom
    }

    /// Name used in error messages.
    var label: String { isNone ? "a number" : text() }
}

/// Everything needed to turn an atom into a conversion factor.
struct UnitContext: Sendable {
    var rates: RateTable
    /// One em in CSS pixels.
    var em: Double = 16
    /// Pixels per inch.
    var ppi: Double = 96

    func factor(_ atom: Atom) throws -> Double {
        switch atom.kind {
        case .fixed:
            return atom.factor
        case .currency(let code):
            guard let r = rates.rate(code), r > 0, r.isFinite else { throw EvalError("No exchange rate for \(code)") }
            return 1 / r
        case .pixel:
            return 0.0254 / ppi
        case .em:
            return em * 0.0254 / ppi
        }
    }

    func factor(_ unit: Unit) throws -> Double {
        var f = 1.0
        for p in unit.parts { f *= pow(try factor(p.atom), Double(p.exp)) }
        return f
    }

    static let workdayMessage = "Workdays only work with dates, like today + 10 workdays"

    /// How many of `b` make one `a`, for two atoms of the same dimension.
    func ratio(_ a: Atom, _ b: Atom) throws -> Double {
        if a == b { return 1 }
        // A workday is a day to count on a calendar, not a fixed length of time.
        if a == Std.workday || b == Std.workday { throw EvalError(UnitContext.workdayMessage) }
        return try factor(a) / factor(b)
    }

    /// Converts between units that measure the same thing, or between a unit and its reciprocal
    /// kind: pace and speed (min/km, km/h), or fuel use and fuel economy (L/100km, mpg).
    func convert(_ value: Double, from: Unit, to: Unit) throws -> Double {
        if from == to { return value }
        let same = from.measuresSame(as: to)
        guard same || (!from.dims.isNone && from.dims == to.dims.scaled(-1)) else {
            throw EvalError("Can't convert \(from.label) to \(to.label)")
        }
        try rejectWorkdays(from, to)
        guard same else {
            if value == 0 { throw EvalError("Can't convert 0 \(from.label) to \(to.label)") }
            return 1 / (value * (try factor(from)) * (try factor(to)))
        }
        if let a = from.singleAtom, let b = to.singleAtom, a.dims == Dims(temperature: 1) {
            return try convertTemperature(value, from: a, to: b)
        }
        return value * (try factor(from)) / (try factor(to))
    }

    /// Converts the size of a step rather than a reading: a rise of 9 °F is a rise of 5 °C.
    func convertDifference(_ value: Double, from: Unit, to: Unit) throws -> Double {
        if from == to { return value }
        guard from.measuresSame(as: to) else { throw EvalError("Can't convert \(from.label) to \(to.label)") }
        try rejectWorkdays(from, to)
        return value * (try factor(from)) / (try factor(to))
    }

    /// Workdays convert only into workdays ("$/workday" to "€/workday").
    private func rejectWorkdays(_ from: Unit, _ to: Unit) throws {
        func count(_ u: Unit) -> Int { abs(u.parts.first { $0.atom == Std.workday }?.exp ?? 0) }
        if count(from) != count(to) { throw EvalError(UnitContext.workdayMessage) }
    }

    private func convertTemperature(_ value: Double, from a: Atom, to b: Atom) throws -> Double {
        let kelvin = Calc.settled(value * a.factor + a.offset, value * a.factor, a.offset)
        if kelvin < -1e-9 {
            let shown = (value * 1e4).rounded() / 1e4
            let text = shown == shown.rounded() && abs(shown) < 1e15 ? String(Int64(shown)) : "\(shown)"
            throw EvalError("\(text) \(a.symbol) is below absolute zero")
        }
        return Calc.settled(kelvin - b.offset, kelvin, b.offset) / b.factor
    }
}

/// Atoms the engine refers to by name.
enum Std {
    static let metre = Atom("m", "m", Dims(length: 1), 1)
    static let kilometre = Atom("km", "km", Dims(length: 1), 1000)
    static let inch = Atom("inch", "in", Dims(length: 1), 0.0254)
    static let mile = Atom("mi", "mi", Dims(length: 1), 1609.344)
    static let nauticalMile = Atom("nmi", "nmi", Dims(length: 1), 1852)
    static let pixel = Atom("px", "px", Dims(length: 1), 0.0254 / 96, kind: .pixel)
    static let em = Atom("em", "em", Dims(length: 1), 16 * 0.0254 / 96, kind: .em)

    static let kilogram = Atom("kg", "kg", Dims(mass: 1), 1)

    static let second = Atom("s", "s", Dims(time: 1), 1)
    static let minute = Atom("min", "min", Dims(time: 1), 60)
    static let hour = Atom("h", "h", Dims(time: 1), 3600)
    static let day = Atom("day", "day", Dims(time: 1), 86_400, plural: "days")
    static let week = Atom("week", "week", Dims(time: 1), 604_800, plural: "weeks")
    // Not on a calendar, a year is 365 days and a month is a twelfth of that (365/12 = 30.4167 days),
    // so that 12 months make exactly 1 year. Dates do not use these: they move by whole calendar
    // months and years.
    static let month = Atom("month", "month", Dims(time: 1), 86_400 * 365.0 / 12.0, plural: "months")
    static let year = Atom("year", "year", Dims(time: 1), 86_400 * 365.0, plural: "years")
    /// A day that is not a Saturday or Sunday. Added to a date it skips weekends.
    static let workday = Atom("workday", "workday", Dims(time: 1), 86_400, plural: "workdays")
    /// A length of time shown as h:mm:ss: what adding two clock times gives. Counted in seconds.
    static let clock = Atom("h:m:s", "h:m:s", Dims(time: 1), 1)
    static let fortnight = Atom("fortnight", "fortnight", Dims(time: 1), 86_400 * 14, plural: "fortnights")
    /// Three months.
    static let quarter = Atom("quarter", "quarter", Dims(time: 1), 86_400 * 365.0 / 4.0, plural: "quarters")
    static let decade = Atom("decade", "decade", Dims(time: 1), 86_400 * 3650.0, plural: "decades")
    static let century = Atom("century", "century", Dims(time: 1), 86_400 * 36_500.0, plural: "centuries")
    static let millennium = Atom("millennium", "millennium", Dims(time: 1), 86_400 * 365_000.0, plural: "millennia")

    /// The US gallon, 231 cubic inches.
    static let gallon = Atom("gal", "gal", Dims(length: 3), 0.003785411784)
    /// 4.54609 L (UK Weights and Measures Act 1985).
    static let imperialGallon = Atom("imperial gal", "imperial gal", Dims(length: 3), 0.00454609)
    /// The "100km" of "L/100km".
    static let hundredKilometres = Atom("100km", "100km", Dims(length: 1), 100_000)

    static let joule = Atom("J", "J", Dims(length: 2, mass: 1, time: -2), 1)
    static let watt = Atom("W", "W", Dims(length: 2, mass: 1, time: -3), 1)
    /// Watts with the prefixes that have an hour form: kW and kWh.
    static let watts = [watt] + [("m", 1e-3), ("k", 1e3), ("M", 1e6), ("G", 1e9), ("T", 1e12)].map {
        Atom($0.0 + "W", $0.0 + "W", watt.dims, $0.1)
    }
    /// Watt-hours, in the same order as `watts`.
    static let wattHours = watts.map { Atom($0.id + "h", $0.symbol + "h", joule.dims, $0.factor * 3600) }

    static let radian = Atom("rad", "rad", Dims(angle: 1), 1)
    static let degree = Atom("deg", "°", Dims(angle: 1), Double.pi / 180)

    static let bit = Atom("bit", "bit", Dims(data: 1), 1, plural: "bits")
    static let byte = Atom("B", "B", Dims(data: 1), 8)
}
