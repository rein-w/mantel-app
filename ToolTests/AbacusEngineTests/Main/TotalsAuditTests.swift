import XCTest
import AbacusData
@testable import AbacusEngine

/// Totals, references and everything else that works across lines, from the audit of wrong answers.
final class TotalsAuditTests: XCTestCase {
    private func last(_ note: String, _ settings: EngineSettings = Fixture.settings()) -> String { answers(note, settings).last ?? "" }

    private func assertLast(_ cases: [(String, String)], file: StaticString = #filePath, line: UInt = #line) {
        for (note, expected) in cases { XCTAssertEqual(last(note), expected, "note:\n\(note)", file: file, line: line) }
    }

    private func stats(_ note: String, _ lines: [Int]? = nil) -> DocumentStats {
        Engine.evaluate(note, settings: Fixture.settings()).stats(forLines: lines.map { IndexSet($0) })
    }

    // MARK: T1 inputs

    func testInputsStayOutOfTotals() {
        assertLast([
            ("nights = 6\nrate = 135\nnights * rate\nflights 840\ntotal", "1,650"),
            ("Flights $840\nnights = 6\nHotel nights * $135\ntotal", "$1,650.00"),
            ("rent = $1450\nbills = $210\nfixed = rent + bills\nGroceries $400\ntotal", "$2,060.00"),
            ("rent = $1450\nbills = $210\ntotal", "$1,660.00"),
            ("Flights $840\nhotel = 6 * 135\ntotal", "$1,650.00"),
            // Read by its line number or by prev, in any case, and redefined from itself.
            ("rate = 85\nline 1 * 6\ntotal", "510"),
            ("rate = 85\nprev * 6\ntotal", "510"),
            ("Rate = 85\n6 * RATE\ntotal", "510"),
            ("x = 5\nx = x + 1\ntotal", "6"),
            // Read only after the total was taken: it counted.
            ("rent = 1000\nfood 200\ntotal\nrent * 2", "2,000"),
            ("rent = 1000\nfood 200\ntotal\nrent * 2\ntotal", "2,200"),
            // Every kind of total.
            ("n = 6\nn * 10\nsubtotal", "60"),
            ("n = 6\n\nn * 10\ngrand total", "60"),
            ("n = 6 #a\nn * 10 #a\ntotal of #a", "60"),
            ("n = 6\nn * 10\n30\naverage", "45"),
            ("n = 6\nn * 10\n30\nmin", "30"),
            ("n = 600\nn / 10\n30\nmax", "60"),
            ("n = 6\nn * 10\n30\ncount", "2"),
            // The total's own line may use a count as a factor; amounts it names still count.
            ("guests = 4\nDinner $200\ntotal / guests", "$50.00"),
            ("adults = 2\nkids = 2\nDinner $200\ntotal / (adults + kids)", "$50.00"),
            ("rent = $1000\nfood $500\ntotal - rent", "$500.00"),
            ("rent = $1000\nfood $500\nrent / total", "0.6667"),
        ])
        XCTAssertEqual(stats("nights = 6\nrate = 135\nnights * rate\nflights 840").sum, "1,650")
        XCTAssertEqual(stats("nights = 6\nrate = 135\nnights * rate\nflights 840").count, 2)
        // Selecting only the inputs shows them.
        XCTAssertEqual(stats("rent = 1450\nbills = 210\nrent + bills", [0, 1]).sum, "1,660")
        XCTAssertEqual(stats("rent = 1450\nbills = 210\nrent + bills", [1, 2]).sum, "1,660")
    }

    // MARK: T2 to T4 units

    func testPlainNumbersJoinMoneyOnly() {
        assertLast([
            ("$840\n405\ntotal", "$1,245.00"), ("405\n$840\ntotal", "$1,245.00"),
            ("5 km\n300\ntotal", "ERR: Can't add a plain number to km"),
            ("300\n5 km\nsubtotal", "ERR: Can't add a plain number to km"),
            ("2 hours\n3\naverage", "ERR: Can't add a plain number to h"),
            ("2 hours\n3\nmax", "ERR: Can't compare a plain number with h"),
            ("2 hours\n3\ncount", "2"),
        ])
        check([("max(5 km, 3)", "ERR: Can't compare a plain number with km"), ("average of 5 km and 3", "ERR: Can't add a plain number to km"),
               ("sum($10, 5)", "$15.00")])
    }

