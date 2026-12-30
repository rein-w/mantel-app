import XCTest
import AbacusData
@testable import AbacusEngine

/// The unit and money forms people really type: "5 in", 5'10", "2h 30m", "$5K", "50c", "US $100",
/// "$30 an hour", "split 4 ways". Each has one plain meaning; anything else keeps no answer.
final class WordingAuditTests: XCTestCase {
    private func checkNone(_ lines: [String], file: StaticString = #filePath, line: UInt = #line) {
        check(lines.map { ($0, "") }, file: file, line: line)
    }

    // MARK: W1 "in" as inches

    func testInAsInches() {
        check([
            ("5 in in cm", "12.7 cm"), ("12 in in ft", "1 ft"), ("1 ft + 6 in", "1.5 ft"), ("3 ft - 36 in", "0 ft"),
            ("5 ft 10 in in cm", "177.8 cm"), ("1 ft 6 in", "18 in"), ("32 in to cm", "81.28 cm"), ("1 m in in", "39.3701 in"),
            ("2 ft in in", "24 in"), ("8.5 in x 11 in", "93.5 in²"), ("8.5 in * 11 in", "93.5 in²"), ("5 in", "5 in"),
            ("(5 in + 3 in) in cm", "20.32 cm"), ("6 in wide", "6 in"), ("average of 5 in and 10 in", "7.5 in"),
            ("$4/in * 10 in", "$40.00"), ("$4 per in * 10 in", "$40.00"), ("10 sq in in sq cm", "64.516 cm²"),
            ("60 in/s in m/s", "1.524 m/s"), ("3/4 in in mm", "19.05 mm"),
            ("Shelf: 32 in to cm", "81.28 cm"), ("5 in + 1 cm in cm", "13.7 cm"),
        ])
        // Still the conversion word.
        check([
            ("5 in cm", "5 cm"), ("5 in km", "5 km"), ("5 people in hex", "0x5"), ("255 in hex", "0xFF"), ("bought 3 in march", "3"),
            ("5 km in a bag", "5 km"), ("$10 in EUR", "€8.00"), ("0.25 in %", "25%"), ("1/3 in cm", "0.3333 cm"),
        ])
        checkNone(["3 in 1", "6 feet 2 in cm"])
        XCTAssertEqual(answers("box = 20 kg\n60 kg in box"), ["20 kg", "3 box"])
        XCTAssertEqual(answers("x = 4\n5 in x"), ["4", "1.25 x"])
    }

    // MARK: W2 foot and inch marks

    func testFootAndInchMarks() {
        check([
            ("5'10\" in cm", "177.8 cm"), ("6' in cm", "182.88 cm"), ("6'2\"", "74 in"), ("6'2\" in cm", "187.96 cm"),
            ("10\" + 5\" in cm", "38.1 cm"), ("5′10″ in cm", "177.8 cm"), ("5’10” in cm", "177.8 cm"), ("5' 10\" in cm", "177.8 cm"),
            ("5'10 in cm", "177.8 cm"), ("5'10", "70 in"), ("-5'6\" in cm", "-167.64 cm"), ("12' x 10'", "120 ft²"), ("12'x10'", "120 ft²"),
            ("Height: 5'10\" in m", "1.778 m"), ("6'2\" + 2\"", "76 in"), ("10\" in cm", "25.4 cm"),
        ])
        // Quoted text and apostrophes stay text.
        check([("\"Top 10\" list $5", "$5.00"), ("“Top 10” list $5", "$5.00"), ("Bob's lunch $12", "$12.00"), ("'Top ten' list $5", "$5.00")])
        checkNone(["'Top 10' list $5", "the 90's", "5' 10", "'Top 10' list", "‘Top 10’ list"])
    }

    // MARK: W3 time letters

    func testMistypedCurrencies() {
        for typed in ["erus", "eurso", "erous", "dollrs", "dolalrs", "punods", "euroz"] {
            XCTAssertEqual(answer("$20 in \(typed)"), "ERR: Don't know the unit '\(typed)'")
        }
        check([("$20 in purse", "$20.00"), ("$20 in cash", "$20.00"), ("$20 in reserve", "$20.00"), ("$20 in drawer", "$20.00"), ("$20 in escrow", "$20.00"),
               ("$20 in fund", "$20.00")])
    }

