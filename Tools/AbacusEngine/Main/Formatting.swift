// Turns values into the strings shown in the results column.
import Foundation
import os
import AbacusData

extension Std {
    /// The same unit as `em` (one id, one size), labelled the way it was asked for.
    static let rem = Atom("em", "rem", Dims(length: 1), 16 * 0.0254 / 96, kind: .em)
}

struct ValueFormatter {
    let settings: EngineSettings
    let now: Date
    let currencies: CurrencyCatalog

    // MARK: Numbers

    static func scientific(_ x: Double, decimals: Int) -> String {
        DecimalNumber(x).scientificText(decimals: decimals)
    }

    /// A number with grouping: at most `maxDecimals` decimals (trimmed), or exactly `fixedDecimals`.
    ///
    /// Whole numbers are written in full as far as a double holds them exactly. A number too small
    /// for `maxDecimals` keeps three significant digits rather than shrinking to one or none.
    func number(_ x: Double, maxDecimals: Int, fixedDecimals: Int? = nil) -> String {
        if x.isNaN { return "NaN" }
        if x.isInfinite { return x < 0 ? "-∞" : "∞" }
        if abs(x) >= 1e15, abs(x) > DecimalNumber.exactLimit || x != x.rounded() {
            return ValueFormatter.scientific(x, decimals: max(2, fixedDecimals ?? maxDecimals))
        }
        let exact = DecimalNumber(x)
        if let fixedDecimals { return ValueFormatter.fixed(exact, fixedDecimals) }
        // With few decimal places the setting wins (7/3 at 0 places is 2), unless it would show 0.
        if !exact.isZero, exact.leadingPower < min(1 - maxDecimals, -1) || exact.rounded(toPlaces: maxDecimals).isZero {
            return ValueFormatter.significant(exact, 3, scientificDecimals: maxDecimals)
        }
        return exact.rounded(toPlaces: maxDecimals).text(grouped: true)
    }

    /// Exactly `places` decimals, or fewer when the number is not known that far.
    private static func fixed(_ exact: DecimalNumber, _ places: Int) -> String {
        exact.rounded(toPlaces: places).text(minPlaces: min(places, max(0, exact.knownPlaces ?? places)), grouped: true)
    }

    /// `count` significant digits, in scientific form when the zeros in front would be too many.
    private static func significant(_ exact: DecimalNumber, _ count: Int, minPlaces: Int = 0, scientificDecimals: Int = 2) -> String {
        if exact.leadingPower < -18 { return exact.scientificText(decimals: max(2, scientificDecimals)) }
        return exact.rounded(toSignificant: count).text(minPlaces: minPlaces, grouped: true)
    }

    private func styled(_ x: Double, style: NumberStyle, maxDecimals: Int, fixedDecimals: Int?) -> String {
        switch style {
        case .auto, .decimal:
            return number(x, maxDecimals: maxDecimals, fixedDecimals: fixedDecimals)
        case .scientific:
            return ValueFormatter.scientific(x, decimals: fixedDecimals ?? maxDecimals)
        case .hex, .binary, .octal:
            guard let n = ValueFormatter.wholeSize(x) else { return number(x, maxDecimals: maxDecimals) }
            let radix = style == .hex ? 16 : style == .binary ? 2 : 8
            let prefix = style == .hex ? "0x" : style == .binary ? "0b" : "0o"
            return (x < 0 && n != 0 ? "-" : "") + prefix + String(n, radix: radix, uppercase: true)
        }
    }

    /// The size of a whole number that fits in 64 bits, else nil.
    private static func wholeSize(_ x: Double) -> UInt64? {
        UInt64(exactly: abs(DecimalRounding.cleaned(x)))
    }

    /// Hex, binary and octal can only write whole numbers; anything else is said, not rounded.
    static func check(_ value: Value, canBeShownAs style: NumberStyle) throws {
        let name: String
        switch style {
        case .hex: name = "hex"
        case .binary: name = "binary"
        case .octal: name = "octal"
        case .auto, .decimal, .scientific: return
        }
        let x: Double
        switch value {
        case .quantity(let q): x = q.value
        case .percent(let p): x = p
        case .date: return
        }
        guard x.isFinite, wholeSize(x) == nil else { return }
        let clean = DecimalRounding.cleaned(x)
        throw EvalError(clean == clean.rounded() ? "That number is too large to show in \(name)"
                                                 : "Only whole numbers can be shown in \(name)")
    }

    // MARK: Values