    func testKindsOfUnitThatDoNotGoTogether() {
        assertLast([
            ("5 km\n$10\n20\ntotal", "ERR: Can't add km and $ in one total"),
            ("$10\n5 km\ntotal", "ERR: Can't add $ and km in one total"),
            ("2 kg\n3 hours\nsubtotal", "ERR: Can't add kg and h in one total"),
            ("2 kg\n3 hours\nmin", "ERR: Can't compare kg with h"),
            ("5 km\n$10\n20\ncount", "3"),
            ("$10\n20%\ntoday\n5\ntotal", "$15.00"),
            ("$10\n20%\ntoday\n5\ncount", "4"),
            ("$10\n€8\nsubtotal", "$20.00"),
            ("1 km\n500 m\ntotal", "1.5 km"),
        ])
        check([("max(5 km, 3 kg)", "ERR: Can't compare km with kg")])
        XCTAssertEqual(stats("5 km\n$10"), DocumentStats(sum: "", average: "", min: "", max: "", count: 2))
    }

    func testMissingRatesAndOverflow() {
        var settings = Fixture.settings()
        settings.rates?.rates["JPY"] = nil
        let note = "100 USD\n100 JPY\n50 EUR\n"
        XCTAssertEqual(last(note + "total", settings), "ERR: No exchange rate for JPY")
        XCTAssertEqual(last(note + "max", settings), "ERR: No exchange rate for JPY")
        XCTAssertEqual(last(note + "count", settings), "3")
        XCTAssertEqual(Engine.evaluate(note, settings: settings).stats().sum, "")
        XCTAssertEqual(answer("sum(100 USD, 100 JPY)", settings), "ERR: No exchange rate for JPY")
        check([("max(2^2000; 5)", "ERR: Result is too large"), ("max(5; 10^400)", "ERR: Result is too large"),
               ("min(5; 10^400)", "ERR: Result is too large"), ("average of 10^400 and 1", "ERR: Result is too large"),
               ("sum(1; 2^2000 - 2^2000)", "ERR: Result is too large")])
    }

    // MARK: T5 nothing to add, percentages

    func testNothingToAddIsNoAnswer() {
        assertLast([
            ("9:00\n10:30\ntotal", ""), ("9:00\n10:30\nmax", ""), ("9:00\n10:30\ncount", "2"),
            ("10 #food\ntotal of #fod", ""), ("count of #fod", ""), ("Food: total of #food\n10 #food", "10"),
            ("total of #fod + 5", ""), ("sum + 5", ""), ("subtotal * 2", ""),
            ("9:00\n10%\ntotal", ""),
        ])
        XCTAssertEqual(answers("Food: total of #food\n10 #food"), ["", "10"])
    }

    func testPercentages() {
        assertLast([
            ("10%\n20%\ntotal", "30%"), ("10%\n20%\naverage", "15%"), ("10%\n20%\nmax", "20%"), ("10%\n20%\nmin", "10%"),
            ("10%\n5\nmax", "ERR: Can't compare a percentage with a number"),
            ("$100\n10%\nmax", "$100.00"), ("$100\n10%\ntotal", "$100.00"),
        ])
        check([("max(10%, 20%)", "20%"), ("max(50%; 0.2)", "ERR: Can't compare a percentage with a number"),
               ("min(10%, 5)", "ERR: Can't compare a percentage with a number"),
               ("sum(100, 10%)", "ERR: Can't add a percentage and a number"),
               ("average of 10% and 20%", "15%"), ("max(3; 7; 5)", "7")])
        XCTAssertEqual(stats("10%\n20%").sum, "30%")
    }

    // MARK: T6 carrying on from a total

