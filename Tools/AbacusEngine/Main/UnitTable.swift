// The table of built-in units and the words that name them.
import Foundation

struct UnitTable: Sendable {
    static let shared = UnitTable()
    /// Largest number of words in any unit phrase ("nautical miles", "degrees celsius").
    static let maxWords = 3

    /// Case-sensitive symbols: "km", "MB", "K".
    private var exact: [String: Unit] = [:]
    /// Long names, stored lower-case and matched in any case: "kilometres", "fluid ounce".
    private var names: [String: Unit] = [:]
    /// Symbols that start with the prefix m (milli) or u (micro). Typed with a capital they would
    /// mean mega or nothing at all, so they are not read in any other case.
    private var smallPrefixed: Set<String> = []
    /// What a bare kitchen or fuel volume means outside the United States, by atom id.
    private var regionalForms: [String: (imperial: Unit, australian: Unit)] = [:]

    /// All-capitals forms people type for small units although the capital M is not the prefix.
    private static let everydayCapitals: Set<String> = ["MM", "MG"]
    /// Forms with two plausible readings once their case is ignored: KN is knots or kilonewtons,
    /// MBPS megabits or megabytes per second, ATM a cash machine or an atmosphere.
    private static let ambiguous: Set<String> = [
        "KN", "Kn", "KBPS", "MBPS", "GBPS", "TBPS", "PBPS", "CAL", "ATM", "Ns", "nM",
    ]

    /// `strong` is false when the match needed case folding, so a currency code written the same
    /// way ("CUP") can win over it.
    func lookup(_ phrase: String) -> (unit: Unit, strong: Bool)? {
        if let u = exact[phrase] { return (u, true) }
        let lower = phrase.lowercased()
        if let u = names[lower] { return (u, lower == phrase) }
        if phrase.count >= 2, lower != phrase, let u = exact[lower] {
            if UnitTable.ambiguous.contains(phrase) { return nil }
            if smallPrefixed.contains(lower), let first = phrase.first, first.isUppercase,
               !UnitTable.everydayCapitals.contains(phrase) { return nil }
            return (u, false)
        }
        return nil
    }

    /// The full names of the units that measure the same thing ("kilometre", "miles").
    func longNames(measuring dims: Dims) -> [String] {
        names.compactMap { $0.value.dims == dims && $0.key.count >= 4 && !$0.key.contains(" ") ? $0.key : nil }
    }

    /// Commonwealth countries where a bare pint, quart, gallon or fluid ounce is the imperial one
    /// and a cup is the metric 250 mL.
    private static let imperialRegions: Set<String> = [
        "AU", "GB", "IE", "NZ", "CA", "ZA", "IN", "PK", "BD", "LK", "SG", "MY", "BN", "MT", "CY", "HK",
        "KE", "NG", "GH", "UG", "TZ", "ZM", "ZW", "MW", "BW", "NA", "LS", "SZ", "MU", "SC", "SL", "GM",
        "JM", "TT", "BB", "GY", "FJ", "PG", "SB", "VU", "WS", "TO", "GG", "JE", "IM", "GI",
    ]

    /// The unit a bare "cup", "pint", "gallon"… means where the user is. Everywhere outside the
    /// regions above it stays the US customary one. "US cup" and "imperial pint" never change.
    func regional(_ unit: Unit, region: @autoclosure () -> String?) -> Unit {
        guard let id = unit.singleAtom?.id, let forms = regionalForms[id],
              let region = region(), UnitTable.imperialRegions.contains(region) else { return unit }
        return region == "AU" ? forms.australian : forms.imperial
    }

