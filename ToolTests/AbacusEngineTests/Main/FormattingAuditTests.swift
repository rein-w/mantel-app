import XCTest
import AbacusData
@testable import AbacusEngine

/// How numbers, money and times are rounded and written.
final class FormattingAuditTests: XCTestCase {
    private func plain(_ line: String) -> String {
        Engine.evaluate(line, settings: Fixture.settings()).lines[0].plain
    }

    // MARK: Halves

    func testHalvesOfMoneyRoundAwayFromZero() {
        check([
            ("$10.25 / 2", "$5.13"), ("$74.50 / 4", "$18.63"), ("$12.50 * 0.25", "$3.13"),
            ("15% of $8.50", "$1.28"), ("$2.675", "$2.68"), ("$1.15 / 2", "$0.58"), ("$4.35 / 2", "$2.18"),
            ("$1 + 7.5%", "$1.08"), ("10% of $1.15", "$0.12"), ("10% of $1.25", "$0.13"), ("$0.015", "$0.02"),
            ("¥2.5", "¥3"), ("15% of $4.30", "$0.65"), ("$4.30 * 15%", "$0.65"),
            ("10% of $10.05", "$1.01"), ("$10.05 * 10%", "$1.01"), ("17.5% of $7", "$1.23"),
            ("-$0.005", "-$0.01"), ("-$2.675", "-$2.68"), ("$2.674", "$2.67"), ("$2.6749", "$2.67"),
        ])
    }

    func testHalvesOfPlainNumbersRoundAwayFromZero() {
        check([
            ("1/32", "0.0313"), ("-1/32", "-0.0313"), ("2.5 to 0 dp", "3"), ("1.005 to 2 dp", "1.01"),
            ("0.125 to 2 dp", "0.13"), ("round(2.5)", "3"), ("round(-2.5)", "-3"), ("round(1.005; 2)", "1.01"),
            ("round($1.005; 2)", "$1.01"), ("round(1250; -2)", "1,300"), ("round(1249; -2)", "1,200"),
            ("round(0.4)", "0"), ("round(-0.4)", "0"), ("round(4; -2)", "0"), ("round(1234567; 3)", "1,234,567"),
        ])
    }

    func testRoundingIsOnlyForDisplay() {
        XCTAssertEqual(answers("$10 / 3\nprev * 3"), ["$3.33", "$10.00"])
        XCTAssertEqual(answers("$0.005\nprev * 2"), ["$0.01", "$0.01"])
    }

    func testFloorAndCeilIgnoreBinaryNoise() {
        check([
            ("floor(4.35 * 100)", "435"), ("floor(0.57 * 100)", "57"), ("ceil(1.1 * 100)", "110"),
            ("floor(2.999999)", "2"), ("ceil(2.000001)", "3"), ("floor(-2.5)", "-3"), ("ceil(-2.5)", "-2"),
            ("floor(-1.1 * 100)", "-110"), ("floor(99999999999999.99)", "99,999,999,999,999"),
        ])
    }

    // MARK: Small and large

    func testSmallNumbersKeepThreeDigits() {
        check([
            ("1/7000", "0.000143"), ("3/40000", "0.000075"), ("0.00005", "0.00005"), ("0.00095", "0.00095"),
            ("1/30000", "0.0000333"), ("0.0123", "0.0123"), ("0.0012", "0.0012"), ("0.00123", "0.0012"),
            ("0.0009996", "0.001"), ("-1/7000", "-0.000143"), ("1 m / 7000", "0.000143 m"), ("0.00095%", "0.00095%"),
            ("0.00000001 m", "0.00000001 m"), ("0.0000000123456 m", "0.0000000123 m"),
            ("1e-20", "1e-20"), ("6.626e-34", "6.626e-34"), ("1e-323", "1e-323"), ("5e-324", "5e-324"),
            ("1/7000 to 2 dp", "0.00"),
        ])
        check([("1/70", "0.0143"), ("1/7", "0.14")], Fixture.settings(precision: 2))
    }

    func testWholeNumbersAreExactUpToTheLimit() {
        check([
            ("1e15 + 1", "1,000,000,000,000,001"), ("1234567890123456", "1,234,567,890,123,456"),
            ("2^53", "9,007,199,254,740,992"), ("-2^53", "-9,007,199,254,740,992"),
            ("18!", "6,402,373,705,728,000"), ("1e15", "1,000,000,000,000,000"),
            ("$1234567890123456", "$1,234,567,890,123,456.00"),
            ("2^64", "1.8447e19"), ("1e16", "1e16"), ("1e300", "1e300"), ("2^60 in sci", "1.1529e18"),
            ("¥12345678901234567890", "¥1.23e19"),
        ])
    }

