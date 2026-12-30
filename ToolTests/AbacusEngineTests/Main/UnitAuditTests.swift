import XCTest
import AbacusData
@testable import AbacusEngine

/// Unit words, regional volumes, letter case, temperatures, rates, roots and rounding leftovers:
/// inputs an audit found giving a wrong or misleading answer.
final class UnitAuditTests: XCTestCase {
    private let workdays = "ERR: Workdays only work with dates, like today + 10 workdays"

    func testPressureEnergyPowerForceFrequency() {
        check([
            ("1 bar in psi", "14.503773773 psi"),
            ("1 atm in kPa", "101.325 kPa"),
            ("1013 hPa in mbar", "1,013 mbar"),
            ("760 torr in atm", "1 atm"),
            ("1 mmHg in Pa", "133.322387415 Pa"),
            ("1 inHg in Pa", "3,386.388640341 Pa"),
            ("1 psi in Pa", "6,894.7572931684 Pa"),
            ("500 kcal in kJ", "2,092 kJ"),
            ("500 Calories in kJ", "2,092 kJ"),
            ("500 calories in J", "2,092 J"),
            ("2 food calories in cal", "2,000 cal"),
            ("1 kWh in MJ", "3.6 MJ"),
            ("1 kilowatt hour in kJ", "3,600 kJ"),
            ("1 BTU in J", "1,055.05585262 J"),
            ("1 hp in W", "745.6998715823 W"),
            ("1 PS in W", "735.49875 W"),
            ("1 metric horsepower in W", "735.49875 W"),
            ("1 MW in kW", "1,000 kW"),
            ("1 W in mW", "1,000 mW"),
            ("1 kgf in N", "9.80665 N"),
            ("1 lbf in N", "4.4482216153 N"),
            ("5 kg * 9.8 m/s^2 in N", "49 N"),
            ("2.4 GHz in MHz", "2,400 MHz"),
            ("3000 rpm in Hz", "50 Hz"),
            ("50 Hz * 2 s", "100"),
        ], Fixture.settings(precision: 10))
    }

    func testPowerTimesTime() {
        check([
            ("5 kW * 2 h", "10 kWh"),
            ("100 W * 2 h in kWh", "0.2 kWh"),
            ("5 kW * 30 min", "2.5 kWh"),
            ("2 kW * 3 h * $0.25/kWh", "$1.50"),
            ("10 kWh / 2 h", "5 kW"),
            ("60 kWh / 7.5 kW", "8 h"),
            ("600 kWh / 30 days", "20 kWh/day"),
            ("10 N * 3 m in J", "30 J"),
        ])
    }

    func testMassLengthAndTimeWords() {
        check([
            ("500 mcg in mg", "0.5 mg"),
            ("500 micrograms in mg", "0.5 mg"),
            ("1 troy ounce in g", "31.1034768 g"),
            ("1 short ton in kg", "907.18474 kg"),
            ("1 US ton in kg", "907.18474 kg"),
            ("1 long ton in kg", "1,016.0469088 kg"),
            ("1 UK ton in kg", "1,016.0469088 kg"),
            ("1 ton in kg", "1,000 kg"),
            ("7000 grains in lb", "1 lb"),
            ("1 light year in km", "9,460,730,472,580.8 km"),
            ("1 au in m", "149,597,870,700 m"),
            ("5 NM in km", "9.26 km"),
            ("5 nm in µm", "0.005 µm"),
            ("1 fortnight in days", "14 days"),
            ("1 quarter in months", "3 months"),
            ("1 decade in years", "10 years"),
            ("2 centuries in years", "200 years"),
            ("1 millennium in years", "1,000 years"),
            ("5 H in min", "300 min"),
        ], Fixture.settings(precision: 8))
    }