    /// Common unit words for autocomplete.
    static let completionWords: [String] = [
        "mm", "cm", "m", "km", "inch", "inches", "feet", "ft", "yard", "mile", "miles", "nautical mile", "light years",
        "sq m", "sq ft", "hectare", "acre", "cubic m", "litre", "liter", "ml", "pint", "quart", "gallon", "cup",
        "teaspoon", "tablespoon", "fl oz", "US cup", "US pint", "US gallon", "US fl oz", "imperial pint", "imperial gallon",
        "imperial fl oz", "metric cup", "metric tablespoon", "Australian tablespoon",
        "g", "kg", "mg", "mcg", "tonne", "short ton", "long ton", "carat", "ounce", "oz", "troy ounce", "pound", "lb", "stone",
        "second", "sec", "minute", "min", "hour", "day", "days", "workdays", "week", "weeks", "month", "months", "year", "years",
        "fortnight", "quarter", "decade", "century",
        "celsius", "fahrenheit", "kelvin", "bit", "byte", "kB", "MB", "GB", "TB", "KiB", "MiB", "GiB",
        "radian", "degree", "degrees", "px", "pt", "em", "mph", "kph", "knot",
        "mpg", "mpg UK", "kPa", "bar", "psi", "atm", "mmHg", "kJ", "kcal", "cal", "kWh", "BTU", "W", "kW", "MW", "hp",
        "newton", "kN", "Hz", "kHz", "MHz", "GHz", "rpm", "Mbps",
    ]

    private mutating func add(_ unit: Unit, exact symbols: [String] = [], names long: [String] = []) {
        for s in symbols { exact[s] = unit }
        for n in long { names[n.lowercased()] = unit }
    }

    private mutating func add(_ atom: Atom, exact symbols: [String] = [], names long: [String] = []) {
        add(Unit(atom), exact: symbols, names: long)
    }

    private static let prefixes: [(long: [String], short: [String], factor: Double)] = [
        (["peta"], ["P"], 1e15), (["tera"], ["T"], 1e12), (["giga"], ["G"], 1e9), (["mega"], ["M"], 1e6),
        (["kilo"], ["k"], 1e3), (["hecto"], ["h"], 1e2), (["deca", "deka"], ["da"], 10), (["deci"], ["d"], 0.1),
        (["centi"], ["c"], 0.01), (["milli"], ["m"], 1e-3), (["micro"], ["µ", "μ", "u"], 1e-6),
        (["nano"], ["n"], 1e-9), (["pico"], ["p"], 1e-12),
    ]

    /// Registers a metric base unit with its SI prefixes. `short` lists the prefix symbols that are
    /// safe to accept in abbreviated form; long forms ("kilometre") are always accepted.
    private mutating func metric(_ base: Atom, symbols: [String], names long: [String], short: Set<String>) {
        add(base, exact: symbols, names: long)
        for p in UnitTable.prefixes {
            let atom = Atom(p.short[0] + base.symbol, p.short[0] + base.symbol, base.dims, base.factor * p.factor)
            var longNames: [String] = []
            for pl in p.long { for n in long { longNames.append(pl + n) } }
            var shortForms: [String] = []
            if short.contains(p.short[0]) {
                for ps in p.short { for s in symbols { shortForms.append(ps + s) } }
                if p.short[0] == "m" || p.short[0] == "µ" { smallPrefixed.formUnion(shortForms) }
            }
            add(atom, exact: shortForms, names: longNames)
        }
    }