    func display(_ value: Value, style: NumberStyle = .auto, fixedDecimals: Int? = nil) -> String {
        switch value {
        case .percent(let p):
            return styled(p, style: style, maxDecimals: settings.precision, fixedDecimals: fixedDecimals) + "%"
        case .date(let d):
            return display(d)
        case .quantity(let q):
            if q.unit.isNone {
                return styled(q.value, style: style, maxDecimals: settings.precision, fixedDecimals: fixedDecimals)
            }
            if q.unit.singleAtom == Std.clock, let text = ValueFormatter.clock(q.value) { return text }
            if let money = q.unit.currencySplit {
                return displayMoney(q.value, code: money.code, rest: money.rest, style: style, fixedDecimals: fixedDecimals)
            }
            let text = styled(q.value, style: style, maxDecimals: settings.precision, fixedDecimals: fixedDecimals)
            let unit = q.unit.text(plural: !ValueFormatter.readsAsOne(text) && abs(q.value) != 1)
            let glued = unit == "°" || unit.hasPrefix("/") || unit == "″" || unit == "′"
            return text + (glued ? "" : " ") + unit
        }
    }

    /// True for "1", "-1" and "1.00": the unit after it is singular.
    private static func readsAsOne(_ text: String) -> Bool {
        let body = text.hasPrefix("-") ? text.dropFirst() : Substring(text)
        guard body.hasPrefix("1") else { return false }
        return body.count == 1 || (body.hasPrefix("1.") && body.dropFirst(2).allSatisfy { $0 == "0" })
    }

    /// An amount in its currency's usual decimals, with more digits where those would hide it:
    /// less than the smallest coin ("$0.003"), or a price per unit ("$1.899/L").
    private func moneyText(_ magnitude: Double, decimals: Int, isRate: Bool) -> String {
        guard magnitude.isFinite, magnitude < 1e15 else {
            return number(magnitude, maxDecimals: decimals, fixedDecimals: decimals)
        }
        let exact = DecimalNumber(magnitude)
        if !exact.isZero {
            // Below one, or when four digits hold the whole price; $6.6667/h is still $6.67/h.
            if isRate, 3 - exact.leadingPower > decimals, exact.leadingPower < 0 || exact.digits < 10_000 {
                return ValueFormatter.significant(exact, 4, minPlaces: decimals)
            }
            // Exactly half a coin is an ordinary half and rounds up.
            let isHalf = exact.digits == 5 && exact.exponent == -(decimals + 1)
            if exact.leadingPower < -decimals, !isHalf {
                return ValueFormatter.significant(exact, 2, minPlaces: decimals)
            }
        }
        return ValueFormatter.fixed(exact, decimals)
    }

    private func displayMoney(_ x: Double, code: String, rest: Unit, style: NumberStyle, fixedDecimals: Int?) -> String {
        let info = currencies.info(code: code)
        let decimals = info?.decimals ?? 2
        let magnitude = abs(x)
        var text: String
        if style != .auto && style != .decimal {
            text = styled(magnitude, style: style, maxDecimals: settings.precision, fixedDecimals: fixedDecimals)
        } else if let fixedDecimals {
            text = number(magnitude, maxDecimals: fixedDecimals, fixedDecimals: fixedDecimals)
        } else if info?.isCrypto == true {
            text = number(magnitude, maxDecimals: decimals)
        } else {
            text = moneyText(magnitude, decimals: decimals, isRate: rest.parts.contains { $0.exp < 0 })
        }
        let negative = x < 0 && text.contains(where: { $0 >= "1" && $0 <= "9" })
        let sign = negative ? "-" : ""
        if code == settings.defaultDollarCurrency.uppercased() && currencies.dollarCurrencyCodes.contains(code) {
            text = sign + "$" + text
        } else if let symbol = info?.symbol, currencies.currency(forSymbol: symbol)?.code == code {
            text = sign + symbol + text
        } else {
            text = sign + text + " " + code
        }
        if rest.isNone { return text }
        let unit = rest.text()
        return text + (unit.hasPrefix("/") ? "" : " ") + unit
    }