    func testLinesCarriedOnFromATotalStandForIt() {
        assertLast([
            ("100\n200\nsubtotal\n+ 10%\ngrand total", "330"),
            ("100\n200\ntotal\n+ 50\ntotal", "350"),
            ("10\n20\ntotal\n+ 5\n+ 5\nsubtotal", "40"),
            ("100 #a\n+ 200\ntotal of #a", "300"),
            ("10\nsubtotal\n20\ngrand total", "30"),
            // Further amounts join, and the later total is carried on in turn.
            ("100\n200\ntotal\n+ 50\n30\ntotal", "380"),
            ("100\n200\ntotal\n+ 50\n30\ntotal\n- 80\ntotal", "300"),
            ("100\n200\nsubtotal\n+ 10%\n50\nsubtotal", "50"),
            ("100\n200\nsubtotal\n+ 10%\n50\nsubtotal\ngrand total", "380"),
            ("100\n200\nsubtotal\n+ 10%\n50\ntotal", "380"),
            // It starts with the section of the first subtotal; from there on every line counts.
            ("# A\n10\n# B\n20\nsubtotal\ngrand total", "20"),
            ("10\nsubtotal\n20\n# B\n30\nsubtotal\ngrand total", "60"),
            // A subtotal that shows a message ends its section, and the grand total passes it on.
            ("5 km\n$3\nsubtotal\n20\nsubtotal", "20"),
            ("5 km\n$3\nsubtotal\n# B\n20\nsubtotal\ngrand total", "ERR: Line 3 has a problem"),
            ("100\n200\nsubtotal + 10%\ngrand total", "330"),
            ("100\n200\nfee = subtotal * 0.1\ngrand total", "ERR: Can't tell how to count line 3"),
            // An average is taken over the amounts, not over a running total.
            ("100\n200\ntotal\n+ 50\naverage", "150"),
            ("100\n200\ntotal\n+ 50\nmax", "200"),
            // Two running totals over the same amount.
            ("10 #a\ntotal of #a\n+ 1\ntotal of #a\n+ 2\ntotal", "ERR: Line 1 would be counted twice"),
            // Carrying on with a total does not lose the first line.
            ("1000\n+ total\ntotal", "1,000"),
            ("1000\n+ 200\ntotal", "1,200"),
            ("100 #a\n+ 200 #b\ntotal of #b", "300"),
            // A tag written twice on a line counts the line once.
            ("10 #a #A\ntotal of #a", "10"),
        ])
        XCTAssertEqual(stats("100\n200\ntotal\n+ 50").sum, "350")
        XCTAssertEqual(stats("100\n200\ntotal\n+ 50").average, "150")
    }

    // MARK: T7 a total read again

    func testAValueFromATotalIsNotCountedAgain() {
        assertLast([
            ("10\n20\ntotal\nprev\ntotal", "30"),
            ("10\n20\ntrip = total\ntrip\ntotal", "30"),
            ("10\n20\ntotal\nline 3\nline 3 * 2\ntotal", "30"),
            ("10\n20\ntotal\nline 3\nprev\nx = line 5\nx\ntotal", "30"),
            ("10\n20\ntax = total * 0.1\ntotal", "30"),
            ("10\n20\ntotal\nprev * 0.1\ntotal", "30"),
            ("10\n20\ntotal\nprev\ngrand total", "30"),
            // A total from outside the lines being added is an ordinary amount.
            ("10\n20\nfood = total\n\n5\nbus = total\n\nfood\nbus\ntotal", "35"),
            ("10\n20\nfood = total\n\n5\nbus = total\n\nfood\nbus\ngrand total", "35"),
            ("10\n20\ntotal\n30\ntotal", "60"),
        ])
        XCTAssertEqual(stats("10\n20\ntotal\nprev").sum, "30")
        XCTAssertEqual(stats("10\n20\ntotal\n\nline 3\n5", [4, 5]).sum, "35")
    }

    // MARK: T8 messages do not vanish