    private init() {
        let length = Dims(length: 1), area = Dims(length: 2), volume = Dims(length: 3)
        let mass = Dims(mass: 1), temp = Dims(temperature: 1), data = Dims(data: 1)

        // Length
        metric(Std.metre, symbols: ["m"], names: ["meter", "meters", "metre", "metres"],
               short: ["G", "M", "k", "h", "da", "d", "c", "m", "µ", "n"])
        if let mm = exact["mm"], let cm = exact["cm"], let um = exact["µm"] {
            add(mm, exact: ["mms"])
            add(cm, exact: ["cms"])
            add(um, names: ["micron", "microns"])
        }
        add(Std.kilometre, exact: ["kms"])
        add(Std.metre, exact: ["mtr", "mtrs"])
        add(Std.inch, exact: ["″"], names: ["inch", "inches"])
        add(Atom("ft", "ft", length, 0.3048), exact: ["ft", "′"], names: ["foot", "feet"])
        add(Atom("yd", "yd", length, 0.9144), exact: ["yd", "yds"], names: ["yard", "yards"])
        add(Std.mile, exact: ["mi"], names: ["mile", "miles"])
        // NM in capitals is the aviation and marine nautical mile; nm is the nanometre.
        add(Std.nauticalMile, exact: ["nmi", "NM"], names: ["nautical mile", "nautical miles"])
        add(Atom("mil", "mil", length, 0.0000254), exact: ["mil"], names: ["mils", "thou"])
        add(Atom("hand", "hand", length, 0.1016, plural: "hands"), names: ["hand", "hands"])
        add(Atom("rod", "rod", length, 5.0292, plural: "rods"), names: ["rod", "rods"])
        add(Atom("chain", "chain", length, 20.1168, plural: "chains"), names: ["chain", "chains"])
        add(Atom("furlong", "furlong", length, 201.168, plural: "furlongs"), names: ["furlong", "furlongs"])
        add(Atom("cable", "cable", length, 185.2, plural: "cables"), names: ["cable", "cables"])
        add(Atom("league", "league", length, 4828.032, plural: "leagues"), names: ["league", "leagues"])
        add(Atom("fathom", "fathom", length, 1.8288, plural: "fathoms"), names: ["fathom", "fathoms"])
        // IAU: a light year is a Julian year (365.25 days) at 299,792,458 m/s, the astronomical unit is
        // 149,597,870,700 m exactly, and a parsec is 648,000/π astronomical units.
        add(Atom("ly", "ly", length, 9_460_730_472_580_800), exact: ["ly"],
            names: ["light year", "light years", "lightyear", "lightyears"])
        add(Atom("au", "au", length, 149_597_870_700), exact: ["au"], names: ["astronomical unit", "astronomical units"])
        add(Atom("parsec", "parsec", length, 149_597_870_700 * 648_000 / Double.pi, plural: "parsecs"),
            names: ["parsec", "parsecs"])
        add(Atom("pt", "pt", length, 0.0254 / 72), exact: ["pt"], names: ["point", "points"])
        add(Std.pixel, exact: ["px"], names: ["pixel", "pixels"])
        add(Std.em, exact: ["em", "rem"])

        // Area
        add(Atom("ha", "ha", area, 10_000), exact: ["ha"], names: ["hectare", "hectares"])
        add(Atom("are", "are", area, 100, plural: "ares"), names: ["are", "ares"])
        add(Atom("acre", "acre", area, 4046.8564224, plural: "acres"), names: ["acre", "acres"])

        // Volume
        metric(Atom("L", "L", volume, 0.001), symbols: ["l", "L"], names: ["litre", "litres", "liter", "liters"],
               short: ["G", "M", "k", "h", "d", "c", "m", "µ"])
        if let litre = exact["L"], let ml = exact["mL"] {
            add(litre, exact: ["lt", "ltr", "ltrs"])
            add(ml, exact: ["mls"])
        }
        add(Atom("pint", "pint", volume, 0.000473176473, plural: "pints"), names: ["pint", "pints"])
        add(Atom("quart", "quart", volume, 0.000946352946, plural: "quarts"), exact: ["qt"], names: ["quart", "quarts"])
        add(Std.gallon, exact: ["gal"], names: ["gallon", "gallons"])
        add(Atom("cup", "cup", volume, 0.0002365882365, plural: "cups"), names: ["cup", "cups"])
        add(Atom("tsp", "tsp", volume, 4.92892159375e-6), exact: ["tsp"], names: ["teaspoon", "teaspoons", "tea spoon", "tea spoons"])
        add(Atom("tbsp", "tbsp", volume, 1.478676478125e-5), exact: ["tbsp"], names: ["tablespoon", "tablespoons", "table spoon", "table spoons"])
        add(Atom("floz", "fl oz", volume, 2.95735295625e-5), exact: ["floz"],
            names: ["fl oz", "fluid ounce", "fluid ounces"])
        add(Atom("cc", "cc", volume, 1e-6), exact: ["cc"])
        addNamedVolumes()

        // Mass
        metric(Atom("g", "g", mass, 0.001), symbols: ["g"], names: ["gram", "grams", "gramme", "grammes"],
               short: ["M", "k", "h", "d", "c", "m", "µ", "n"])
        if let kg = exact["kg"], let g = exact["g"], let ug = exact["µg"] {
            add(kg, exact: ["kgs", "Kgs"], names: ["kilo", "kilos"])
            add(g, exact: ["gm", "gms"])
            add(ug, exact: ["mcg", "mcgs"])
        }
        add(Atom("t", "t", mass, 1000), exact: ["t"], names: ["tonne", "tonnes", "ton", "tons", "metric ton", "metric tons"])
        // The two other tons are 2,000 lb and 2,240 lb exactly.
        add(Atom("short ton", "short ton", mass, 907.18474, plural: "short tons"),
            names: ["short ton", "short tons", "us ton", "us tons"])
        add(Atom("long ton", "long ton", mass, 1016.0469088, plural: "long tons"),
            names: ["long ton", "long tons", "imperial ton", "imperial tons", "uk ton", "uk tons"])
        // A grain is 1/7000 lb; a troy ounce is 480 grains.
        add(Atom("troy oz", "troy oz", mass, 0.0311034768), exact: ["ozt"], names: ["troy ounce", "troy ounces", "troy oz"])
        add(Atom("grain", "grain", mass, 0.00006479891, plural: "grains"), names: ["grain", "grains"])
        add(Atom("ct", "ct", mass, 0.0002), exact: ["ct"], names: ["carat", "carats"])
        add(Atom("oz", "oz", mass, 0.028349523125), exact: ["oz"], names: ["ounce", "ounces"])
        add(Atom("lb", "lb", mass, 0.45359237), exact: ["lb", "lbs"], names: ["pound", "pounds"])
        add(Atom("st", "st", mass, 6.35029318), exact: ["st"], names: ["stone", "stones"])

        // Time
        metric(Std.second, symbols: ["s"], names: ["second", "seconds"], short: ["m", "µ", "n"])
        add(Std.second, exact: ["sec", "secs"])
        add(Std.minute, exact: ["min", "mins"], names: ["minute", "minutes"])
        add(Std.hour, exact: ["h", "H", "hr", "hrs"], names: ["hour", "hours"])
        add(Std.day, exact: ["d"], names: ["day", "days"])
        add(Std.workday, names: ["workday", "workdays", "working day", "working days", "business day",
                                 "business days", "weekday", "weekdays"])
        add(Std.week, exact: ["w", "wk", "wks"], names: ["week", "weeks"])
        add(Std.month, exact: ["mo", "mos", "mth", "mths"], names: ["month", "months"])
        add(Std.year, exact: ["y", "yr", "yrs"], names: ["year", "years"])

        add(Std.fortnight, names: ["fortnight", "fortnights"])
        add(Std.quarter, names: ["quarter", "quarters"])
        add(Std.decade, names: ["decade", "decades"])
        add(Std.century, names: ["century", "centuries"])
        add(Std.millennium, names: ["millennium", "millennia", "millenniums"])

        // Temperature
        add(Atom("K", "K", temp, 1), exact: ["K"], names: ["kelvin", "kelvins", "degrees kelvin"])
        add(Atom("degC", "°C", temp, 1, offset: 273.15), exact: ["°C", "C"],
            names: ["celsius", "centigrade", "degc", "degrees celsius", "degree celsius", "degrees c", "deg c"])
        add(Atom("degF", "°F", temp, 5.0 / 9.0, offset: 459.67 * 5.0 / 9.0), exact: ["°F", "F"],
            names: ["fahrenheit", "degf", "degrees fahrenheit", "degree fahrenheit", "degrees f", "deg f"])

        // Data
        add(Std.bit, exact: ["b"], names: ["bit", "bits"])
        add(Std.byte, exact: ["B"], names: ["byte", "bytes"])
        let si: [(long: String, short: String, factor: Double)] = [
            ("kilo", "k", 1e3), ("mega", "M", 1e6), ("giga", "G", 1e9), ("tera", "T", 1e12), ("peta", "P", 1e15),
        ]
        for p in si {
            let byte = Atom(p.short + "B", p.short + "B", data, 8 * p.factor)
            var byteForms = [p.short + "B", p.short.uppercased() + "B"]
            // "kb", "mb", "gb", "tb" are bytes in everyday use; bits need a capital prefix with a
            // small b ("Mb"), "bit" or "bps".
            byteForms.append(p.short.lowercased() + "b")
            add(byte, exact: byteForms, names: [p.long + "byte", p.long + "bytes"])
            let bit = Atom(p.short + "bit", p.short + "bit", data, p.factor)
            let small = p.short.lowercased()
            add(bit, exact: [p.short.uppercased() + "b", p.short + "bit", p.short + "bits", small + "bit", small + "bits"],
                names: [p.long + "bit", p.long + "bits"])
            add(Unit(parts: [UnitPart(atom: bit, exp: 1), UnitPart(atom: Std.second, exp: -1)]),
                exact: [p.short + "bps", p.short.uppercased() + "bps", small + "bps"])
            add(Unit(parts: [UnitPart(atom: byte, exp: 1), UnitPart(atom: Std.second, exp: -1)]),
                exact: [p.short + "Bps", p.short.uppercased() + "Bps", small + "Bps"])
        }
        add(Unit(parts: [UnitPart(atom: Std.bit, exp: 1), UnitPart(atom: Std.second, exp: -1)]), exact: ["bps"])
        let iec: [(long: String, short: String, factor: Double)] = [
            ("kibi", "Ki", 1024), ("mebi", "Mi", 1_048_576), ("gibi", "Gi", 1_073_741_824),
            ("tebi", "Ti", 1_099_511_627_776), ("pebi", "Pi", 1_125_899_906_842_624),
        ]
        for p in iec {
            add(Atom(p.short + "B", p.short + "B", data, 8 * p.factor), exact: [p.short + "B", p.short.lowercased() + "b"],
                names: [p.long + "byte", p.long + "bytes"])
            add(Atom(p.short + "bit", p.short + "bit", data, p.factor), exact: [p.short + "b", p.short + "bit"],
                names: [p.long + "bit", p.long + "bits"])
        }

        // Angle
        add(Std.radian, exact: ["rad"], names: ["radian", "radians"])
        add(Std.degree, exact: ["°", "deg"], names: ["degree", "degrees"])

        addForceAndEnergy()

        // Speed shorthands expand to compound units.
        func per(_ a: Atom, _ b: Atom) -> Unit { Unit(parts: [UnitPart(atom: a, exp: 1), UnitPart(atom: b, exp: -1)]) }
        add(per(Std.mile, Std.hour), exact: ["mph"])
        add(per(Std.kilometre, Std.hour), exact: ["kph", "kmh", "kmph"])
        add(per(Std.nauticalMile, Std.hour), exact: ["kn", "kt"], names: ["knot", "knots"])
        add(per(Std.metre, Std.second), exact: ["mps"])
        // Fuel economy: miles per US gallon unless the imperial one is named.
        add(per(Std.mile, Std.gallon), exact: ["mpg"], names: ["mpg us", "us mpg"])
        add(per(Std.mile, Std.imperialGallon), names: ["mpg uk", "uk mpg", "mpg imperial", "imperial mpg"])
    }