    func testCommonSpellings() {
        check([
            ("2 kms in miles", "1.2427 mi"),
            ("2 cms in mm", "20 mm"),
            ("5 kgs in lbs", "11.0231 lb"),
            ("100 gms in oz", "3.5274 oz"),
            ("100 gm in kg", "0.1 kg"),
            ("3 ltr in ml", "3,000 mL"),
            ("3 ltrs in ml", "3,000 mL"),
            ("2 lt in ml", "2,000 mL"),
            ("5 mtr in ft", "16.4042 ft"),
            ("5 mtrs in cm", "500 cm"),
            ("1 mth in days", "30.4167 days"),
            ("12 mths in years", "1 year"),
            ("1 gbps in mbps", "1,000 Mbit/s"),
            ("1000 kbps in mbps", "1 Mbit/s"),
            ("1 mib in kib", "1,024 KiB"),
            ("1 kib in bytes", "1,024 B"),
            ("1 gb in gib", "0.9313 GiB"),
        ])
    }

    func testReciprocalUnits() {
        check([
            ("5 mpg in L/100km", "47.0429 L/100km"),
            ("8 L/100km in mpg", "29.4018 mpg"),
            ("8 L/100km in mpg UK", "35.3101 mpg UK"),
            ("40 mpg imperial in L/100km", "7.062 L/100km"),
            ("8 L/100km in km/L", "12.5 km/L"),
            ("12.5 km/L in L/100km", "8 L/100km"),
            ("50 L / 625 km in L per 100 km", "8 L/100km"),
            ("8 L/100km in L/100km", "8 L/100km"),
            ("12 km/h in min/km", "5 min/km"),
            ("5 min/km in km/h", "12 km/h"),
            ("0 km/h in min/km", "ERR: Can't convert 0 km/h to min/km"),
            ("5 km/h in kg", "ERR: Can't convert km/h to kg"),
            ("600 km * 8 L/100km", "48 L"),
        ])
    }

    func testNamedVolumes() {
        let cases = [
            ("1 US cup in ml", "236.5882365 mL"),
            ("1 US pint in ml", "473.176473 mL"),
            ("1 US quart in ml", "946.352946 mL"),
            ("1 US gallon in litres", "3.785411784 L"),
            ("1 US fl oz in ml", "29.5735295625 mL"),
            ("1 US tablespoon in ml", "14.7867647813 mL"),
            ("1 imperial pint in ml", "568.26125 mL"),
            ("1 UK pint in ml", "568.26125 mL"),
            ("1 imperial gallon in litres", "4.54609 L"),
            ("1 UK gallon in litres", "4.54609 L"),
            ("1 imperial quart in ml", "1,136.5225 mL"),
            ("1 imperial fl oz in ml", "28.4130625 mL"),
            ("1 metric cup in ml", "250 mL"),
            ("1 metric tablespoon in ml", "15 mL"),
            ("1 Australian tablespoon in ml", "20 mL"),
            ("1 metric teaspoon in ml", "5 mL"),
        ]
        // A named unit means the same everywhere.
        for locale in ["en_US", "en_AU", "en_GB", "de_DE"] {
            check(cases, Fixture.settings(locale: locale, precision: 10))
        }
    }

    func testBareVolumesFollowTheRegion() {
        let us = [
            ("1 cup in ml", "236.5882 mL"), ("1 pint in ml", "473.1765 mL"), ("1 quart in ml", "946.3529 mL"),
            ("1 gallon in L", "3.7854 L"), ("1 fl oz in ml", "29.5735 mL"), ("1 tbsp in ml", "14.7868 mL"),
            ("1 tsp in ml", "4.9289 mL"), ("10 L in gallons", "2.6417 gal"), ("500 ml in cups", "2.1134 cups"),
        ]
        check(us, Fixture.settings(locale: "en_US"))
        check(us, Fixture.settings(locale: "en"))
        check([
            ("1 cup in ml", "250 mL"), ("1 pint in ml", "568.2613 mL"), ("1 quart in ml", "1,136.5225 mL"),
            ("1 gallon in L", "4.5461 L"), ("1 fl oz in ml", "28.4131 mL"), ("1 tablespoon in ml", "20 mL"),
            ("1 teaspoon in ml", "5 mL"), ("10 L in gallons", "2.1997 imperial gal"), ("500 ml in cups", "2 metric cups"),
            ("1 gallon in pints", "8 imperial pints"), ("1 pint in fl oz", "20 imperial fl oz"),
        ], Fixture.settings(locale: "en_AU"))
        for locale in ["en_GB", "en_NZ", "en_IE", "en_CA", "en_ZA", "en_IN"] {
            check([
                ("1 cup in ml", "250 mL"), ("1 pint in ml", "568.2613 mL"), ("1 gal in L", "4.5461 L"),
                ("1 tbsp in ml", "15 mL"), ("1 tsp in ml", "5 mL"),
            ], Fixture.settings(locale: locale))
        }
    }