    func testMinutesInARun() {
        check([
            ("2h 30m", "150 min"), ("2h 30m in min", "150 min"), ("1h30m", "90 min"), ("1h30m in h", "1.5 h"), ("1h 30m + 45m", "135 min"),
            ("3 h 15 m in min", "195 min"), ("5m30s", "330 s"), ("5m30s in min", "5.5 min"), ("5 m 30 s", "330 s"), ("1h30m20s", "5,420 s"),
            ("1h30", "90 min"), ("1h30 + 15m", "105 min"), ("2h30min", "150 min"), ("8h - 30m", "7.5 h"), ("45m + 1h", "105 min"),
            ("1 h and 30 m", "90 min"), ("2h 30m at $50/hour", "$125.00"), ("-1h 30m", "-90 min"), ("1d 2h 30m in h", "26.5 h"),
            ("6ft2in in cm", "187.96 cm"), ("5lb8oz in oz", "88 oz"), ("1m30cm in cm", "130 cm"),
        ])
        // Clock times: 9:00 plus a length of time.
        XCTAssertEqual(answer("9am + 90m"), answer("9am + 90 min"))
        XCTAssertEqual(answer("9am + 1h 30m"), answer("9am + 90 min"))
        XCTAssertEqual(answer("9am + 8h30"), answer("9am + 510 min"))
        XCTAssertEqual(answer("9am + 1h + 15m"), answer("9am + 75 min"))
        XCTAssertEqual(answer("4:30 - 45m"), answer("4:30 - 45 min"))
        XCTAssertNotEqual(answer("9am + 90m"), "")
        // Otherwise metres.
        check([
            ("5 m", "5 m"), ("30m + 20m", "50 m"), ("5 m / 2 h", "2.5 m/h"), ("10 m/s * 5 s", "50 m"), ("1 km + 300 m", "1.3 km"),
            ("100 m in km", "0.1 km"), ("6ft2 in m2", "0.5574 m²"),
        ])
        checkNone(["5 m 30", "5m30", "100 m 10 s", "2d20"])
        XCTAssertEqual(answers("m = 3\n2h + 5\n30 m"), ["3", "7 h", "90"])
    }

    // MARK: W4 mixed quantities

    func testMixedQuantities() {
        check([
            ("-1 h 30 min", "-90 min"), ("6 ft 2 in", "74 in"), ("5 lb 8 oz", "88 oz"), ("1 m 20 cm", "120 cm"), ("5 km + 1 ft 6 in", "5.0005 km"),
        ])
        checkNone(["6 ft 2", "3 km 2 km", "1 cm 2 m", "1 h 30", "5 kg 200"])
    }

    // MARK: W5 unknown targets and arrows

    func testUnknownTargets() {
        check([
            ("5 km in smoots", "ERR: Don't know the unit 'smoots'"), ("5 km in kilometrs", "ERR: Don't know the unit 'kilometrs'"),
            ("5 kg to lbz", "ERR: Don't know the unit 'lbz'"), ("$100 in XYZ", "ERR: Don't know the unit 'XYZ'"),
            ("100 USD in xau", "ERR: No exchange rate for XAU"), ("$100 to eurs", "ERR: Don't know the unit 'eurs'"),
            ("2 h in minuts", "ERR: Don't know the unit 'minuts'"), ("5 km -> smoots", "ERR: Don't know the unit 'smoots'"),
            ("5 km + 2 km in smoots", "ERR: Don't know the unit 'smoots'"),
            ("70 kg in st and lb", "ERR: Convert to one unit at a time"),
            ("100 minutes in hours and minutes", "ERR: Convert to one unit at a time"),
        ])
        // Ordinary words are not units.
        check([
            ("$50 in cash", "$50.00"), ("3 km to school", "3 km"), ("2 h in traffic", "2 h"), ("$20 to Bob", "$20.00"), ("$20 to bob", "$20.00"),
            ("$50 in all", "$50.00"), ("$50 in total", "$50.00"), ("5 kg in total", "5 kg"), ("$300 in rent", "$300.00"), ("3 days in Paris", "3 days"),
            ("5 km in a bag", "5 km"), ("Paid $50 in March", "$50.00"), ("$500 to spend", "$500.00"), ("3 weeks in hospital", "3 weeks"),
            ("10 km to go", "10 km"), ("5 km run in miles", "3.1069 mi"),
        ])
        check([("5 kg -> lb", "11.0231 lb"), ("5 kg → lb", "11.0231 lb"), ("100 USD -> EUR", "€80.00"), ("5 kg->lb", "11.0231 lb"), ("0.5 → %", "50%")])
        checkNone(["Step 1 -> 5"])
    }