    func testAProblemAboveIsPassedOn() {
        assertLast([
            ("100\n1 km + 1 kg\ntotal", "ERR: Line 2 has a problem"),
            ("100\n1 km + 1 kg\nsubtotal", "ERR: Line 2 has a problem"),
            ("100\n1 km + 1 kg\n\ngrand total", "ERR: Line 2 has a problem"),
            ("100 #a\n1 km + 1 kg #a\ntotal of #a", "ERR: Line 2 has a problem"),
            ("100\n1 km + 1 kg\naverage", "ERR: Line 2 has a problem"),
            ("100\n1 km + 1 kg\ncount", "1"),
            ("100\n1 km + 1 kg\n\n5\ntotal", "5"),
            ("100 #a\n1 km + 1 kg\ntotal of #a", "100"),
            ("1000\n1 km + 1 kg\n+ 200", "ERR: Line 2 has a problem"),
            ("1000\n1 km + 1 kg\n\n+ 200", "200"),
            ("5\n1 km + 1 kg\nprev", "ERR: Line 2 has a problem"),
            ("1 km + 1 kg\nline 1 * 2", "ERR: Line 1 has a problem"),
            ("n = 3\nn = 1 km + 1 kg\nn", "ERR: Line 2 has a problem"),
            ("n = 3\nn = 1 km + 1 kg\n2 * n + 1", "ERR: Line 2 has a problem"),
            ("n = 3\nn = not known yet\nn", "ERR: Line 2 has no answer"),
            ("n = 3\nn = 1 km + 1 kg\nn = 4\nn", "4"),
            ("n = 1 km + 1 kg\n5 * n", "ERR: Line 1 has a problem"),
        ])
        XCTAssertEqual(stats("100\n1 km + 1 kg").sum, "")
        var settings = Fixture.settings()
        settings.globals = "x = 1\nx = 1 km + 1 kg"
        XCTAssertEqual(answers("x + 1", settings), ["ERR: x has a problem"])
        XCTAssertEqual(answers("x = 2\nx + 1", settings), ["2", "3"])
    }

    // MARK: T9 references that point nowhere

    func testReferencesThatPointNowhere() {
        assertLast([
            ("10\nhello\nline 2 * 3", "ERR: Line 2 has no answer"), ("10\nhello\nline2 * 3", "ERR: Line 2 has no answer"),
            ("10\nline 9 * 3", "ERR: Line 9 comes later"), ("10\nline 2 + 1", "ERR: Line 2 is this line"),
            ("# Trip\nline 1", "ERR: Line 1 has no answer"), ("10\nline 0", "ERR: There is no line 0"),
            ("line 99999999999999999999", "ERR: There is no line with that number"),
            ("prev + 1", "ERR: Nothing above to use"), ("# Trip\n5 * prev", "ERR: Nothing above to use"),
            ("10\nline 1 * 3", "30"), ("10\n\nprev + 1", "11"),
            // Still words.
            ("Previous balance 500", "500"), ("10\nPrevious balance 500", "500"), ("x\nline 9 is long", ""),
        ])
        // The reference keeps its colours, which the editor needs to renumber it.
        XCTAssertEqual(Engine.evaluate("10\nline 9 * 3", settings: Fixture.settings()).lines[1].spans.map(\.kind).prefix(2), [.keyword, .number])
    }

    // MARK: T10, T11

    func testTagGluedToTheFirstWord() {
        XCTAssertEqual(answers("10 #food\n#food 20\ntotal of #food\ntotal"), ["10", "20", "30", "30"])
        let doc = Engine.evaluate("#food 20\n# Food\n#Food\n#Food and drink\n## Food 20\n# Food 20\n#food: 20\n#", settings: Fixture.settings())
        XCTAssertEqual(doc.lines.map(\.kind), [.value, .header, .header, .header, .header, .header, .value, .header])
        XCTAssertEqual(doc.lines[0].tags, ["food"])
        XCTAssertEqual(doc.lines[6].tags, ["food"])
        // A glued heading that names a variable is still a heading.
        XCTAssertEqual(Engine.evaluate("rent = 5\n#My rent", settings: Fixture.settings()).lines[1].kind, .header)
        XCTAssertEqual(last("Lunch #food: 12\ntotal of #food"), "12")
    }

