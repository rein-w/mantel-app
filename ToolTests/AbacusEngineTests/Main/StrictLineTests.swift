import XCTest
import AbacusData
@testable import AbacusEngine

/// A line gets an answer only when everything on it that means something was used. Unrelated
/// numbers are never combined, and a missing answer is better than a wrong one.
final class StrictLineTests: XCTestCase {
    /// Lines that must have no answer and no message.
    private func checkNone(_ lines: [String], file: StaticString = #filePath, line: UInt = #line) {
        check(lines.map { ($0, "") }, file: file, line: line)
    }

    func testEverydayLinesKeepTheirAnswers() {
        check([
            ("Lunch: 12 + 6", "18"),
            ("Lunch 12 + 6", "18"),
            ("Lunch 12 - 5", "7"),
            ("Flights $420 * 2", "$840.00"),
            ("Hotel 3 * 135", "405"),
            ("Price: $6 times 5", "$30.00"),
            ("Fee: 8 GBP in Euro", "€12.80"),
            ("Train tickets: $84.50", "$84.50"),
            ("Two nights: 2 * $129", "$258.00"),
            ("Dinner: $62 + 15%", "$71.30"),
            ("$45 + 18% tip", "$53.10"),
            ("$80 + 20% tip", "$96.00"),
            ("Coffee $4 + tip $1", "$5.00"),
            ("5 apples * 2", "10"),
            ("2 adults + 3 kids", "5"),
            ("3 nights * $135", "$405.00"),
            ("(2 adults + 3 kids) * $10", "$50.00"),
            ("Taxi 45", "45"),
            ("Version 2.1", "2.1"),
            ("Ticket #1234 $50", "$50.00"),
            ("Rent for March 1200", "1,200"),
            ("Dinner (with Bob) 50", "50"),
            ("Fish & chips $12", "$12.00"),
            ("Disney Plus $12.99", "$12.99"),
            ("5 km run in miles", "3.1069 mi"),
            ("[x] 5 kg", "5 kg"),
            ("5 + 5 =", "10"),
            ("12 * 4 = 48", "48"),
        ])
    }

    // MARK: R1 and R4: nothing left over, nothing combined without an operator

    func testUnrelatedNumbersAreNotCombined() {
        checkNone([
            "Room 204 costs $180", "Invoice 1042 $300", "Q4 2026 revenue $1.2M", "2026 budget $5000", "In 2025 I paid $300",
            "Jan 2026 rent $1200", "March 5 rent $1200", "Model 3 costs $40000", "iPhone 15 $1200", "Windows 11 licence $199",
            "Level 3 parking $25", "Size 10 shoes $89", "Lot 7 sold $450000", "No. 5 $30", "3D printer $300", "5G plan $60",
            "7-Eleven $12", "Dinner with 4 friends $120", "Uber $23.50 #travel 2 people", "3 for $10", "2 tickets $30 3 drinks $8",
            "3 nights $120", "3 days 4 nights", "3 km 2 km", "1 cm 2 m", "$40 per person 3 people", "3 kg $5/kg", "5 apples 3 pears",
            "Flight 370 to Paris $420", "Table 5 ordered 3 beers $8 each", "Paid rent on 5 March $1200", "Lunch 12pm $15",
            "Dinner $50 (2 people)", "Dinner (2 people) $50", "Milk $4 (2 L)", "'Top 10' list $5", "5 to 10", "3 by 4",
            "3 nights + $40", "500 blorp + 2 mg",
        ])
    }

    func testBrokenSumsHaveNoAnswer() {
        checkNone([
            "2 */ 3", "2 + 3) * 4", "10 / 2 3", "5. + 1", "1,5 + 1", "1000,000", "1.234,56", "Milk 3,50", "Milk.....3.50", "5 % 3",
            "3!!", "0b102", "0xG", "5 ± 2", "2 +", "255 in base 2",
        ])
    }