    func testNoInventedDigits() {
        check([
            ("1e15 / 3", "333,333,333,333,333.3"), ("12345678901234.56", "12,345,678,901,234.56"),
            ("$12345678901234.56", "$12,345,678,901,234.56"), ("1/3 to 15 dp", "0.333333333333333"),
            ("2.5 to 15 dp", "2.500000000000000"), ("34.1 * 3 to 13 dp", "102.300000000000"),
            // The same double as ….98: the last cent is not known, so it is not shown.
            ("99999999999999.99", "100,000,000,000,000"),
        ])
        check([("1234567.891", "1,234,567.891"), ("0.1 + 0.2", "0.3"), ("4.35 * 100", "435")], Fixture.settings(precision: 10))
        check([("1 in sci", "1e0"), ("4.35 * 100 in sci", "4.35e2"), ("-9.99999 in sci", "-1e1")])
    }

    func testPlainNumberReadsBackAsTheSameNumber() {
        XCTAssertEqual(plain("1234567.891"), "1234567.891")
        XCTAssertEqual(plain("1e300"), "1e+300")
        XCTAssertEqual(plain("4.35 * 100"), "435")
        XCTAssertEqual(plain("0.1 + 0.2"), "0.3")
        XCTAssertEqual(plain("0.00005"), "0.00005")
        XCTAssertEqual(plain("2^53"), "9007199254740992")
        XCTAssertEqual(plain("$2.675"), "2.675")
        XCTAssertEqual(plain("-0.5"), "-0.5")
        for text in ["1/3", "2/3", "pi", "1e15 / 3", "99999999999999.99", "1/7000", "2^64", "1e-20 / 3", "sqrt(2)"] {
            guard case .quantity(let q)? = Engine.evaluate(text, settings: Fixture.settings()).records[0].value else { return XCTFail(text) }
            XCTAssertEqual(Double(plain(text)), q.value, text)
        }
    }

    func testTooManyDecimalPlacesIsSaid() {
        check([("pi to 16 dp", "ERR: At most 15 decimal places"), ("pi to 40 decimal places", "ERR: At most 15 decimal places"),
               ("pi to 15 dp", "3.14159265358979"), ("pi to 4 dp", "3.1416")])
    }

    // MARK: Money

    func testMoneyThatIsNotZeroDoesNotReadAsZero() {
        check([
            ("$3 / 1000", "$0.003"), ("-$3 / 1000", "-$0.003"), ("$0.001234", "$0.0012"), ("$0.0062", "$0.0062"),
            ("1 JPY in USD", "$0.0067"), ("¥0.3", "¥0.3"), ("$0", "$0.00"), ("$0.01", "$0.01"), ("$0.0149", "$0.01"),
            ("$1e-30", "$1e-30"), ("$3 / 1000 to 2 dp", "$0.00"),
        ])
        check([("1 JPY in USD", "0.0067 USD")], Fixture.settings(dollar: "AUD"))
    }

    func testPricesPerUnit() {
        check([
            ("$0.002/g", "$0.002/g"), ("$1.899/L", "$1.899/L"), ("$30/h", "$30.00/h"), ("$1.5/L", "$1.50/L"),
            ("$1234.567/h", "$1,234.57/h"), ("$12.345/h", "$12.35/h"), ("$20 / 3 h", "$6.67/h"), ("$1 / 3 h", "$0.3333/h"),
            ("$0.5/L", "$0.50/L"), ("¥150.5/L", "¥150.5/L"), ("-$1.899/L", "-$1.899/L"),
        ])
    }

    func testCurrencyDecimalsComeFromTheCatalog() {
        // Right for whatever the catalog says: it is where the number of decimals is kept.
        let written = [0: "1 KWD", 2: "1.23 KWD", 3: "1.235 KWD"]
        let decimals = CurrencyCatalog.shared.info(code: "KWD")?.decimals ?? -1
        XCTAssertEqual(answer("1.23456 KWD"), written[decimals])
        check([("1.5 JPY", "¥2"), ("1.5 EUR", "€1.50")])
    }

    // MARK: Hex, binary and octal