    func testNamesIgnoreCase() {
        assertLast([("Rent = 1000\nrent = 500\nRent", "500"), ("Rent = 1000\nrent = 500\nRENT", "500"),
                    ("Tax Rate = 10%\n200 + tax rate", "220"), ("M = 3\n5 m", "5 m")])
        XCTAssertEqual(Engine.evaluate("Rent = 1000\nrent = 500", settings: Fixture.settings()).variableNames, ["Rent"])
    }

    // MARK: T12 one-off answers

    func testRewritingKeepsAnswersThatAreThere() {
        func added(_ text: String) -> String? { Engine.rewrite(text, settings: Fixture.settings(), style: .added).map(normalized) }
        func replaced(_ text: String) -> String? { Engine.rewrite(text, settings: Fixture.settings(), style: .replaced).map(normalized) }
        XCTAssertNil(added("12 * 4 = 48"))
        XCTAssertNil(added("1000 * 4 = 4000"))
        XCTAssertEqual(added("12 * 4 = 50"), "12 * 4 = 48")
        XCTAssertEqual(added("12 * 4 ="), "12 * 4 = 48")
        XCTAssertEqual(added("12 * 4 = 50 #work // check"), "12 * 4 = 48 #work // check")
        XCTAssertEqual(added("5 + 5 // note"), "5 + 5 = 10 // note")
        XCTAssertNil(added("5 + 5 = 10 // note"))
        XCTAssertNil(added("42 // note"))
        XCTAssertEqual(added("3 - 8 = -4"), "3 - 8 = -5")
        XCTAssertNil(added("10\n20\ntotal\nsum\nsubtotal\ngrand total\nTrip: average"))
        XCTAssertNil(added("10\nline 1"))
        XCTAssertEqual(added("10\n20\ntotal * 2"), "10\n20\ntotal * 2 = 60")
        // Twice is the same as once.
        for text in ["12 * 4", "5 + 5 // note", "Lunch: $85 + 10%", "5 km in m", "$20 + 15%", "10 / 3", "1000\n+ 200", "3 - 8",
                     "10 #a\ntotal of #a"] {
            let once = Engine.rewrite(text, settings: Fixture.settings(), style: .added)
            XCTAssertNotNil(once, text)
            if let once { XCTAssertNil(Engine.rewrite(once, settings: Fixture.settings(), style: .added), once) }
        }
        XCTAssertNil(replaced("42"))
        XCTAssertNil(replaced("Chapter 3"))
        XCTAssertNil(replaced("$20.00\nLunch: $85\nx = 5"))
        XCTAssertEqual(replaced("Chapter 3\n12 * 4"), "Chapter 3\n48")
        XCTAssertEqual(replaced("12 * 4 = 50"), "48")
    }

    // MARK: T13 footer

    func testFooterOverACarriedLine() {
        let note = "1000\n+ 200\n* 2"
        XCTAssertEqual(stats(note, [0]).sum, "1,000")
        XCTAssertEqual(stats(note, [0, 1]).sum, "1,200")
        XCTAssertEqual(stats(note, [0, 2]).sum, "2,400")
        XCTAssertEqual(stats(note).sum, "2,400")
        XCTAssertEqual(stats(note).count, 1)
    }

    // MARK: Cache