    /// The kitchen and fuel volumes with their country named, and what the bare words mean abroad.
    private mutating func addNamedVolumes() {
        let volume = Dims(length: 3)
        /// Registers one named volume under every qualifier and noun: "UK pints", "imperial pint".
        func named(_ atom: Atom, _ qualifiers: [String], _ nouns: [String]) -> (Unit, [String]) {
            (Unit(atom), qualifiers.flatMap { q in nouns.map { q + " " + $0 } })
        }
        let pint = ["pint", "pints"], quart = ["quart", "quarts", "qt"], gallon = ["gallon", "gallons", "gal"]
        let ounce = ["fl oz", "floz", "fluid ounce", "fluid ounces"], cup = ["cup", "cups"]
        let tablespoon = ["tablespoon", "tablespoons", "tbsp"], teaspoon = ["teaspoon", "teaspoons", "tsp"]
        // US customary: a gallon is 231 cubic inches, and each smaller measure is an exact part of it.
        let us = ["us", "american"]
        // Imperial: a gallon is 4.54609 L, a pint an eighth of it, a fluid ounce a twentieth of a pint.
        let uk = ["imperial", "uk", "british"]
        let imperialPint = Atom("imperial pint", "imperial pint", volume, 0.00056826125, plural: "imperial pints")
        let imperialQuart = Atom("imperial quart", "imperial quart", volume, 0.0011365225, plural: "imperial quarts")
        let imperialOunce = Atom("imperial fl oz", "imperial fl oz", volume, 2.84130625e-5)
        let metricCup = Atom("metric cup", "metric cup", volume, 0.00025, plural: "metric cups")
        let metricTablespoon = Atom("metric tbsp", "metric tbsp", volume, 1.5e-5)
        let australianTablespoon = Atom("Australian tbsp", "Australian tbsp", volume, 2e-5)
        let metricTeaspoon = Atom("metric tsp", "metric tsp", volume, 5e-6)
        let all = [
            named(Atom("US pint", "US pint", volume, 0.000473176473, plural: "US pints"), us, pint),
            named(Atom("US quart", "US quart", volume, 0.000946352946, plural: "US quarts"), us, quart),
            named(Atom("US gal", "US gal", volume, 0.003785411784), us, gallon),
            named(Atom("US fl oz", "US fl oz", volume, 2.95735295625e-5), us, ounce),
            named(Atom("US cup", "US cup", volume, 0.0002365882365, plural: "US cups"), us, cup),
            named(Atom("US tbsp", "US tbsp", volume, 1.478676478125e-5), us, tablespoon),
            named(Atom("US tsp", "US tsp", volume, 4.92892159375e-6), us, teaspoon),
            named(imperialPint, uk, pint), named(imperialQuart, uk, quart),
            named(Std.imperialGallon, uk, gallon), named(imperialOunce, uk, ounce),
            named(metricCup, ["metric", "australian"], cup),
            named(metricTablespoon, ["metric"], tablespoon),
            named(australianTablespoon, ["australian"], tablespoon),
            named(metricTeaspoon, ["metric", "australian"], teaspoon),
        ]
        for (unit, words) in all { add(unit, names: words) }
        regionalForms = [
            "pint": (Unit(imperialPint), Unit(imperialPint)), "quart": (Unit(imperialQuart), Unit(imperialQuart)),
            "gal": (Unit(Std.imperialGallon), Unit(Std.imperialGallon)), "floz": (Unit(imperialOunce), Unit(imperialOunce)),
            "cup": (Unit(metricCup), Unit(metricCup)),
            "tbsp": (Unit(metricTablespoon), Unit(australianTablespoon)),
            "tsp": (Unit(metricTeaspoon), Unit(metricTeaspoon)),
        ]
    }

