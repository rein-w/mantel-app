import XCTest
import AbacusData
@testable import AbacusEngine

/// Arithmetic, fractions, functions, number words and percentages the way people write them.
/// Every line here either has the answer a reader would expect, says why not, or stays without one.
final class MathsAuditTests: XCTestCase {
    private let notWhole = "ERR: Only whole numbers have a factorial"
    private let commas = "ERR: Put a space after the comma between two numbers"

    private func checkNone(_ lines: [String], file: StaticString = #filePath, line: UInt = #line) {
        check(lines.map { ($0, "") }, file: file, line: line)
    }

    /// Notes of several lines: only the last answer counts.
    private func checkLast(_ cases: [(String, String)], file: StaticString = #filePath, line: UInt = #line) {
        for (note, expected) in cases { XCTAssertEqual(answers(note).last, expected, "note: \(note)", file: file, line: line) }
    }

    // MARK: M1 and M2

    func testFunctionsMultiply() {
        check([
            ("2 sqrt(16)", "8"), ("3 log(100)", "6"), ("5 abs(-3)", "15"), ("2 sin(30°)", "1"), ("1 + 2 sqrt(9)", "7"), ("2√16", "8"),
            ("2 sqrt 16", "8"), ("sqrt(16) sqrt(4)", "8"), ("pi sqrt(4)", "6.2832"), ("2 max(3,4)", "8"), ("2 square root of 16", "8"),
            ("20% of sqrt(16)", "0.8"), ("10% of round(49.6)", "5"), ("50% of abs(-8)", "4"), ("1/2 sqrt(16)", "2"), ("2 sqrt(16)^2", "32"),
        ])
        checkNone(["3 round 5", "Guests 20 max (3)", "Day 5 log 3"])
    }

    func testTimesWrittenAsX() {
        check([
            ("2 x -3", "-6"), ("2 x +3", "6"), ("2 x sqrt(16)", "8"), ("2 x √16", "8"), ("2 x e", "5.4366"), ("2x3", "6"), ("10x10", "100"),
            ("1920x1080", "2,073,600"), ("4X5", "20"), ("4x5", "20"), ("2x3x4", "24"), ("(2+3)x4", "20"), ("Milk 3.50 x2", "7"), ("0x1F", "31"),
            ("Area: 10x10", "100"), ("2x$45", "$90.00"),
        ])
        checkNone(["2x-3", "2 x-3", "0x12G", "Tiles 10x10", "10x10 tiles", "10x10cm", "Screen 1920x1080 $300", "2x Milk 3.50"])
        let write = "ERR: Write * to multiply, because x is a name here"
        checkLast([
            ("x = 3\n3 x 4", write), ("x = 3\n3x4", write), ("x = 3\n2 * x", "6"), ("x1 = 5\nx1 x 2", "10"),
            ("x1 = 5\n2 x1", "ERR: Write * to multiply, because x1 is a name here"),
        ])
    }

    // MARK: M3 and M10

    func testPowers() {
        check([
            ("5 squared", "25"), ("2 cubed", "8"), ("2 to the power of 3", "8"), ("10 to the power of 6", "1,000,000"), ("2 to the power of -1", "0.5"),
            ("2 raised to the power of 3", "8"), ("2 plus 3 squared", "11"), ("3 squared + 4 squared", "25"), ("-5 squared", "-25"),
            ("5²", "25"), ("5² + 1", "26"), ("2⁴", "16"), ("2⁻¹", "0.5"), ("2^3²", "512"), ("10² m", "100 m"), ("5 m²", "5 m²"), ("π²", "9.8696"),
            ("5 km squared", "5 km²"), ("(5 km) squared", "25 km²"),
            ("2M^2", "4,000,000,000,000"), ("1k^2", "1,000,000"), ("5%^2", "0.0025"), ("10%^2", "0.01"), ("105%^10", "1.6289"),
            ("1000 * 105%^10", "1,628.8946"), ("2^10%", "1.0718"),
        ])
        checkLast([("x = 3\nx²", "9"), ("x = 3\nx squared", "9"), ("x = 3\nx⁴ + 1", "82")])
        checkNone(["3²^2", "4 squared metres", "minus 5 squared", "2 to the 3rd power", "$5 squared"])
    }