    func testCachedAnswersMatchFreshOnes() {
        var settings = Fixture.settings()
        let notes = [
            "nights = 6\nrate = 135\nnights * rate\ntotal", "nights = 6\nrate = 135\ntotal",
            "n = 3\nn = 1 km + 1 kg\nn\nn = 4\nn", "n = 1 km + 1 kg\n5 n\n7 + 1", "5 n\n7 + 1", "n = 3\n5 n\nn = words\nn",
            "10\n20\ntrip = total\ntrip\ntotal", "100 #a\n+ 200\ntotal of #a\n+ 5\ntotal", "100\n200\nsubtotal\n+ 10%\n5\ngrand total",
            "Rent = 1000\nrent = 500\nRent", "#food 20\n#Food\n#My rent\ntotal of #food", "rent = 5\n#My rent\nrent", "5 km\n$3\ntotal\ncount",
            "10\nline 9\nline 1\nprev", "prev + 1\n10", "10\nprev + 1", "1 km + 1 kg\n+ 5\nprev\ntotal",
        ]
        for globals in ["", "n = 2", "n = 1 km + 1 kg"] {
            settings.globals = globals
            for _ in 0..<2 {
                for note in notes {
                    let cached = Engine.evaluate(note, settings: settings, useCache: true)
                    let fresh = Engine.evaluate(note, settings: settings, useCache: false)
                    XCTAssertEqual(cached.lines.map(describe), fresh.lines.map(describe), note)
                    XCTAssertEqual(cached.lines.map(\.kind), fresh.lines.map(\.kind), note)
                    XCTAssertEqual(cached.variableNames, fresh.variableNames, note)
                    XCTAssertEqual(cached.stats(), fresh.stats(), note)
                    XCTAssertEqual(cached.stats(forLines: IndexSet([0, 1])), fresh.stats(forLines: IndexSet([0, 1])), note)
                }
            }
        }
    }

    /// Random notes built from lines that lean on each other: the cache changes nothing, rewriting
    /// twice is the same as once, and a block of plain amounts always adds up to its parts.
    func testRandomNotes() {
        let pieces = ["10", "20", "$5", "n = 3", "n = 1 km + 1 kg", "n * 2", "N", "total", "subtotal", "grand total", "+ 5", "- 10%", "prev",
                      "line 2", "line 3 * 2", "x = total", "x", "10%", "7 #a", "#a 4", "total of #a", "average", "count", "max", "", "# H",
                      "words", "1 km + 1 kg", "total / n", "5 + total", "2 km", "// note", "x = words", "max(n, 4) // note"]
        var seed: UInt64 = 42
        func next(_ n: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(n))
        }
        let settings = Fixture.settings()
        for _ in 0..<1500 {
            let note = (0..<(2 + next(9))).map { _ in pieces[next(pieces.count)] }.joined(separator: "\n")
            let cached = Engine.evaluate(note, settings: settings, useCache: true)
            let fresh = Engine.evaluate(note, settings: settings, useCache: false)
            XCTAssertEqual(cached.lines.map(describe), fresh.lines.map(describe), "note:\n\(note)")
            XCTAssertEqual(cached.stats(), fresh.stats(), "note:\n\(note)")
            if let once = Engine.rewrite(note, settings: settings, style: .added) {
                XCTAssertNil(Engine.rewrite(once, settings: settings, style: .added), "note:\n\(once)")
            }
        }
        // Whatever is chained, subtotalled or named, 1 + 2 + … + k comes out in the end.
        for k in 1...12 {
            var note = "", chained = false
            for i in 1...k {
                switch chained ? next(3) : next(4) {
                case 0 where i > 1: note += "+ \(i)\n"
                case 1: note += "v\(i) = \(i)\n"
                case 2: note += "\(i)\ntotal\n"
                default: note += "Item \(i)\n"
                }
                chained = next(2) == 0
            }
            XCTAssertEqual(last(note + "total"), String(k * (k + 1) / 2), "note:\n\(note)")
            XCTAssertEqual(last(note + "grand total"), String(k * (k + 1) / 2), "note:\n\(note)")
            XCTAssertEqual(stats(note).sum, String(k * (k + 1) / 2), "note:\n\(note)")
        }
    }

    func testATaggedInputCountsUnlessItsReaderHasTheTagToo() {
        XCTAssertEqual(answers("rent = $1450 #home\nshare = rent / 2\ntotal of #home").last, "$1,450.00")
        XCTAssertEqual(answers("hours = 6 #work\nhours * $50 #work\ntotal of #work").last, "$300.00")
    }
}