    /// Force, pressure, energy, power and frequency.
    private mutating func addForceAndEnergy() {
        let force = Dims(length: 1, mass: 1, time: -2), pressure = Dims(length: -1, mass: 1, time: -2)
        let energy = Std.joule.dims, power = Std.watt.dims, frequency = Dims(time: -1)
        /// Other ways of typing a unit that already exists.
        func also(_ symbol: String, _ forms: [String]) { if let u = exact[symbol] { add(u, exact: forms) } }

        // Force. Standard gravity is 9.80665 m/s² and a pound 0.45359237 kg, both exact.
        let newton = Atom("N", "N", force, 1)
        let poundForce = 0.45359237 * 9.80665
        metric(newton, symbols: ["N"], names: ["newton", "newtons"], short: ["M", "k"])
        add(Atom("lbf", "lbf", force, poundForce), exact: ["lbf"], names: ["pound force", "pounds force"])
        add(Atom("kgf", "kgf", force, 9.80665), exact: ["kgf"], names: ["kilogram force", "kilograms force"])
        // A newton metre, the unit of torque.
        add(Unit(parts: [UnitPart(atom: newton, exp: 1), UnitPart(atom: Std.metre, exp: 1)]), exact: ["Nm"],
            names: ["newton metre", "newton metres", "newton meter", "newton meters"])

        // Pressure
        metric(Atom("Pa", "Pa", pressure, 1), symbols: ["Pa"], names: ["pascal", "pascals"], short: ["h", "k", "M", "G"])
        also("hPa", ["hpa"]); also("kPa", ["kpa"]); also("MPa", ["MPA"])
        metric(Atom("bar", "bar", pressure, 100_000), symbols: ["bar"], names: [], short: ["m"])
        if let mbar = exact["mbar"] { add(mbar, names: ["millibar", "millibars"]) }
        // One pound-force on a square inch.
        add(Atom("psi", "psi", pressure, poundForce / (0.0254 * 0.0254)), exact: ["psi"])
        add(Atom("atm", "atm", pressure, 101_325), exact: ["atm"], names: ["atmosphere", "atmospheres"])
        // 1 torr is 1/760 atm; 1 mmHg is 13,595.1 kg/m³ × 9.80665 m/s² × 1 mm, and 1 inHg is 25.4 mmHg.
        add(Atom("torr", "torr", pressure, 101_325.0 / 760), names: ["torr"])
        add(Atom("mmHg", "mmHg", pressure, 133.322387415), exact: ["mmHg", "mmhg"])
        add(Atom("inHg", "inHg", pressure, 133.322387415 * 25.4), exact: ["inHg", "inhg"])

        // Energy. The calorie is the thermochemical one (4.184 J) and the BTU the International Table one.
        metric(Std.joule, symbols: ["J"], names: ["joule", "joules"], short: ["k", "M", "G"])
        also("kJ", ["kj"]); also("GJ", ["gj"])
        add(Atom("cal", "cal", energy, 4.184), exact: ["cal", "cals"], names: ["calorie", "calories"])
        add(Atom("kcal", "kcal", energy, 4184), exact: ["kcal", "kcals", "Cal", "Cals", "Calorie", "Calories"],
            names: ["kilocalorie", "kilocalories", "food calorie", "food calories"])
        add(Atom("BTU", "BTU", energy, 1055.05585262), exact: ["BTU", "BTUs", "btu", "btus"])
        // The charge of the electron in coulombs, exact since 2019.
        metric(Atom("eV", "eV", energy, 1.602176634e-19), symbols: ["eV"], names: ["electronvolt", "electronvolts"],
               short: ["k", "M", "G"])

        // Power, with the watt-hours that go with it.
        for (i, w) in Std.watts.enumerated() {
            let long = ["", "milli", "kilo", "mega", "giga", "tera"][i]
            add(w, exact: [w.symbol], names: [long + "watt", long + "watts"])
            let h = Std.wattHours[i]
            add(h, exact: [h.symbol], names: [long + "watt hour", long + "watt hours"])
        }
        // "mw" and "mwh" could be milli or mega, so only the forms with one reading are added.
        also("kW", ["kw"]); also("GW", ["gw"]); also("kWh", ["kwh", "KWh"]); also("MWh", ["MWH"]); also("GWh", ["gwh"])
        // 550 foot-pounds a second, and 75 kilogram-force metres a second.
        add(Atom("hp", "hp", power, 550 * 0.3048 * poundForce), exact: ["hp"], names: ["horsepower"])
        add(Atom("PS", "PS", power, 75 * 9.80665), exact: ["PS"], names: ["metric horsepower"])

        // Frequency, counted in turns or cycles.
        metric(Atom("Hz", "Hz", frequency, 1), symbols: ["Hz"], names: ["hertz"], short: ["k", "M", "G", "T"])
        also("Hz", ["hz"]); also("kHz", ["khz"]); also("MHz", ["mhz"]); also("GHz", ["ghz"])
        add(Atom("rpm", "rpm", frequency, 1.0 / 60), exact: ["rpm"], names: ["revolutions per minute"])
    }
}
