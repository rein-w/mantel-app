import XCTest
import AbacusData
@testable import AbacusEngine

/// Natural-language phrases. "Now" is Wednesday 23 December 2026, 12:00 UTC.
final class PhraseTests: XCTestCase {
    func testWorkdays() {
        check([
            // 14 August 2026 is a Friday.
            ("August 14 + 3 workdays", "Wed, Aug 19, 2026"),
            ("today + 5 workdays", "Wed, Dec 30, 2026"),
            ("today - 3 workdays", "Fri, Dec 18, 2026"),
            ("today + 2 working days", "Fri, Dec 25, 2026"),
            ("today + 2 business days", "Fri, Dec 25, 2026"),
            ("today + 12 workdays", "Fri, Jan 8, 2027"),
            ("today - 12 workdays", "Mon, Dec 7, 2026"),
            // From a Saturday, the first workday is Monday; going back, it is Friday.
            ("26 Dec 2026 + 1 workday", "Mon, Dec 28, 2026"),
            ("26 Dec 2026 - 1 workday", "Fri, Dec 25, 2026"),
            ("26 Dec 2026 + 5 workdays", "Fri, Jan 1, 2027"),
            ("workdays between 21 Dec 2026 and 25 Dec 2026", "4 workdays"),
            ("workdays until 8 Jan 2027", "12 workdays"),
            ("workdays from 21 Dec 2026 to 4 Jan 2027", "10 workdays"),
            // Ordinary days are unchanged.
            ("today + 5 days", "Mon, Dec 28, 2026"),
        ])
    }

    func testSpansBetweenDates() {
        check([
            ("days between April 3 and June 12", "70 days"),
            ("weeks between April 3 and June 12", "10 weeks"),
            ("days from April 3 to June 12", "70 days"),
            ("days between June 12 and April 3", "295 days"),
            ("days until 8 Jan 2027", "16 days"),
            ("days till 8 Jan 2027", "16 days"),
            ("days since 1 Dec 2026", "22 days"),
            ("weeks until 6 Jan 2027", "2 weeks"),
            ("months between 1 Jan 2026 and 1 Mar 2026", "2 months"),
            ("months between 1 Jan 2026 and 16 Jan 2026", "0.4839 months"),
            ("years between 1 Jan 2020 and 1 Jul 2026", "6.5 years"),
            ("hours between 9am and 5pm", "8 h"),
            ("minutes between 9am and 9:45", "45 min"),
            ("time between 9am and 5:30pm", "8.5 h"),
            ("hours until 5pm", "5 h"),
            // Not a date: the words are prose and the number stands.
            ("days between meals 3", "3"),
            ("weeks since launch 6", "6"),
            ("hours between 9 and 5", "ERR: Write dates or times, like 9am and 5pm"),
            ("5 km between towns", "5 km"),
        ])
    }

    func testDateAndTimeRanges() {
        check([
            ("9am to 5pm", "8 h"),
            ("9am until 5pm", "8 h"),
            ("9:15 to 10:00", "45 min"),
            ("April 3 to June 12", "70 days"),
            ("today to 8 Jan 2027", "16 days"),
            ("9am to 5pm in minutes", "480 min"),
            // Zone conversions still win.
            ("2:30 pm PST to Sydney", "Thu 9:30 AM Sydney"),
            ("9am Sydney to UTC", "Tue 10:00 PM UTC"),
        ])
    }

    func testTimeZoneDifference() {
        check([
            ("time difference between New York and London", "5 h"),
            ("time difference between London and New York", "-5 h"),
            ("difference between UTC and Sydney", "11 h"),
            ("time between New York and Sydney", "16 h"),
        ])
    }

    func testDurations() {
        check([
            ("01:02:03 + 01:09:54", "2:11:57"),
            ("1:30 + 0:45", "2:15"),
            ("3:45 + 4:10 + 0:20", "8:15"),
            ("23:30 + 1:00", "24:30"),
            ("1:30 + 0:45 - 0:15", "2:00"),
            ("1:30 + 0:45 + 10 min", "2:25"),
            ("(1:30 + 0:45) * 2", "4:30"),
            ("01:02:03 + 01:09:54 in minutes", "131.95 min"),
            ("1:30 + 0:45 in hours", "2.25 h"),
            // Differences and shifted times are unchanged.
            ("5pm - 9am", "8 h"),
            ("3:30pm + 2 hours 15 minutes", "5:45 PM"),
            ("8 Jan 2027 + 9 Jan 2027", "ERR: Can't add a date and a date"),
        ])
    }

    func testFactorial() {
        check([
            ("5!", "120"),
            ("0!", "1"),
            ("3! + 1", "7"),
            ("(2 + 2)!", "24"),
            ("10! / 8!", "90"),
            ("2 * 3!", "12"),
            ("fact(5)", "120"),
            // An exclamation mark in prose is still prose.
            ("Wow! 5", "5"),
            ("2.5!", "ERR: Only whole numbers have a factorial"),
            ("171!", "ERR: Can't take the factorial of that"),
        ])
    }