    func testLetterCase() {
        check([
            ("5 ML in L", "5,000,000 L"),
            ("5 ml in L", "0.005 L"),
            ("2 Mg in kg", "2,000 kg"),
            ("1 Mm in km", "1,000 km"),
            ("1 MW in W", "1,000,000 W"),
            ("1000 mW in W", "1 W"),
            ("5 KG in g", "5,000 g"),
            ("5 KM in m", "5,000 m"),
            ("5 CM in MM", "50 mm"),
            ("500 MG in g", "0.5 g"),
            ("5 KB in bytes", "5,000 B"),
            ("5 GB in MB", "5,000 MB"),
            ("1 TB in GB", "1,000 GB"),
            ("100 KMH in MPH", "62.1371 mph"),
            ("100 KPH in MPH", "62.1371 mph"),
        ])
        // Neither a unit nor a different prefix in disguise.
        for word in ["US", "MS", "Ms", "UM", "KN", "MBPS", "ATM"] {
            XCTAssertNil(UnitTable.shared.lookup(word), word)
        }
    }

    func testBitsAndBytes() {
        check([
            ("500 kb in mb", "0.5 MB"),
            ("1000 kb in mb", "1 MB"),
            ("100 kb in MB", "0.1 MB"),
            ("1 mb in kb", "1,000 kB"),
            ("1 tb in gb", "1,000 GB"),
            ("8 Mb in MB", "1 MB"),
            ("8 Kb in kB", "1 kB"),
            ("8 Gb in GB", "1 GB"),
            ("8 kbit in kB", "1 kB"),
            ("8 mbit in MB", "1 MB"),
            ("100 mbps in MB/s", "12.5 MB/s"),
            ("1 MBps in Mbps", "8 Mbit/s"),
            ("1 mBps in Mbps", "8 Mbit/s"),
            ("1 KiB in bytes", "1,024 B"),
        ])
    }

    func testTemperatureSteps() {
        check([
            ("20 C + 9 F", "25 °C"),
            ("20 C - 9 F", "ERR: Write both temperatures in the same unit"),
            ("20 C + 5 K", "25 °C"),
            ("300 K + 20 C", "320 K"),
            ("20 C + 5 C", "25 °C"),
            ("30 C - 20 C in F", "50 °F"),
            ("10 C * 2", "20 °C"),
            ("-300 C in K", "ERR: -300 °C is below absolute zero"),
            ("-500.5 F in C", "ERR: -500.5 °F is below absolute zero"),
            ("-1 K in C", "ERR: -1 K is below absolute zero"),
            ("-273.15 C in K", "0 K"),
            ("-459.67 F in K", "0 K"),
            ("0 K in F", "-459.67 °F"),
            ("-40 C in F", "-40 °F"),
            ("10 C/min in F/min", "18 °F/min"),
        ])
    }