    func testUnitsInAnAmount() {
        check([
            ("how many cm in 2 inches", "5.08 cm"), ("miles in 10 km", "6.2137 mi"), ("how many feet in a mile", "5,280 ft"),
            ("How many minutes are in 2 h", "120 min"), ("how many in in 1 ft", "12 in"), ("cm in 5 ft 10 in", "177.8 cm"),
            ("how many euros in $10", "€8.00"), ("how many kg in 5 km", "ERR: Can't convert km to kg"),
            ("Miles in 10 km race", "10 km"), ("how many cm in 2 inches + 1 cm", "6.08 cm"),
        ])
    }

    // MARK: W6 squared and cubed

    func testSquaredUnits() {
        check([
            ("9.8 m/s² * 2 s", "19.6 m/s"), ("9.8 m/s2 * 2 s", "19.6 m/s"), ("9.8 m/s^2 * 2 s", "19.6 m/s"), ("10 s²", "10 s²"),
            ("9.8 m/s squared * 2 s", "19.6 m/s"), ("5 sq.m in sq.ft", "53.8196 ft²"), ("5 sq. m in sq. ft", "53.8196 ft²"),
            ("5 m sq in ft sq", "53.8196 ft²"), ("5 metres sq", "5 m²"), ("5 cu.m in L", "5,000 L"), ("5 kg/m³", "5 kg/m³"),
            ("5 kg * 9.8 m/s² in N", "49 N"), ("5 m²", "5 m²"), ("5 m squared", "5 m²"), ("20 W/m²", "20 W/m²"),
        ])
    }

    // MARK: W7 "by"

    func testAByB() {
        check([
            ("12 ft by 10 ft", "120 ft²"), ("2 m by 3 m by 4 m", "24 m³"), ("12' by 10'", "120 ft²"), ("4 in by 6 in", "24 in²"),
            ("Room: 3.5 m by 4 m", "14 m²"), ("12 ft by 10 ft 6 in in sq ft", "126 ft²"), ("2 * 3 m by 4 m", "24 m²"),
        ])
        checkNone(["3 by 4", "12 by 10 ft", "5 km by 2 h", "10 ft by 5"])
    }

    // MARK: W8 fractions in front of a unit

    func testFractionsOfAUnit() {
        check([
            ("1/2 cup", "0.5 cups"), ("1/2 cup in ml", "118.2941 mL"), ("3/4 inch in mm", "19.05 mm"), ("1 1/2 cups in ml", "354.8824 mL"),
            ("1 1/2 inches in mm", "38.1 mm"), ("1/2 cup sugar", "0.5 cups"), ("2/3 cup + 1/3 cup", "1 cup"), ("1/2 kg + 200 g", "0.7 kg"),
            ("-1 1/2 h in min", "-90 min"), ("1/2 m^2", "0.5 m²"), ("3/2 cups", "1.5 cups"), ("2 * 1/2 cup", "1 cup"),
            ("100 km / 2 h", "50 km/h"), ("12/4 + 1", "4"), ("1 / 2 h", "0.5/h"),
        ])
        check([("1 1/2 cups in ml", "375 mL"), ("1/2 cup in ml", "125 mL")], Fixture.settings(locale: "en_AU"))
        checkNone(["100/2 h", "Unit 5/12 King St", "24/7 support", "1/2-3/4 cup"])
    }

    // MARK: W9 money scales

    func testMoneyScales() {
        check([
            ("$5K", "$5,000.00"), ("$5K + $2m", "$2,005,000.00"), ("$100K * 2", "$200,000.00"), ("$5B", "$5,000,000,000.00"),
            ("$1.5m", "$1,500,000.00"), ("$1.5B", "$1,500,000,000.00"), ("$1.5 mil", "$1,500,000.00"), ("$2MM", "$2,000,000.00"),
            ("$3bn", "$3,000,000,000.00"), ("$3 bn", "$3,000,000,000.00"), ("$100K salary", "$100,000.00"), ("5K AUD", "5,000.00 AUD"),
            ("1.5M USD", "$1,500,000.00"), ("2m AUD", "2,000,000.00 AUD"), ("€5K", "€5,000.00"), ("A$5K", "5,000.00 AUD"),
            ("USD 5K", "$5,000.00"), ("5K €", "€5,000.00"), ("$5k/month * 2 months", "$10,000.00"), ("$1T", "$1,000,000,000,000.00"),
            ("100K", "100 K"), ("5 m", "5 m"), ("5 B", "5 B"), ("5K + 3K", "8 K"), ("$2 million", "$2,000,000.00"),
        ])
        checkNone(["$5 K-mart 2"])
    }