    func testProportions() {
        check([
            ("10 is to 20 as 50 is to what", "100"),
            ("15 is to 30 as what is to 80", "40"),
            ("2 is to 3 as 6 is to what", "9"),
            ("3 is to $6 as 10 is to what", "$20.00"),
            // The percentage forms are unchanged.
            ("50 is 25% of what", "200"),
            ("5 is what % of 20", "25%"),
        ])
    }

    func testNamedSums() {
        check([
            ("midpoint between 5 and 10", "7.5"),
            ("midpoint of $10 and $20", "$15.00"),
            ("average of 5 and 10", "7.5"),
            ("average of 2, 4 and 9", "5"),
            ("mean of 1 m and 50 cm", "0.75 m"),
            ("max of 3, 9 and 4", "9"),
            ("min of 3, 9 and 4", "3"),
            ("greater of 5 and 10", "10"),
            ("larger of $5 and $10", "$10.00"),
            ("lesser of 5 and 10", "5"),
            ("smaller of 5 and 10", "5"),
            ("half of 90", "45"),
            ("half of $1,799", "$899.50"),
            ("a quarter of 200", "50"),
            ("third of 90", "30"),
            ("half of 90 + 10", "55"),
            ("remainder of 17 divided by 5", "2"),
            ("remainder of 17 / 5", "2"),
            ("remainder of 17 divided by 0", "ERR: Can't divide by zero"),
            // Without the rest of the phrase these are ordinary words.
            ("Half board 120", "120"),
            ("Midpoint review 3", "3"),
        ])
    }

    func testRates() {
        check([
            ("$900 at $30/hour", "30 h"),
            ("30 hours at $30/hour", "$900.00"),
            ("100 km at 50 km/h", "2 h"),
            ("2 h at 50 km/h", "100 km"),
            ("3 kg $5/kg", ""),
            ("$20 at $5/kg", "4 kg"),
            ("$900 at 0 $/hour", "ERR: Can't divide by zero"),
            ("4 weeks at $500/week", "$2,000.00"),
        ])
    }

    func testRandomNumbers() {
        for line in ["random number between 1 and 10", "random between 1 and 10", "random number from 1 to 10"] {
            let text = answer(line)
            guard let n = Int(text) else { return XCTFail("\(line) gave \(text)") }
            XCTAssertTrue((1...10).contains(n), "\(line) gave \(n)")
        }
        XCTAssertEqual(answer("random number between 7 and 7"), "7")
        let fraction = Double(answer("random number between 0.5 and 1.5")) ?? -1
        XCTAssertTrue((0.5...1.5).contains(fraction))

        // The number stays put while the line is unchanged, and other lines do not move it.
        let note = "random number between 1 and 1000000\nrandom number between 1 and 1000000"
        let first = answers(note)
        XCTAssertEqual(first, answers(note))
        XCTAssertEqual(first, Array(answers(note + "\n2 + 2").prefix(2)))
        // Two identical lines are two separate draws.
        XCTAssertNotEqual(first[0], first[1])
        XCTAssertEqual(answer("Random walk 5"), "5")
    }

    /// Lines Abacus cannot work out must say so; they used to show a number from the leftovers.
    func testUnsupportedLinesSayWhy() {
        check([
            ("1 EUR in USD on 4 Jan 1999", "ERR: Only today's exchange rates are available"),
            ("1 EUR in USD on 23 Dec 2026", "$1.25"),
            ("1 EUR in USD", "$1.25"),
            ("$5000 at 6% for 10 years", "ERR: Interest over time isn't supported yet"),
            ("$5000 at 6% compounded monthly", "ERR: Interest over time isn't supported yet"),
            ("if 5 > 3 then 10 else 20", "ERR: if … then isn't supported yet"),
            ("x + 5 = 12", "ERR: Can't solve for x"),
            ("2 * y = 10", "ERR: Can't solve for y"),
            ("2x + 5 = 12", "ERR: Can't solve for x"),
            ("pow(2, 3)", "ERR: Unknown function pow"),
            ("sqroot(16)", "ERR: Unknown function sqroot"),
            // Ordinary lines that look similar are unchanged.
            ("2 + 2 = 4", "4"),
            ("2 + 2 =", "4"),
            ("3 x 4 = 12", "12"),
            ("5 m + 2 = 7", "7 m"),
            ("Uber(airport) 45", "45"),
            ("Taxi(airport run) 45", "45"),
            ("Uber (airport) 45", "45"),
            ("If possible 5", "5"),
        ])
        XCTAssertEqual(answers("f(x) = x * 2\nf(4)"), ["", "ERR: Unknown function f"])
        XCTAssertEqual(answers("x = 7\nx + 5 = 12"), ["7", "12"])
    }

    func testPhraseSpans() {
        func kinds(_ line: String) -> [TokenKind] { Engine.evaluate(line, settings: Fixture.settings()).lines[0].spans.map(\.kind) }
        XCTAssertEqual(kinds("days between April 3 and June 12"), [.unit, .keyword, .date, .date, .keyword, .date, .date])
        XCTAssertEqual(kinds("half of 90"), [.function, .function, .number])
        XCTAssertEqual(kinds("5!"), [.number, .op])
        XCTAssertEqual(kinds("9am to 5pm"), [.date, .date, .keyword, .date, .date])
    }
}