    func testFactorials() {
        check([
            ("2^3!", "64"), ("5!/3!", "20"), ("3!^2", "36"), ("(-1)!", notWhole), ("2.5!", notWhole), ("(1/2)!", notWhole),
            ("Milk 3.50!", "3.5"), ("Paid $500!", "$500.00"),
        ])
        checkNone(["3!!", "5 !", "Taxi 45!", "5 % 3", "17 % 5", "100 % 7"])
    }

    // MARK: M4

    func testFractions() {
        check([
            ("1/2 of 10", "5"), ("3/4 of 100", "75"), ("2/3 of 90", "60"), ("0.5 of 90", "45"), ("1/3 of $100", "$33.33"), ("10 + 1/2 of 90", "55"),
            ("3/4 of 20% of 500", "75"), ("1/2 of 1/2 of 100", "25"), ("1/2 of the 90", "45"), ("Deposit 1/3 of $900", "$300.00"),
            ("Deposit: 1/3 of 900", "300"), ("three quarters of 100", "75"), ("two thirds of 90", "60"), ("two-thirds of 90", "60"),
            ("a third of 90", "30"), ("a fifth of 10", "2"), ("half of 90", "45"),
            ("1 1/2", "1.5"), ("3 1/2 + 1", "4.5"), ("10 / 2 1/2", "4"), ("-1 1/2", "-1.5"), ("1 1/2 million", "1,500,000"), ("5 1/2%", "5.5%"),
            ("1 1/2 hours", "1.5 h"), ("Flour 1 1/2 cups", "1.5 cups"),
            ("½", "0.5"), ("¾ of 100", "75"), ("1½", "1.5"), ("1 ½", "1.5"), ("⅔ of 90", "60"), ("½ + ¼", "0.75"), ("1½ cups", "1.5 cups"),
            ("2½ hours in min", "150 min"),
        ])
        checkNone([
            "Page 3/4 of 100", "4.5 of 5 stars", "3 of 5", "100 / 1/2 of 10", "1/2 of team 5", "Room 3 1/2", "1 1/2/3", "two third of 90",
            "the third of 5 payments", "Fifth of 10", "First quarter of 2026", "Second half of 2026", "$3 1/2",
        ])
        checkLast([("half = 0.5\nhalf of 90", "45")])
    }

    // MARK: M5 and M6

    func testBrackets() {
        check([
            ("2 * [3 + 4]", "14"), ("[3 + 4] * 2", "14"), ("2 * {3 + 4}", "14"), ("12 * [3 + 4]", "84"), ("{[3+1]*2}", "8"), ("[x] 5 + [2*3]", "11"),
        ])
        checkNone(["[3 + 4) * 2", "2 * (3 + 4]", "Note [1]", "Dinner 50 [2]"])
    }

    func testCommasBetweenArguments() {
        check([
            ("max(100,200)", "200"), ("avg(100,200,300)", "200"), ("min(100,200)", "100"), ("log(2,256)", "8"), ("root(3,125)", "5"),
            ("max(1,500, 2,500)", "2,500"), ("max(1,500; 2,500)", "2,500"), ("max(1,000,000)", "1,000,000"), ("log(10,000)", "4"),
            ("sqrt(10,000)", "100"), ("round(1,250.5)", "1,251"), ("max(1,500,2,500)", commas), ("max(100,200,5)", commas), ("sum(1,2,3)", "6"),
        ])
    }

    // MARK: M7

    func testTypographicOperators() {
        check([
            ("3 – 2", "1"), ("10 — 3", "7"), ("10 – 3 – 2", "5"), ("5 – 3", "2"), ("10—3", "7"), ("4 ∗ 5", "20"), ("4 ⋅ 5", "20"), ("20 ∕ 5", "4"),
            ("10⁄4", "2.5"), ("2 × –3", "-6"), ("100 – 10%", "90"), ("$50 – $20", "$30.00"), ("Coffee – $4.50", "$4.50"),
            ("Coffee — $4.50", "$4.50"), ("e‑bike 500", "500"),
        ])
        checkNone(["5–10 people"])
        XCTAssertEqual(answers("• 5 apples\n• 6 pears\n– 7 plums"), ["5", "6", "7"])
    }

    // MARK: M8

