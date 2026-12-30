import Foundation

/// How the screen should look: a colour temperature and a brightness.
public struct Tone: Codable, Hashable, Sendable {
    public static let kelvinRange = 1000.0...6500.0
    /// Never darker than this, so the screen stays readable.
    public static let brightnessRange = 0.15...1.0
    public static let neutral = Tone(kelvin: 6500, brightness: 1)

    public var kelvin: Double { didSet { kelvin = Self.clean(kelvin, Self.kelvinRange) } }
    public var brightness: Double { didSet { brightness = Self.clean(brightness, Self.brightnessRange) } }

    public init(kelvin: Double, brightness: Double = 1) {
        self.kelvin = Self.clean(kelvin, Self.kelvinRange)
        self.brightness = Self.clean(brightness, Self.brightnessRange)
    }

    public init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kelvin: try box.decode(Double.self, forKey: .kelvin),
                  brightness: try box.decode(Double.self, forKey: .brightness))
    }

    private static func clean(_ value: Double, _ range: ClosedRange<Double>) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : range.upperBound
    }

    /// Part of the way to another tone. Works in mireds (1/K), where equal steps look equal.
    public func mixed(with other: Tone, amount: Double) -> Tone {
        if amount <= 0 { return self }
        if amount >= 1 { return other }
        let mired = 1e6 / kelvin + (1e6 / other.kelvin - 1e6 / kelvin) * amount
        return Tone(kelvin: 1e6 / mired, brightness: brightness + (other.brightness - brightness) * amount)
    }

    /// The same tone with its warmth made stronger or weaker. 1 leaves it alone.
    public func scaledWarmth(by strength: Double) -> Tone {
        let neutral = 1e6 / Self.kelvinRange.upperBound
        return Tone(kelvin: 1e6 / max(neutral, neutral + (1e6 / kelvin - neutral) * strength), brightness: brightness)
    }

    public var kelvinText: String { "\(Int(kelvin.rounded())) K" }

    /// A plain name for the warmth.
    public var name: String {
        switch kelvin {
        case ..<1700: "Firelight"
        case ..<2300: "Candlelight"
        case ..<3000: "Warm lamp"
        case ..<3800: "Soft lamp"
        case ..<5000: "Low sun"
        case ..<6400: "Daylight"
        default: "Normal"
        }
    }

    /// What to multiply each colour channel by, 0 to 1.
    public var gains: (red: Double, green: Double, blue: Double) {
        let c = ColorCurve.gains(kelvin: kelvin)
        return (c.red * brightness, c.green * brightness, c.blue * brightness)
    }
}

/// Turns a colour temperature into channel gains: black-body light, in a Display P3 colour space.
enum ColorCurve {
    static func gains(kelvin: Double) -> (red: Double, green: Double, blue: Double) {
        guard kelvin < 6500 else { return (1, 1, 1) }
        let raw = blackBody(kelvin)
        // 6500K must leave the screen untouched, so the last stretch eases to exactly 1.
        let t = min(max((kelvin - 5000) / 1500, 0), 1)
        let ease = t * t * (3 - 2 * t), top = Self.top
        return (min(1, raw.red / pow(top.red, ease)), min(1, raw.green / pow(top.green, ease)),
                min(1, raw.blue / pow(top.blue, ease)))
    }

    private static let top = blackBody(6500)

    private static func blackBody(_ kelvin: Double) -> (red: Double, green: Double, blue: Double) {
        var x = 0.0, y = 0.0, z = 0.0
        for nm in stride(from: 380.0, through: 780, by: 5) {
            let power = pow(nm / 560, -5) / (exp(1.4388e7 / (nm * kelvin)) - 1)
            // Fits to the CIE 1931 colour matching curves (Wyman, Sloan and Shirley, 2013).
            x += power * (1.056 * bell(nm, 599.8, 0.0264, 0.0323) + 0.362 * bell(nm, 442.0, 0.0624, 0.0374)
                - 0.065 * bell(nm, 501.1, 0.0490, 0.0382))
            y += power * (0.821 * bell(nm, 568.8, 0.0213, 0.0247) + 0.286 * bell(nm, 530.9, 0.0613, 0.0322))
            z += power * (1.217 * bell(nm, 437.0, 0.0845, 0.0278) + 0.681 * bell(nm, 459.0, 0.0385, 0.0725))
        }
        // XYZ to linear Display P3 (D65).
        let r = 2.493497 * x - 0.931384 * y - 0.402711 * z
        let g = -0.829489 * x + 1.762664 * y + 0.023625 * z
        let b = 0.035846 * x - 0.076172 * y + 0.956885 * z
        let most = max(r, g, b)
        func encode(_ v: Double) -> Double { pow(max(0, v / most), 1 / 2.2) }
        return (encode(r), encode(g), encode(b))
    }

    private static func bell(_ x: Double, _ mid: Double, _ left: Double, _ right: Double) -> Double {
        let t = (x - mid) * (x < mid ? left : right)
        return exp(-0.5 * t * t)
    }
}
