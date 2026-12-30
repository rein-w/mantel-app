// Rounding in decimal, the way a person does it on paper: halves go away from zero.
import Foundation

/// A number written in decimal: `digits` × 10^`exponent`.
///
/// Doubles are binary, so $5.125 may be held as 5.124999999999999. Reading the double back to 15
/// significant digits removes that noise, and every later rounding works on whole digits, so it is
/// exact. No Foundation formatting is involved: this runs for every line on every keystroke.
struct DecimalNumber {
    private(set) var negative: Bool
    private(set) var digits: UInt64
    private(set) var exponent: Int
    /// Decimal places the double can vouch for; nil when the digits are the whole number, with
    /// nothing dropped. Zeros written past this point would be invented.
    private(set) var knownPlaces: Int?

    /// Every whole number up to this size is held exactly by a double.
    static let exactLimit = 9_007_199_254_740_992.0

    private static let powers: [UInt64] = (0...19).reduce(into: []) { list, _ in list.append((list.last.map { $0 * 10 }) ?? 1) }

    /// `x` must be finite.
    init(_ x: Double) {
        negative = x < 0
        digits = 0
        exponent = 0
        let size = abs(x)
        if size <= Self.exactLimit, size == size.rounded(.towardZero) {
            digits = UInt64(size)
            return
        }
        // The shortest text that reads back as the same double: at most 17 digits.
        var afterPoint = false, inExponent = false, exponentNegative = false
        var written = 0
        for c in size.description.utf8 {
            switch c {
            case UInt8(ascii: "."): afterPoint = true
            case UInt8(ascii: "e"): inExponent = true
            case UInt8(ascii: "-"): exponentNegative = true
            case UInt8(ascii: "0")...UInt8(ascii: "9"):
                let digit = Int(c - UInt8(ascii: "0"))
                if inExponent {
                    written = written * 10 + digit
                } else {
                    digits = digits * 10 + UInt64(digit)
                    if afterPoint { exponent -= 1 }
                }
            default: break
            }
        }
        exponent += exponentNegative ? -written : written
        dropTrailingZeros()

        let count = digitCount
        guard count > 15 else { return }
        var keep = 15
        if size >= 1e13 {
            // 15 digits leave no room for cents here. A 16th is kept when it is certain, that is
            // when no other last digit would read back as the same double.
            var longer = self
            longer.round(toPlaces: 16 - count - exponent)
            let ends = [longer.digits &- 1, longer.digits &+ 1]
            if !ends.contains(where: { Double("\($0)e\(longer.exponent)") == size }) { keep = 16 }
        }
        guard count > keep else { return }
        round(toPlaces: keep - count - exponent)
        knownPlaces = keep - 1 - leadingPower
    }

    /// Number of digits in `digits` (0 for zero).
    private var digitCount: Int {
        var n = 0
        while n < 20, digits >= Self.powers[n] {
            n += 1
        }
        return n
    }

    /// The power of ten of the first digit: 2 for 345, -3 for 0.00345.
    var leadingPower: Int { digitCount + exponent - 1 }

    var isZero: Bool { digits == 0 }

    private mutating func dropTrailingZeros() {
        guard digits != 0 else { exponent = 0; return }
        while digits % 10 == 0 {
            digits /= 10
            exponent += 1
        }
    }

    /// Rounds to `places` decimal places (negative: tens, hundreds, ...), halves away from zero.
    private mutating func round(toPlaces places: Int) {
        let drop = -places - exponent
        guard drop > 0 else { return }
        guard drop < Self.powers.count else { digits = 0; exponent = 0; return }
        let unit = Self.powers[drop]
        let (whole, rest) = digits.quotientAndRemainder(dividingBy: unit)
        digits = rest >= unit - rest ? whole + 1 : whole
        exponent = -places
        dropTrailingZeros()
    }

    func rounded(toPlaces places: Int) -> DecimalNumber {
        var copy = self
        copy.round(toPlaces: places)
        return copy
    }

    func rounded(toSignificant count: Int) -> DecimalNumber {
        isZero ? self : rounded(toPlaces: count - 1 - leadingPower)
    }

    /// The nearest double.
    var double: Double {
        let size: Double
        if Double(digits) <= Self.exactLimit, abs(exponent) < Self.powers.count {
            // Both sides are exact, so the one division or multiplication rounds correctly.
            let power = Double(Self.powers[abs(exponent)])
            size = exponent < 0 ? Double(digits) / power : Double(digits) * power
        } else {
            size = Double("\(digits)e\(exponent)") ?? .nan
        }
        return negative && size != 0 ? -size : size
    }

    /// Written out in full, with at least `minPlaces` decimal places. Zero has no sign.
    func text(minPlaces: Int = 0, grouped: Bool = false) -> String {
        let figures = Array(String(digits).utf8)
        let zero = UInt8(ascii: "0")
        var out: [UInt8] = []
        out.reserveCapacity(40)
        if negative && digits != 0 { out.append(UInt8(ascii: "-")) }

        // Digits before the point: the first `whole` figures, then zeros.
        let whole = figures.count + exponent
        if whole <= 0 {
            out.append(zero)
        } else {
            for i in 0..<whole {
                if grouped, i > 0, (whole - i) % 3 == 0 { out.append(UInt8(ascii: ",")) }
                out.append(i < figures.count ? figures[i] : zero)
            }
        }
        let places = max(0, -exponent)
        if max(places, minPlaces) > 0 {
            out.append(UInt8(ascii: "."))
            for place in 0..<max(places, minPlaces) {
                let i = whole + place
                out.append(i >= 0 && i < figures.count ? figures[i] : zero)
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Written as "1.2346e15", with at most `decimals` decimal places in front of the "e".
    func scientificText(decimals: Int) -> String {
        if digits == 0 { return "0e0" }
        var shown = rounded(toSignificant: max(0, decimals) + 1)
        let power = shown.leadingPower
        shown.dropTrailingZeros()
        shown.exponent = 1 - shown.digitCount
        return shown.text() + "e" + String(power)
    }
}

enum DecimalRounding {
    /// `x` to `places` decimal places as a person would round it: 1.005 to 2 places is 1.01.
    static func rounded(_ x: Double, places: Int) -> Double {
        guard x.isFinite, places < 0 || x != x.rounded() else { return x }
        return DecimalNumber(x).rounded(toPlaces: places).double
    }

    /// The whole number at or below `x`. 434.99999999999994 (4.35 × 100) counts as 435.
    static func floor(_ x: Double) -> Double {
        cleaned(x).rounded(.down)
    }

    static func ceil(_ x: Double) -> Double {
        cleaned(x).rounded(.up)
    }

    /// `x` without binary noise. From 1e13 on there are no digits to spare, so it is left alone.
    static func cleaned(_ x: Double) -> Double {
        guard x.isFinite, x != x.rounded(), abs(x) < 1e13 else { return x }
        return DecimalNumber(x).double
    }
}