    private func display(_ d: DateValue) -> String {
        let zone = d.zone?.timeZone ?? settings.timeZone
        // Without the fraction of a millisecond that date arithmetic can leave behind.
        let moment = Date(timeIntervalSinceReferenceDate: (d.date.timeIntervalSinceReferenceDate * 1000).rounded() / 1000)
        let locale = settings.locale

        // Building a date formatter is slow, so each kind is built once and kept (see DateFormatters).
        func dateText() -> String {
            DateFormatters.string(from: moment, kind: .date, locale: locale, zone: zone)
        }
        func timeText() -> String {
            DateFormatters.string(from: moment, kind: showsSeconds(moment, of: d.date) ? .timeWithSeconds : .time, locale: locale, zone: zone)
        }
        let label = d.zone.map { " " + $0.label } ?? ""

        if d.hasDate && !d.hasTime { return dateText() }
        if d.hasDate { return dateText() + " " + timeText() + label }

        // Time of day: add the weekday when it is not today, or the date when it is further away.
        var text = timeText() + label
        var here = Calendar(identifier: .gregorian)
        here.timeZone = settings.timeZone
        var there = Calendar(identifier: .gregorian)
        there.timeZone = zone
        let today = here.dateComponents([.year, .month, .day], from: now)
        let day = there.dateComponents([.year, .month, .day], from: moment)
        if today.year != day.year || today.month != day.month || today.day != day.day {
            let from = here.date(from: today) ?? now, to = here.date(from: day) ?? moment
            let away = here.dateComponents([.day], from: from, to: to).day ?? 0
            let name = abs(away) > 6 ? dateText()
                : DateFormatters.string(from: moment, kind: .weekday, locale: locale, zone: zone)
            text = name + " " + text
        }
        return text
    }

    /// Seconds are shown when there are any. The running clock ("now", "time in Tokyo") is the
    /// exception: it is recognised by sharing the clock's fraction of a second.
    private func showsSeconds(_ moment: Date, of date: Date) -> Bool {
        let seconds = moment.timeIntervalSinceReferenceDate
        guard Int64(exactly: seconds.rounded(.down)).map({ $0 % 60 != 0 }) ?? false else { return false }
        let clock = now.timeIntervalSinceReferenceDate
        guard abs(clock - clock.rounded()) > 1e-6 else { return true }
        let apart = date.timeIntervalSinceReferenceDate - clock
        return abs(apart - apart.rounded()) > 1e-6
    }

    /// A length of time as "2:15", or "2:11:57" when it has seconds.
    static func clock(_ seconds: Double) -> String? {
        guard seconds.isFinite, abs(seconds) < 1e12 else { return nil }
        let total = Int(abs(seconds).rounded())
        let h = total / 3600, m = total % 3600 / 60, s = total % 60
        let sign = seconds < 0 && total != 0 ? "-" : ""
        return sign + (s == 0 ? String(format: "%d:%02d", h, m) : String(format: "%d:%02d:%02d", h, m, s))
    }

    /// The bare number: no grouping, symbol or unit. Empty for dates.
    func plain(_ value: Value) -> String {
        let x: Double
        switch value {
        case .quantity(let q):
            if q.unit.singleAtom == Std.clock, let text = ValueFormatter.clock(q.value) { return text }
            x = q.value
        case .percent(let p): x = p
        case .date: return ""
        }
        guard x.isFinite else { return "" }
        return ValueFormatter.plainText(x)
    }

    /// The shortest text that reads back as the same number, so nothing is lost when it is copied.
    /// Binary noise is left out: 4.35 × 100 is "435", not "434.99999999999994".
    private static func plainText(_ x: Double) -> String {
        if abs(x) > DecimalNumber.exactLimit || (abs(x) >= 1e13 && x != x.rounded()) { return x.description }
        let exact = DecimalNumber(x)
        if exact.knownPlaces != nil, exact.digits >= 1_000_000_000_000 { return x.description }
        return exact.leadingPower < -18 ? x.description : exact.text()
    }
}

/// Ready-made date formatters, one per kind, locale and time zone.
enum DateFormatters {
    enum Kind: Hashable {
        /// "Fri, 8 Jan 2027"
        case date
        /// "9:30 am"
        case time
        /// "9:30:15 am"
        case timeWithSeconds
        /// "Fri"
        case weekday
    }

    private struct Key: Hashable {
        let kind: Kind
        let locale: String
        let zone: String
    }

    private static let shared = OSAllocatedUnfairLock<[Key: DateFormatter]>(uncheckedState: [:])

    static func string(from date: Date, kind: Kind, locale: Locale, zone: TimeZone) -> String {
        let key = Key(kind: kind, locale: locale.identifier, zone: zone.identifier)
        return shared.withLockUnchecked { formatters in
            if let ready = formatters[key] { return ready.string(from: date) }
            let formatter = make(kind, locale: locale, zone: zone)
            if formatters.count > 400 { formatters.removeAll() }
            formatters[key] = formatter
            return formatter.string(from: date)
        }
    }

    private static func make(_ kind: Kind, locale: Locale, zone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = zone
        switch kind {
        case .date: formatter.setLocalizedDateFormatFromTemplate("EEEdMMMyyyy")
        case .time:
            formatter.dateStyle = .none
            formatter.timeStyle = .short
        case .timeWithSeconds:
            formatter.dateStyle = .none
            formatter.timeStyle = .medium
        case .weekday: formatter.setLocalizedDateFormatFromTemplate("EEE")
        }
        return formatter
    }
}