    func testWordsThatWouldChangeTheFigure() {
        checkNone([
            "half 90", "1 and a half hours", "exp 1",
            "2x Milk 3.50",
            "4th root of 81",
            "average of 2 + 2 and 6", "midpoint between 5 and 10 and 15", "remainder of 10 + 7 divided by 5",
        ])
        check([("Half board 120", "120"), ("Ran 5 times", "5"), ("half of 90", "45")])
    }

    func testStandardNotationMultiplies() {
        check([
            ("2(3+4)", "14"), ("6 (3)", "18"), ("(2)(3)", "6"), ("(2+3)4", "20"), ("(1+2)3 + 1", "10"), ("sqrt(16)3", "12"),
            ("2 pi", "6.2832"), ("2 e", "5.4366"), ("pi 3^2", "28.2743"), ("4/3 pi 3^3", "113.0973"),
            // Multiplying without a sign ranks with "/", left to right.
            ("6/2(1+2)", "9"), ("1/2 (10)", "5"), ("1/2 pi", "1.5708"), ("100 / 5 * 2", "40"),
            ("1 m 20 cm", "120 cm"), ("1 hour 20 minutes", "80 min"), ("2 weeks 3 days", "17 days"), ("1 h 20 min 30 s", "4,830 s"),
            ("1 hour and 20 minutes", "80 min"), ("-1 h 30 min", "-90 min"),
        ])
    }

    // MARK: R2 labels

    func testLabels() {
        check([
            ("Room 204: $180", "$180.00"),
            ("Coffee - $4.50", "$4.50"),
            ("Coffee – $4.50", "$4.50"),
            ("Coffee - large - $4.50", "$4.50"),
            ("Lunch - 12", "12"),
            ("Jan - Mar 300", "300"),
            ("Balance -50", "-50"),
            ("e-bike 500", "500"),
            ("Vitamin e - 500", "500"),
        ])
        checkNone(["Day 1 - 3 hours", "Week 1 - $500", "Week 1 - 500", "1 - Milk 3.50", "COVID-19", "5-star hotel 200"])
        XCTAssertEqual(answers("Coffee - $4.50\nTea - $3\ntotal"), ["$4.50", "$3.00", "$7.50"])
    }

    // MARK: R3 list markers

    func testNumberedLists() {
        XCTAssertEqual(answers("1. Milk 3.50\n2. Bread 4\n3) Eggs 5\n(4) Jam 6\ntotal"), ["3.5", "4", "5", "6", "18.5"])
        check([
            ("1. 2 people * $5", "$10.00"), ("2) (2+3)*4", "20"),
            ("(3) km", "3 km"), ("(3) * 4", "12"), ("(3) 5", ""), ("1.Milk 3", ""), ("2026. Milk 5", ""),
        ])
    }

    func testBulletedListsDoNotCarryOn() {
        XCTAssertEqual(answers("- 2 apples\n- 3 pears\n- 4 eggs\ntotal"), ["2", "3", "4", "9"])
        XCTAssertEqual(answers("Shopping\n* 2 apples\n* 3 pears"), ["", "2", "3"])
        XCTAssertEqual(answers("- Milk 3.50\n- Bread 4\n- 2 Eggs 5\n- 6 pack beer\n- 7\ntotal"), ["3.5", "4", "", "6", "7", "20.5"])
        XCTAssertEqual(answers("- Milk: 3.50\n- 2 eggs\n- [ ] Tea 4"), ["3.5", "2", "4"])
        XCTAssertEqual(answers("• 5 apples\n• 6 pears\n– 7 plums"), ["5", "6", "7"])
        // Below an answer that is not a bullet, "- " and "* " still carry on.
        XCTAssertEqual(answers("1000\n+ 200\n- 10%"), ["1,000", "1,200", "1,080"])
        XCTAssertEqual(answers("5000\n- 1200\n- 300"), ["5,000", "3,800", "3,500"])
        XCTAssertEqual(answers("Budget 500\n* 2"), ["500", "1,000"])
        // A bare "- 200" is a negative number, not an item.
        XCTAssertEqual(answers("- 200\n- 300"), ["-200", "-500"])
        // A line that carries on must be understood as well.
        XCTAssertEqual(answers("1000\n+ 200 and 3\nless 200\nx 3"), ["1,000", "", "", ""])
    }