    func testRatesKeepWhatWasTyped() {
        check([
            ("38 hours/week", "38 h/week"),
            ("0.65 USD/AUD", "0.65 USD/AUD"),
            ("38 hours per week * 52 weeks", "1,976 h"),
            ("52 weeks * 38 hours per week", "1,976 h"),
            ("38 hours/week * $32.50/hour", "$1,235.00/week"),
            ("$32.50/hour * 38 hours/week", "$1,235.00/week"),
            ("38 hours/week * $32.50/hour * 52 weeks", "$64,220.00"),
            ("8 hours/day * 5 days/week", "40 h/week"),
            ("5 days/week * 8 hours/day", "40 h/week"),
            ("8 hours/day * 2 weeks/month", "112 h/month"),
            ("2 weeks/month * 8 hours/day", "112 h/month"),
            ("38 hours/week / 7.6 hours/day", "5 day/week"),
            ("1000 hours/year * 3 min/hour", "3,000 min/year"),
            ("38 hours/week * $0.50/min", "$1,140.00/week"),
            ("40 hours/week / 5 days", "8 h/week·day"),
            ("40 hours/week in hours/day", "5.7143 h/day"),
            ("1.08 USD per EUR * 250 EUR", "$270.00"),
            ("250 EUR * 1.08 USD per EUR", "$270.00"),
            ("250 EUR at 1.08 USD/EUR", "$270.00"),
            ("270 USD / 1.08 USD/EUR", "€250.00"),
            ("500 AUD * 0.65 USD/AUD", "$325.00"),
            ("100 GBP * 0.65 USD/AUD", "ERR: Can't multiply GBP by USD/AUD"),
            ("$85,000 per year / 52 weeks", "$1,634.62/year·week"),
            ("$2,500 per fortnight * 26 fortnights", "$65,000.00"),
            ("38 h/week in km/m", "ERR: Can't convert h/week to km/m"),
        ])
    }

    func testPlainQuantitiesStillCancel() {
        check([
            ("10 km / 2 m", "5,000"),
            ("37.5 hours / 5 days", "0.3125"),
            ("$10 / $2", "5"),
            ("$50 / €20", "2"),
            ("80 km/h * 30 min", "40 km"),
            ("100 km / 50 km/h", "2 h"),
            ("$30/hour * 37.5 hours", "$1,125.00"),
            ("10 Mbps * 1 hour in GB", "4.5 GB"),
            ("1 GB / 100 Mbps", "80 s"),
            ("$900 / $30 per hour", "30 h"),
            ("5 m * 3 ft", "4.572 m²"),
            ("10 ha / 5 m^2", "20,000"),
            ("$2/m^2 * 1 ha", "$20,000.00"),
            ("100 km/h / 5 s in m/s^2", "5.5556 m/s²"),
        ])
    }

    func testRootsAndPowers() {
        check([
            ("sqrt(1 ha)", "100 m"),
            ("sqrt(1 ha) in m", "100 m"),
            ("sqrt(2 ha)", "141.4214 m"),
            ("sqrt(16 m^2)", "4 m"),
            ("sqrt(16 km^2)", "4 km"),
            ("cbrt(1 L)", "0.1 m"),
            ("cbrt(1 L) in cm", "10 cm"),
            ("root(2; 16 m^2)", "4 m"),
            ("(9 m^2)^0.5", "3 m"),
            ("(4 m^2)^1.5", "8 m³"),
            ("(5 m)^2", "25 m²"),
            ("sqrt(16 m)", "ERR: Can't take the square root of m"),
            ("sqrt($100)", "ERR: Can't take the square root of USD"),
            ("sqrt(4 h/week)", "ERR: Can't take the square root of h/week"),
            ("cbrt(5 kg)", "ERR: Can't take the cube root of kg"),
            ("4 m ^ 0.5", "ERR: Can't take the square root of m"),
            ("(4 m)^0.5", "ERR: Can't take the square root of m"),
            ("(4 m)^0.3", "ERR: Can't raise m to that power"),
            ("2^(3 m)", "ERR: Can't raise to the power of m"),
            ("sqrt(16)", "4"),
            ("sqrt(25%)", "0.5"),
            ("2^0.5", "1.4142"),
        ])
    }

    func testWorkdaysAreNotALengthOfTime() {
        check([
            ("1 week in workdays", workdays),
            ("5 workdays in weeks", workdays),
            ("40 hours in workdays", workdays),
            ("5 business days in hours", workdays),
            ("5 workdays + 2 days", workdays),
            ("5 workdays * 8 h/day", workdays),
            ("5 workdays + 2 workdays", "7 workdays"),
            ("5 workdays * 8 h/workday", "40 h"),
            ("today + 10 workdays", "Wed, Jan 6, 2027"),
            ("workdays between 21 Dec 2026 and 25 Dec 2026", "4 workdays"),
        ])
    }