    func testSpokenSums() {
        check([
            ("product of 3 and 4", "12"), ("product of 2, 3 and 4", "24"), ("multiply 3 and 4", "12"), ("multiply 3 by 4", "12"),
            ("difference of 10 and 4", "6"), ("difference between 4 and 10", "6"), ("difference between 9am and 5pm", "8 h"),
            ("quotient of 12 and 4", "3"), ("divide 12 by 4", "3"), ("subtract 3 from 10", "7"), ("add 5 to 10", "15"), ("add 5 and 10", "15"),
            ("subtract 10% from 50", "45"), ("increase 50 by 20%", "60"), ("reduce $120 by 15%", "$102.00"),
            ("sum of 1, 2 and 3", "6"), ("10 over 2", "5"), ("17 modulo 5", "2"), ("remainder when 17 is divided by 5", "2"),
            ("double 5", "10"), ("twice 5", "10"), ("triple 45", "135"), ("double 45 + 5", "95"), ("Total: double 45", "90"),
            ("2 times minus 3", "-6"), ("2 plus minus 3", "-1"), ("2 minus minus 3", "5"), ("minus 5", "-5"), ("negative 5 + 3", "-2"),
            // The start of a phrase that is only a label.
            ("Total of $500", "$500.00"), ("Double room 120", "120"), ("Add milk 3.50", "3.5"),
        ])
        checkNone([
            "multiply 3 by 4 and 5", "difference of 4 and 10", "sum of 500", "divide the bill 120 by 4", "Whisky double 12", "Temperature minus 5",
            "10 over 2 days", "reduce $120 to $50", "average of 2 + 2 and 6", "midpoint between 5 and 10 and 15",
        ])
    }

    // MARK: M9

    func testScalesAndGroups() {
        check([
            ("2 hundred thousand", "200,000"), ("5 million 300 thousand", "5,300,000"), ("2 thousand 500", "2,500"), ("5 thousand million", "5,000,000,000"),
            ("2 dozen", "24"), ("3 dozen", "36"), ("2 dozen eggs", "24"),
        ])
        checkNone([
            "1000,000", "12,34,567", "1,5 + 1", "0,5 + 1", "1.234,56", "5. + 1", "0b102", "0o18", "0xG", "0xFFFFFFFFFFFFFFFFF",
            "2 million thousand", "5 million 300", "1 thousand 5", "v1.2.3",
        ])
    }

    // MARK: M11 to M13

    func testImpliedProductsRankWithDivision() {
        check([("6/2(1+2)", "9"), ("1/2 (10)", "5"), ("1/2pi", "1.5708"), ("60 km/2 h", "30 km/h")])
    }

    func testModTakesTheSignOfTheDivisor() {
        check([
            ("-7 mod 3", "2"), ("17 mod -5", "-3"), ("-17 mod -5", "-2"), ("17 mod 5", "2"), ("-6 mod 3", "0"), ("7.5 mod 2", "1.5"),
            ("1 mod 0.2", "0"), ("-1 mod 0.2", "0"), ("5 mod 0", "ERR: Can't divide by zero"),
        ])
    }

    func testPoles() {
        check([
            ("tan(90°)", "ERR: tan has no value at that angle"), ("tan(270°)", "ERR: tan has no value at that angle"),
            ("tan(pi/2)", "ERR: tan has no value at that angle"), ("sec(90°)", "ERR: sec has no value at that angle"),
            ("csc(0)", "ERR: csc has no value at that angle"), ("cot(180°)", "ERR: cot has no value at that angle"),
            ("tan(45°)", "1"), ("tan(89°)", "57.29"), ("sec(0)", "1"), ("sec(60°)", "2"), ("csc(30°)", "2"), ("cot(45°)", "1"),
            ("sin 30", "-0.988"), ("5 sec", "5 s"),
        ])
    }

    // MARK: P1

    func testPercentOfAnything() {
        checkLast([
            ("price = $80\n20% off price", "$64.00"), ("price = $80\n20% on price", "$96.00"), ("gst = 10%\ngst off 200", "180"),
            ("price = $80\ngst = 10%\nprice less gst", "$72.00"),
        ])
        check([
            ("20% off (50 + 100)", "120"), ("10% of max(3, 9)", "0.9"), ("20% of pi", "0.6283"),
            ("20% of 20% of 500", "20"), ("110% of 90% of 200", "198"), ("10% off 10% off 100", "81"),
            ("2 * 10% of 50", "10"), ("2 x 20% off $50", "$80.00"), ("100 / 10% of 50", "20"), ("20% of 340 * 10% of 200", "1,360"),
            ("100 - 10% of 50", "95"), ("(10% + 5%) of 100", "15"),
        ])
    }

    // MARK: P2