    // MARK: R5 and R6

    func testCountAndPrice() {
        check([
            ("2 nights at $129", "$258.00"),
            ("4 hours at $50", "$200.00"),
            ("2 weeks at $500", "$1,000.00"),
            ("Milk 2 @ 3.50", "7"),
            ("Milk 2@3.50", "7"),
            ("Paid 3 people $40 each", "$120.00"),
            ("2 tickets $30 each + 3 drinks $8 each", "$84.00"),
            ("3 coffees at $4.50 each", "$13.50"),
            ("3 kg at $5/kg", "$15.00"),
            ("30 hours @ $30/hour", "$900.00"),
            ("1 h 30 min at $50/hour", "$75.00"),
            ("$900 at $30/hour", "30 h"),
            ("100 km at 80 km/h", "1.25 h"),
            ("$900 at $30", "30"),
            ("$40 each", "$40.00"),
            ("$40 per person", "$40.00"),
            ("$40 per person * 3", "$120.00"),
            ("$120/4 people", "$30.00"),
        ])
        checkNone(["100 at 5%", "Dinner for 4 at 7", "4 people at 7pm", "90 min at $50", "1 h 30 min at $50", "5 km at 2 km", "20 °C at $5"])
        XCTAssertEqual(answers("$100\n4 hours at $50\ntotal"), ["$100.00", "$200.00", "$300.00"])
    }

    func testAndAndWithOnlyAddAPercentage() {
        check([
            ("$45 with 18% tip", "$53.10"), ("$200 with 10% GST", "$220.00"), ("$45 and 18% tip", "$53.10"),
            ("average of 5 and 10", "7.5"), ("midpoint between 5 and 10", "7.5"), ("mean of 1 m and 50 cm", "0.75 m"),
            ("days between 3 April 2026 and 12 June 2026", "70 days"),
        ])
        checkNone([
            "Rooms 2 and 3", "Rooms 2 & 3", "Pages 10 and 11", "Team of 5 and budget $2000", "Meeting on 5 March with 3 people",
            "Meeting at 3pm with 4 people", "Call John on 12 June and 3 others",
        ])
        check([("6 & 3", "2")])
    }

    // MARK: R7 and R8

    func testAnOperatorNeedsBothSides() {
        checkNone([
            "y + 1", "100 - discount", "8 * hourly rat", "hourly rat times 8", "hourly rat x 8", "2 * (a + 3)", "5 / y",
            "100 minus discount", "20% of salary", "20% off pric", "Total * 2", "A+ grade 5",
        ])
        check([("Discount 20% off", "20%"), ("$50 / h", "$50.00/h"), ("100 km / 2 h", "50 km/h"), ("10 * -3", "-30"), ("20% off shoes $50", "$40.00")])
    }

    func testRangesAndReferenceNumbers() {
        checkNone([
            "5-10 people", "2-3 days", "24/7 support", "Unit 5/12 King St", "2024-25 season", "2025/26 budget $500",
            "ISBN 978-3-16-148410-0", "score 3-2", "Score: 3-2", "2-for-1 deal $20", "Phone 0412 345 678", "ABN 51 824 753 556",
            "ABN: 51 824 753 556", "192.168.1.1", "5–10 people",
        ])
        check([
            ("10-3", "7"), ("24/7", "3.4286"), ("12/4 + 1", "4"), ("1/3 to 2 dp", "0.33"), ("10-3 #food", "7"), ("sqrt(12-3)", "3"),
            ("12 345 678", "12,345,678"), ("Distance 5 300 km", "5,300 km"), ("half = 1/2", "0.5"), ("5pm - 9am", "8 h"),
        ])
    }