    func testLongerSpansAddedToDates() {
        check([
            ("today + 1 fortnight", "Wed, Jan 6, 2027"),
            ("today + 1 quarter", "Tue, Mar 23, 2027"),
            ("today - 1 decade", "Fri, Dec 23, 2016"),
            ("today + 1 century", "Mon, Dec 23, 2126"),
        ])
    }

    func testCancellingSumsAreExactlyZero() {
        check([
            ("0.1 + 0.2 - 0.3", "0"),
            ("10.10 + 20.20 - 30.30", "0"),
            ("8.2 - 8 - 0.2", "0"),
            ("1 yd - 3 ft", "0 yd"),
            ("0.1 m + 0.2 m - 30 cm", "0 m"),
            ("1 inch - 2.54 cm", "0 in"),
            ("0.1% + 0.2% - 0.3%", "0%"),
            // A real small difference is kept.
            ("1.000001 - 1", "0.000001"),
        ])
    }

    func testRemainders() {
        check([
            ("1 mod 0.2", "0"),
            ("100 mod 0.01", "0"),
            ("1000000 mod 0.01", "0"),
            ("17 mod 5", "2"),
            ("5.5 mod 2", "1.5"),
            ("9007199254740991 mod 10", "1"),
            ("5 km mod 300 m", "0.2 km"),
            ("5 km mod 3 kg", "ERR: Can't convert kg to km"),
        ])
    }

    func testShiftsThatDoNotFit() {
        check([
            ("1 << 63", "ERR: Result is too large"),
            ("1 << 64", "ERR: Result is too large"),
            ("2^62 << 1", "ERR: Result is too large"),
            ("2^62 << 2", "ERR: Result is too large"),
            ("3 << 62", "ERR: Result is too large"),
            ("0 << 70", "0"),
            ("1 << 10", "1,024"),
            ("1024 >> 3", "128"),
            ("1024 >> 70", "0"),
            ("1 << -1", "ERR: Can't shift by a negative number"),
        ])
    }

    /// However the units are cancelled, a product or quotient must be worth the same in base units.
    func testMultiplyingKeepsTheTrueSize() throws {
        let env = Env(settings: Fixture.settings())
        let words = ["m", "km", "ft", "h", "min", "week", "day", "kg", "lb", "L", "ha", "acre", "kW", "W", "kWh", "J", "N",
                     "Hz", "GB", "Mbit", "mpg", "Mbps", "kph", "gal", "psi", "hp"]
        let atoms = try words.map { try XCTUnwrap(UnitTable.shared.lookup($0)).unit } + ["USD", "AUD", "EUR"].map { AbacusEngine.Unit(Atom.currency($0)) }
        var seed: UInt64 = 7
        func next(_ n: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(n))
        }
        func unit() -> AbacusEngine.Unit {
            var u = atoms[next(atoms.count)]
            for _ in 0..<next(3) { u = u.combined(with: atoms[next(atoms.count)], invert: next(3) > 0) }
            return u
        }
        var checked = 0
        for _ in 0..<50_000 {
            let a = Quantity(value: Double(1 + next(500)) / 4, unit: unit()), b = Quantity(value: Double(1 + next(500)) / 4, unit: unit())
            let invert = next(2) == 0
            guard let r = try? env.calc.mulQ(a, b, invert: invert) else { continue }
            let fa = a.value * (try env.calc.ctx.factor(a.unit)), fb = b.value * (try env.calc.ctx.factor(b.unit))
            let expected = invert ? fa / fb : fa * fb
            let actual = r.value * (try env.calc.ctx.factor(r.unit))
            checked += 1
            if abs(actual / expected - 1) > 1e-11 || r.unit.dims != a.unit.dims + b.unit.dims.scaled(invert ? -1 : 1) {
                return XCTFail("\(a.value) \(a.unit.label) and \(b.value) \(b.unit.label) gave \(r.value) \(r.unit.label)")
            }
        }
        XCTAssertGreaterThan(checked, 40_000)
    }
}