    // MARK: W10 cents

    func testCents() {
        check([
            ("$1 + 50c", "$1.50"), ("$1.50 + 75 cents", "$2.25"), ("$2 - 50c", "$1.50"), ("150 cents in $", "$1.50"), ("99¢", "$0.99"),
            ("50c + $1", "$1.50"), ("1 cent", "$0.01"), ("50c in $", "$0.50"), ("3 * 50 cents", "$1.50"), ("30 cents/kWh * 300 kWh", "$90.00"),
            ("99¢ * 3", "$2.97"), ("€1 + 50c", "€1.50"), ("US$1 + 50c", "$1.50"), ("50 cents each", "$0.50"),
            ("$1 + 50c + 20c", "$1.70"), ("3 apples 50 cents each", "$1.50"),
        ])
        check([("$1 + 50c", "$1.50"), ("99¢", "$0.99")], Fixture.settings(dollar: "AUD"))
        checkNone(["£1 + 50c", "50c"])
    }

    // MARK: W11 "per" and a noun

    func testCentsFollowTheCurrencyOfTheLine() {
        // The default dollar is the US dollar here, so Canada and Australia show the difference.
        check([("$100 CA + 50c", "100.50 CAD"), ("CA $100 + 50c", "100.50 CAD"), ("CAD $100 + 50c", "100.50 CAD"),
               ("$100 CAD + 50c", "100.50 CAD"), ("A$2 + 50c", "2.50 AUD"), ("$1 + 50c", "$1.50"), ("100 Canadian dollars + 50 cents", "100.50 CAD"),
               ("$90 split three ways", "$30.00")])
    }

    func testDoubtfulFormsStayQuiet() {
        checkNone(["Score 45:30", "Ratio 100:30"])
        check([("Hours: 38:30", "38:30"), ("60 kg in box", "60 kg"), ("100 pounds in pounds", "100 lb"), ("10 c in k", "283.15 K"),
               ("$20 per hour per person * 3 hours", "$60.00")])
    }

    func testPerNoun() {
        check([
            ("$100 per person * 4", "$400.00"), ("$100 per night x 3", "$300.00"), ("$15/ticket * 4", "$60.00"), ("4 * $15/ticket", "$60.00"),
            ("$100 per person + 10%", "$110.00"), ("$100 per person", "$100.00"), ("$12 per dozen * 24", "$24.00"), ("24 * $12 per dozen", "$24.00"),
            ("$12 per dozen", "$12.00"), ("$12/dozen * 6", "$6.00"), ("$100 per person * 4 + $20", "$420.00"), ("$100 per person + $20 per person", "$120.00"),
            ("$20 + $100 per person * 4", "$420.00"), ("$5 per hundred * 300", "$15.00"),
            ("$30 an hour * 8 hours", "$240.00"), ("$60,000 a year in $ per month", "$5,000.00/month"), ("$30 an hour", "$30.00/h"),
            ("$20 a week * 4 weeks", "$80.00"), ("$3 a kg * 5 kg", "$15.00"), ("$30 per hour", "$30.00/h"), ("$100 per night * 3 nights", "$300.00"),
            ("$100 / 4 h", "$25.00/h"), ("8 slices per pizza * 3", "24"),
        ])
        checkNone(["$100 per person + $20", "$20 + $100 per person", "$100 per person - $20", "$100 per person + $20 per night",
                   "5 / y", "$100 / discount", "$12 per dozen + $1"])
        check([("$30 per hour in EUR", "€24.00/h"), ("$2/L in EUR", "€1.60/L")])
    }

    // MARK: W12 splitting