    func testOnlyWholeNumbersInHex() {
        check([
            ("255.5 in hex", "ERR: Only whole numbers can be shown in hex"),
            ("0.5 in hex", "ERR: Only whole numbers can be shown in hex"),
            ("1/3 in hex", "ERR: Only whole numbers can be shown in hex"),
            ("2.5 in binary", "ERR: Only whole numbers can be shown in binary"),
            ("2.5 in octal", "ERR: Only whole numbers can be shown in octal"),
            ("2^64 in hex", "ERR: That number is too large to show in hex"),
            ("1e300 in binary", "ERR: That number is too large to show in binary"),
            ("255 in hex", "0xFF"), ("-255 in hex", "-0xFF"), ("0 in hex", "0x0"), ("4.35 * 100 in hex", "0x1B3"),
            ("2^63 in hex", "0x8000000000000000"), ("10 in binary", "0b1010"), ("8 in octal", "0o10"),
        ])
    }

    // MARK: Units

    func testUnitNameFollowsTheShownNumber() {
        check([
            ("0.9999999 day", "1 day"), ("1.00001 days", "1 day"), ("1 day", "1 day"), ("-1 day", "-1 day"),
            ("0 days", "0 days"), ("1.5 days", "1.5 days"), ("10 days", "10 days"), ("1 day to 2 dp", "1.00 day"),
            ("24 px in rem", "1.5 rem"), ("24 px in em", "1.5 em"), ("2 rem in px", "32 px"),
        ])
    }

    // MARK: Times

    func testSecondsAreShownWhenThereAreAny() {
        check([
            ("9am + 30 secs", "9:00:30 AM"), ("23:59:59", "11:59:59 PM"), ("9:00:30 + 45 seconds", "9:01:15 AM"),
            ("9am", "9:00 AM"), ("9am + 0.35 min", "9:00:21 AM"), ("9am + 60 secs", "9:01 AM"),
        ])
        var british = Fixture.settings(locale: "en_GB")
        check([("9am + 30 secs", "09:00:30")], british)
        // The running clock does not grow seconds; a time of day still does.
        british.now = Fixture.now.addingTimeInterval(17.4321)
        check([("now", "12:00"), ("now + 2 hours", "14:00"), ("9am + 30 secs", "09:00:30")], british)
    }

    func testDistantTimesShowTheirDate() {
        let british = Fixture.settings(locale: "en_GB")
        check([
            ("11pm + 200 hours", "Fri, 1 Jan 2027 07:00"), ("11pm + 10 hours", "Thu 09:00"),
            ("11pm + 144 hours", "Tue 23:00"), ("11pm + 168 hours", "Wed, 30 Dec 2026 23:00"),
            ("11pm - 200 hours", "Tue, 15 Dec 2026 15:00"),
        ], british)
    }

    // MARK: The helper itself

    /// Every half-cent below $200, held as the nearest double and as a few noisy sums.
    func testEveryHalfCentRoundsUp() {
        for n in stride(from: 5, to: 200_000, by: 10) {
            let expected = Double(n / 10 + 1) / 100
            for x in [Double(n) / 1000, Double(n) * 0.001, Double(n) / 10 * 0.01, Double(n) / 7 * 7 / 1000] {
                XCTAssertEqual(DecimalRounding.rounded(x, places: 2), expected, "\(n)")
                XCTAssertEqual(DecimalRounding.rounded(-x, places: 2), -expected, "\(n)")
            }
        }
    }

    func testDecimalTextMatchesTheDouble() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<20_000 {
            let x = Double(Int64.random(in: -999_999_999_999_999...999_999_999_999_999, using: &random)) / pow(10, Double(Int.random(in: 0...20, using: &random)))
            let d = DecimalNumber(x)
            XCTAssertEqual(d.double, x)
            XCTAssertEqual(Double(d.text()), x)
            XCTAssertEqual(Double(d.scientificText(decimals: 14)), x)
        }
        XCTAssertEqual(DecimalRounding.rounded(.infinity, places: 2), .infinity)
        XCTAssertTrue(DecimalRounding.rounded(.nan, places: 2).isNaN)
        XCTAssertEqual(DecimalNumber(.greatestFiniteMagnitude).scientificText(decimals: 4), "1.7977e308")
        XCTAssertEqual(DecimalNumber(1e-300).rounded(toPlaces: 2).double, 0)
    }

    func testTheDecimalPlacesSettingWinsUnlessItWouldShowZero() {
        check([("7/3", "2"), ("12.5", "13"), ("0.3", "0.3"), ("0.6", "1")], Fixture.settings(precision: 0))
        check([("7/3", "2.33"), ("0.567", "0.57"), ("0.0567", "0.0567")], Fixture.settings(precision: 2))
        check([("1/7000", "0.000143"), ("0.0123", "0.0123")])
    }
}