    // MARK: R9 names in labels

    func testNamesInLabels() {
        XCTAssertEqual(answers("rate = 10\nExchange rate 1.5\nInterest rate 5%\n8 * rate\nhourly rate\nrate - 2\nRate paid"),
                       ["10", "1.5", "5%", "80", "10", "8", ""])
        XCTAssertEqual(answers("rent = 1200\nRent paid 3 months\nRent is 900\nPaid 300 for rent\nPaid $300 rent\nrent is what % of 5000"),
                       ["1,200", "3 months", "900", "300", "", "24%"])
        XCTAssertEqual(answers("tax = 10%\nTax return 2025 $300\n$200 with tax\n$200 with 10% tax\ntax on 200\nIncome tax 500\n$200 tax"),
                       ["10%", "", "$220.00", "$220.00", "220", "500", ""])
        XCTAssertEqual(answers("price = 50\nPrice list 2024\n10% off price\nprice 3 + 2"), ["50", "2,024", "45", "5"])
        XCTAssertEqual(answers("nights = 6\nrate = $135\nHotel nights * $135\nnights * rate\nnights at rate\n3 nights\nnights x rate"),
                       ["6", "$135.00", "$810.00", "$810.00", "$810.00", "18", "$810.00"])
        XCTAssertEqual(answers("y = 4\n3 y 2\n5 + y 3\ny (2)"), ["4", "24", "", "8"])
    }

    func testAmbiguousNames() {
        let write = "ERR: Write * to multiply, because x is a name here"
        XCTAssertEqual(answers("x = 3\n3 x 4\n3x + 1\n2 * x"), ["3", write, "10", "6"])
        let brackets = "ERR: Add brackets to show what to divide by"
        XCTAssertEqual(answers("y = 10\n1/2 y\n(1/2) y\n1/(2 y)"), ["10", brackets, "5", "0.05"])
    }

    // MARK: R10 the left of "="

    func testLeftOfEquals() {
        XCTAssertEqual(answers("Week 1 = 500\nWeek 2 = 600\ntotal"), ["500", "600", "1,100"])
        check([
            ("Room 204 = $180", "$180.00"), ("Day 3 = $120", "$120.00"), ("March 5 = 100", "100"), ("Week 1 = 500 + 20", "520"),
            ("sqrt 16 = 4", "4"), ("half of 90 = 45", "45"), ("5! = 120", "120"), ("3 x 4 = 12", "12"),
            ("2x = 10", "ERR: Can't solve for x"), ("x² = 16", "ERR: Can't solve for x"), ("x + 5 = 12", "ERR: Can't solve for x"),
            ("in = 5", "ERR: Can't use 'in' as a name"), ("to = 9", "ERR: Can't use 'to' as a name"),
        ])
        checkNone(["3 < 4", "3 > 4", "3 != 4", "3 <= 4", "3 >= 4", "3 == 3", "Week 1-2 = 500", "x = 5 = 5", "price + 5 = 12"])
        XCTAssertEqual(answers("x = x + 1"), [""])
    }

    func testAIsAName() {
        XCTAssertEqual(answers("a = 100\nb = 200\na + b\n(a + b) / 2\naverage of a and b\n2 a"), ["100", "200", "300", "150", "150", "200"])
        // As an article it stays harmless.
        XCTAssertEqual(answers("a = 100\n5 km in a bag\na quarter of 200\n50 as a % of 200\n$40 a day\nI paid a lot 50"),
                       ["100", "5 km", "50", "25%", "$40.00/day", "50"])
    }

    // MARK: R11 and R12