    func testIncreasesAndDiscounts() {
        check([
            ("$120 with 15% discount", "$102.00"), ("$120 after 15% discount", "$102.00"), ("$120 minus 15% discount", "$102.00"),
            ("$120 less 15%", "$102.00"), ("$50 with 20% off", "$40.00"), ("50 with 20% off", "40"), ("$50 with 20% student discount", "$40.00"),
            ("15% discount on $120", "$102.00"), ("$20 off $100", "$80.00"), ("$50 less $20", "$30.00"),
            ("50 increased by 20%", "60"), ("50 decreased by 20%", "40"), ("50 reduced by 20%", "40"),
            ("20% more than 50", "60"), ("20% less than 50", "40"), ("5% on top of 200", "210"),
        ])
        checkNone(["$120 + 15% discount", "20 off 100", "Discount 20% on $50", "Discount: 20% on $50", "5 less than 10", "$50 with 10% off $20"])
        XCTAssertEqual(answers("price = 50\nprice increased by 10%\nprice after 10% discount"), ["50", "55", "45"])
    }

    // MARK: P3 and P4

    func testPercentQuestions() {
        check([
            ("20 per cent of 340", "68"), ("200 * 10 per cent", "20"), ("200 + 10 per cent", "220"), ("20 pct of 340", "68"), ("200 + 10 pct", "220"),
            ("50 is what percentage of 200", "25%"), ("40 to 50 is what percentage", "25%"), ("what percent of 200 is 50", "25%"),
            ("what % is 50 of 200", "25%"), ("percent change from 40 to 50", "25%"), ("% change from 40 to 50", "25%"),
            ("percent decrease from 50 to 40", "20%"), ("150 is what % more than 120", "25%"), ("150 is what % less than 200", "25%"),
            ("3 out of 4 as a percentage", "75%"), ("30 of 150 is what %", "20%"), ("1 in 4 as %", "25%"),
            ("-50 to -40 is what %", "20%"), ("-40 to 50 is what %", "225%"), ("50 to 40 is what %", "-20%"), ("50 to 40 is what % decrease", "20%"),
            ("25% of what number is 90", "360"), ("25% of x is 90", "360"), ("90 is 25% off of what", "120"), ("150 is 25% on top of what", "120"),
            ("60 is 20% more than what", "50"), ("20% more than what is 60", "50"),
            ("what is to 20 as 50 is to 100", "10"), ("10 is to 20 as 50 is to x", "100"),
        ])
        checkLast([
            ("old = 40\nnew = 50\nold to new is what %", "25%"), ("rent = $2000\nfood = $600\nrent to food is what %", "-70%"),
            ("price = $80\nprice is 20% of what", "$400.00"), ("gst = 10%\n220 is gst on what", "200"),
        ])
        checkNone([
            "3 out of 4 people", "Rated 4 out of 5", "8 out of 10 cats", "5 percentage points", "percentage difference between 120 and 150",
            "difference between 120 and 150 as %", "what % did we save 5 of",
        ])
    }

    // MARK: P5 to P8

    func testBasisPointsAndPermille() {
        check([
            ("50 bps of 1000000", "5,000"), ("1000000 + 50 bps", "1,005,000"), ("$1000 - 50 bps", "$995.00"), ("5% + 50 bps", "5.5%"),
            ("50 bps", "50 bit/s"), ("100 bps + 50 bps", "150 bit/s"), ("50 basis points of 1000000", "5,000"),
            ("5‰ of 2000", "10"), ("2000 + 5‰", "2,010"),
        ])
    }

    func testPercentagesStayPercentages() {
        check([
            ("10% of 50%", "5%"), ("20% on 10%", "12%"), ("20% off 10%", "8%"), ("25% as decimal", "0.25"), ("25% as a number", "0.25"),
            ("$50 as %", "ERR: Can't show USD as a percentage"),
            ("100 + 10% * 2", "100.2"), ("10% * 3", "0.3"), ("100 + 10% - 10%", "99"), ("100 / 20%", "500"),
            ("200 + 1/2%", "201"), ("200 + ½%", "201"), ("$80 plus fifteen percent", "$92.00"), ("twenty-five percent of 200", "50"),
            ("100-10%", "90"),
        ])
        checkNone(["10-15%", "10%-15%", "one hundred twenty percent of 50"])
    }

    func testWordsBetweenAPercentageAndItsAmount() {
        check([("18% tip on $45", "$53.10"), ("10% GST on $110", "$121.00"), ("20% off shoes $50", "$40.00")])
        checkNone(["80% LVR on $650,000", "10% deposit on $500", "GST on $110", "tax on 110", "$200 + GST", "$200 with GST", "Interest 5% on $1000"])
    }