    func testSplitting() {
        check([
            ("$100 split 4 ways", "$25.00"), ("$100 split 4", "$25.00"), ("$100 split between 4", "$25.00"), ("$100 split between 4 people", "$25.00"),
            ("$100 divided between 4", "$25.00"), ("$100 split by 4", "$25.00"), ("$100 split among 4 friends", "$25.00"), ("$100 shared by 4", "$25.00"),
            ("$100 between 4 people", "$25.00"), ("$100 over 4", "$25.00"), ("$80 + 15% tip split 4 ways", "$23.00"), ("$80 + 15% split 4 ways + $5", "$28.00"),
            ("Split $100 between 4", "$25.00"), ("($80 + $20) split 4 ways", "$25.00"), ("$1200 over 12 months", "$100.00/month"),
            ("90 min split 3 ways", "30 min"), ("$100 divided by 4", "$25.00"), ("$20 + $100 divided by 4", "$45.00"), ("Dinner: $100 split 4 ways", "$25.00"),
            ("$15 100 times", "$1,500.00"),
        ])
        checkNone(["$100 split 50/50", "$100 split 60%", "$100 split with 3 friends", "$20 + $100 split 4 ways", "$20 + $100 divided between 4",
                   "$100 between 4 and 6 people", "$100 for 4 people", "$100 between 9am and 5pm", "$100 split 3-4 ways", "$100 split 0.5"])
        check([("$100 split 0 ways", "ERR: Can't divide by zero"), ("$100 over budget", "$100.00"), ("$100 split", "$100.00")])
    }

    // MARK: W13 a code beside "$"

    func testCodeBesideDollar() {
        check([
            ("USD $100", "100.00 USD"), ("US $100", "100.00 USD"), ("USD$100", "100.00 USD"), ("$100 US", "100.00 USD"), ("CAD $30", "30.00 CAD"),
            ("NZD $50", "50.00 NZD"), ("NZ $50", "50.00 NZD"), ("USD $100 in AUD", "$150.00"), ("CN¥100", "100.00 CNY"), ("AUD $5", "$5.00"),
            ("Hotel: US $100", "100.00 USD"), ("Lunch USD $100", "100.00 USD"), ("2 * US $100", "200.00 USD"), ("US $100 in AUD", "$150.00"),
            ("$30 CAD", "30.00 CAD"), ("$100 US in AUD", "$150.00"), ("Flight to NZ $500", "$500.00"), ("US $5K", "5,000.00 USD"),
        ], Fixture.settings(dollar: "AUD"))
        check([("EUR $50", ""), ("Flight NZ $500", "")], Fixture.settings(dollar: "AUD"))
        check([
            ("$-1.50", "-$1.50"), ("$ -20", "-$20.00"), ("$+20", "$20.00"), ("$(5+5)", "$10.00"), ("$ (5+5)", "$10.00"), ("$-5 + $10", "$5.00"),
            ("$−5", "-$5.00"), ("€-5", "-€5.00"), ("-$5", "-$5.00"),
            ("100 元", "100.00 CNY"), ("100元", "100.00 CNY"), ("元100", "100.00 CNY"), ("100円", "¥100"), ("円100", "¥100"), ("100 zł", "zł100.00"),
            ("100zł", "zł100.00"), ("Ξ1", "Ξ1"), ("1 Ξ", "Ξ1"), ("a$5", "5.00 AUD"),
        ])
    }

    // MARK: W14 codes and everyday words

    func testCodesInAnyCase() {
        var s = Fixture.settings()
        s.rates = RateTable(date: Fixture.now, rates: ["USD": 1, "GBP": 0.5, "RUB": 100, "TRY": 40, "ZAR": 20, "KRW": 1000, "ALL": 80, "BRL": 5], isBundled: true)
        check([
            ("100 rub in usd", "$1.00"), ("100 try in usd", "$2.50"), ("100 Try in USD", "$2.50"), ("$50 in try", "₺2,000.00"), ("100 usd to rub", "₽10,000.00"),
            ("$1 + 100 rub in usd", "$2.00"),
            ("100 pounds in USD", "$200.00"), ("$100 in pounds", "£50.00"), ("5 pounds + £3", "£8.00"), ("£3 + 5 pounds", "£8.00"),
            ("100 pounds", "100 lb"), ("100 pounds in kg", "45.3592 kg"), ("5 pounds * $3/lb", "$15.00"), ("10 pounds at $5/lb", "$50.00"),
            ("5 pounds + 3 kg", "11.6139 lb"), ("$5/lb in $/pound", "$5.00/lb"), ("$20 in quid", "£10.00"), ("5 quid", "£5.00"),
            ("100 won in USD", "$0.10"), ("100 won", "₩100"), ("20 rand", "20.00 ZAR"), ("20 rand + $1", "40.00 ZAR"), ("20 rand for lunch", "20.00 ZAR"),
            ("we won 3 games", "3"), ("5 real problems", "5"), ("rand 5", "5"), ("we tried 3 try", "3"), ("10 dollars for lunch", "$10.00"),
            ("$100 in real terms", "$100.00"), ("$20 to bob", "$20.00"), ("$20 in all", "$20.00"),
        ], s)
        check([("5 cup in usd", "ERR: Can't convert cup to USD")], s)
    }