    func testNoFalseAlarms() {
        check([
            ("If we go then 5 nights", "5"),
            ("Visit http://a.com:8080/x?y=3", ""),
            ("Visit http://a.com:8080/x?y=3 $50", "$50.00"),
            ("www.shop.com/3/4 $20", "$20.00"),
            ("bob99@example.com 5 + 5", "10"),
            ("Room(204)", ""),
            ("Dinner(4 people)", ""),
            ("Uber(airport) 45", "45"),
            ("if 5 > 3 then 10 else 20", "ERR: if … then isn't supported yet"),
            ("pow(2, 3)", "ERR: Unknown function pow"),
        ])
    }

    func testUnknownUnits() {
        check([
            ("500 blorp in mg", "ERR: Don't know the unit 'blorp'"),
            ("1 blorp in days", "ERR: Don't know the unit 'blorp'"),
            ("100 XAU in USD", "ERR: No exchange rate for XAU"),
            ("100 kr in USD", "ERR: Don't know the unit 'kr'"),
            ("Dose 500 blorp to mg", "ERR: Don't know the unit 'blorp'"),
            ("5 in km", "5 km"),
            ("5 people in hex", "0x5"),
            ("5 km in a bag", "5 km"),
            ("bought 3 in march", "3"),
        ])
        checkNone(["500blorp", "5 km + 3 foo in m"])
    }

    // MARK: Whole notes

    func testSpansOfFoldedLinks() {
        let line = Engine.evaluate("See http://a.com/5?x=1 $50", settings: Fixture.settings()).lines[0]
        XCTAssertEqual(line.spans.map { (line.source as NSString).substring(with: $0.range) }, ["See", "http://a.com/5?x=1", "$", "50"])
        XCTAssertEqual(line.spans.map(\.kind), [.text, .text, .unit, .number])
    }

    func testCachedAnswersMatch() {
        let notes = [
            "- 2 apples\n- 3 pears\n- 4 eggs", "500\n- 2 apples\n- 3 pears", "- Milk 3.50\n- 2 eggs", "1000\n- 2 eggs", "- 2 eggs",
            "rate = 10\nExchange rate 1.5\n3 rate", "Exchange rate 1.5", "a = 5\na + 1\n3 a day", "Week 1 = 500\ntotal",
        ]
        for _ in 0..<2 {
            for note in notes {
                let cached = Engine.evaluate(note, settings: Fixture.settings(), useCache: true)
                let fresh = Engine.evaluate(note, settings: Fixture.settings(), useCache: false)
                XCTAssertEqual(cached.lines.map(describe), fresh.lines.map(describe), note)
            }
        }
    }

    /// Two amounts with only ordinary words between or around them never give an answer.
    func testRandomProseNeverCombinesNumbers() {
        let words = ["Room", "rent", "costs", "for", "the", "dinner", "with", "and", "friends", "paid", "budget", "Paris", "team", "on", "to", "beers"]
        let values = ["204", "3", "$180", "2026", "$1.2M", "5 kg", "15%", "€40"]
        var state: UInt64 = 42
        func next(_ n: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int(truncatingIfNeeded: state >> 33) % n
        }
        for _ in 0..<1500 {
            let first = values[next(values.count)], second = values[next(values.count)]
            // A percentage is the one thing "and", "with" and "on" may join.
            if first.hasSuffix("%") || second.hasSuffix("%") { continue }
            let line = "\(words[next(words.count)]) \(first) \(words[next(words.count)]) \(words[next(words.count)]) \(second)"
            XCTAssertEqual(answer(line), "", "input: \(line)")
        }
    }

    func testAnAnswerWrittenAfterANamedSum() {
        XCTAssertEqual(answers("x = 3 * 4 = 12\n+ 1"), ["12", "13"])
        XCTAssertEqual(answers("4\n$5\nx = total = $9.00"), ["4", "$5.00", "$9.00"])
        XCTAssertEqual(answers("b = 3\na = b = 5\na = 3 == 3\na = 3 != 4"), ["3", "", "", ""])
        XCTAssertNil(Engine.rewrite("b = 3\na = b", settings: Fixture.settings(), style: .added))
    }
}