    func testWordsThatLeaveAPercentageUnclear() {
        check([
            ("$100 less 10% less 10%", "$81.00"), ("$200 with 10% off with 10% GST", "$198.00"), ("$200 with 10% off plus $5", "$185.00"),
            ("Get 20% off $100", "$80.00"), ("Tip 20% on $50", "$60.00"), ("What is 20% on 50", "60"), ("20% off my $50 shoes", "$40.00"),
            ("Battery 20% of 5000", "1,000"), ("20% off", "20%"), ("Sale 20% off!", "20%"), ("Score: 45 out of 60 as %", "75%"),
        ])
        checkNone([
            "20% off orders over $50", "10% off when you spend $100", "20% off for 2 people", "20% off your first 3 orders", "20% off - 5",
            "Tax rate 30% on income over $18200", "Loan 6% on $1000", "Lunch 20% on $50", "50% and 20% off $100",
        ])
    }

    func testAFunctionWithoutBracketsBeforeASpokenPower() {
        let message = "ERR: Add brackets to show what the power applies to"
        check([("log 10 squared", message), ("sqrt 3 squared", message), ("sqrt(9) squared", "9"), ("log(10 squared)", "2")])
    }

    /// Long nonsense made of the new words comes back quickly, also on a small stack.
    func testNastyInput() {
        let pieces = ["half of ", "1/2 of ", "a third of ", "double ", "minus ", "negative ", "[", "{", "product of ", "sum of 1 and ", "2 sqrt(", "2 sqrt ", "√",
                      "20% more than ", "20% on ", "Lunch 20% on ", "10% off 10% ", "what % of ", "what % of 5 is ", "3 out of ", "5 of ", "5 less ", "5 with 10% discount ", "2 x ", "2x",
                      "5 squared ", "5!", "5²", "2 to the power of ", "1 1/2 ", "2 hundred thousand ", "multiply 2 by ", "remainder when ", "max(1,234,", "–", "½",
                      "25% of what is ", "5 is what % of ", "% change from ", "5% ", "is ", "of ", "old to ", "tan(", "5 over "]
        let done = expectation(description: "evaluated")
        let thread = Thread {
            for piece in pieces {
                let started = Date()
                _ = answer(String(repeating: piece, count: 3000))
                _ = answer(String(repeating: piece, count: 3000) + "5")
                _ = answer(String(repeating: piece, count: 12) + "5")
                XCTAssertLessThan(Date().timeIntervalSince(started), 8, piece)
            }
            done.fulfill()
        }
        thread.stackSize = 512 * 1024
        thread.start()
        wait(for: [done], timeout: 120)
    }

    // MARK: Ordinary notes

    func testNotesThatOnlySoundLikeSums() {
        check([
            ("Two thirds full 5", "5"), ("What is left 500", "500"), ("Rent increased 5%", "5%"), ("Paid after 5 days", "5 days"), ("50 more", "50"),
            ("$50 or less", "$50.00"), ("less than 50", "50"), ("Save 20%", "20%"), ("Power to the people 5", "5"), ("negative feedback 5", "5"),
            ("Round of drinks $40", "$40.00"), ("Max 20 people", "20"),
        ])
        checkNone(["Buy 2 get 1 free", "1 in 4 people", "Won 3 out of 5 games", "Under 5 over 10", "Add 3 eggs to 2 cups flour"])
    }

    /// The names of the new grammar never join two unrelated amounts.
    func testRandomWordsNeverCombineNumbers() {
        let words = ["less", "over", "after", "squared", "dozen", "what", "difference", "sum", "add", "discount", "increase", "third", "half", "more", "x",
                     "Milk", "rent", "for", "the", "gst"]
        let values = ["204", "3", "$180", "2026", "5 kg", "15%", "1/2"]
        var state: UInt64 = 7
        func next(_ n: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int(truncatingIfNeeded: state >> 33) % n
        }
        for _ in 0..<1500 {
            // A capital and a colon-free noun on both sides: no phrase of the grammar has that shape.
            let line = "Paid \(values[next(values.count)]) \(words[next(words.count)]) zebra \(words[next(words.count)]) zebra \(values[next(values.count)])"
            let text = answer(line)
            XCTAssertTrue(text.isEmpty || text.hasPrefix("ERR"), "\(line) gave \(text)")
        }
    }
}