    // MARK: W15 lower-case temperatures

    func testLowerCaseTemperatures() {
        check([
            ("10 c in f", "50 °F"), ("50 f to c", "10 °C"), ("30° C in F", "86 °F"), ("30 ° C in F", "86 °F"), ("20 °c in f", "68 °F"),
            ("10 c in F", "50 °F"), ("10 C in f", "50 °F"), ("20c in f", "68 °F"), ("20 °c", "20 °C"), ("90° in rad", "1.5708 rad"),
            ("300 K in c", "26.85 °C"),
        ])
        // Alone they are only letters.
        check([("10 c", "10"), ("5 c in h", "ERR: Don't know the unit 'c'")])
    }

    // MARK: W16 money times money

    func testMoneyTimesMoney() {
        let message = "ERR: Can't multiply two amounts of money"
        check([
            ("$10 * $3", message), ("$10 * €3", message), ("$5^2", message), ("$30/hour * $5", message), ("$10 / $2", "5"),
            ("$10 * 3", "$30.00"), ("$10 at $2", "5"), ("250 EUR * 1.08 USD per EUR", "$270.00"),
        ])
    }

    // MARK: W17 clock sums

    /// A clock sum counts in hours as soon as another unit joins it, never in the seconds behind it.
    func testClockSumsWithOtherUnits() {
        check([("30:15 * $20/h", "$605.00"), ("30:15 at $20/h", "$605.00"), ("30:15 * $20", "$605.00 h"), ("(12:30 + 14:00) * $20", "$530.00 h"),
               ("$605 / 30:15", "$20.00/h"), ("100 km / 25:00", "4 km/h"), ("38:30 per week", "38.5 h/week"), ("30:15 * 2", "60:30")])
    }

    func testClockSums() {
        check([
            ("30:15 + 12:30", "42:45"), ("12:30 + 30:15", "42:45"), ("25:00 + 1:00", "26:00"), ("30:15 - 12:30", "17:45"), ("30:15", "30:15"),
            ("average of 1:30 and 2:30", "2:00"), ("sum(1:30; 2:30)", "4:00"), ("100:00 in days", "4.1667 days"), ("1:30 + 0:45", "2:15"),
            ("30:15 * 2", "60:30"), ("30:15 + 90 min", "31:45"), ("average of 30:00 and 20:00", "25:00"),
        ])
        checkNone(["16:9", "30:75", "average of 1 Jan 2027 and 3 Jan 2027"])
        XCTAssertEqual(answers("30:15\n31:30\ntotal").last, "61:45")
        XCTAssertEqual(answers("30:15\n12:30\ntotal").last, "ERR: Can't add times of day and lengths of time")
    }

    // MARK: Whole notes

    func testCachedAnswersMatch() {
        let notes = [
            "2h 30m\nm = 3\n2h 30m", "5 in in cm\n$5K\n99¢", "$1 + 50c\nc = 2\n$1 + 50c", "10 c in f\nf = 3\n10 c in f", "$100 split 4 ways\n+ $5",
        ]
        for _ in 0..<2 {
            for note in notes {
                let cached = Engine.evaluate(note, settings: Fixture.settings(), useCache: true)
                let fresh = Engine.evaluate(note, settings: Fixture.settings(), useCache: false)
                XCTAssertEqual(cached.lines.map(describe), fresh.lines.map(describe), note)
            }
        }
    }

    /// The colours must cover exactly what was typed.
    func testSpansOfSplitWords() {
        for source in ["1h30m", "6ft2in in cm", "5'10\" in cm", "5 kg -> lb", "100zł", "30° C in F", "1 1/2 cups", "$5K", "CN¥100"] {
            let line = Engine.evaluate(source, settings: Fixture.settings()).lines[0]
            let joined = line.spans.map { (line.source as NSString).substring(with: $0.range) }.joined()
            XCTAssertEqual(joined.filter { $0 != " " }, source.filter { $0 != " " }, source)
        }
    }
}
