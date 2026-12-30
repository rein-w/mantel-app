import XCTest
import AbacusData
@testable import AbacusEngine

final class DocumentTests: XCTestCase {
    func testVariables() {
        let text = """
        y * 2
        y = 4
        y * 2
        tax rate = 10%
        price = $200
        price + tax rate
        3 y
        y (2)
        y^2
        long name with words = 2 km
        long name with words in m
        1 bad = 5
        """
        let doc = Engine.evaluate(text, settings: Fixture.settings())
        XCTAssertEqual(doc.lines.map(describe), ["", "4", "8", "10%", "$200.00", "$220.00", "12", "8", "16", "2 km", "2,000 m", "1"])
        XCTAssertEqual(doc.variableNames, ["y", "tax rate", "price", "long name with words"])
        XCTAssertEqual(doc.lines[1].assignedVariable, "y")
        XCTAssertEqual(doc.lines[3].assignedVariable, "tax rate")
        XCTAssertNil(doc.lines[2].assignedVariable)
        XCTAssertNil(doc.lines[11].assignedVariable)
    }

    func testVariablesAsUnitsAndCustomRates() {
        XCTAssertEqual(answers("box = 12 kg\n60 kg in box\n5 box\n30 kg in box in g"), ["12 kg", "5 box", "60 kg", "30,000 g"])
        // A variable shadows the currency of the same name.
        XCTAssertEqual(answers("10 EUR in USD\nEUR = 1.1 USD\n10 EUR\n22 USD in EUR"), ["$12.50", "$1.10", "$11.00", "€20.00"])
        XCTAssertEqual(answers("m = 3\n5 m"), ["3", "15"])
    }

    func testVariableNamesMatchInAnyCaseExceptSingleLetters() {
        XCTAssertEqual(answers("Rent = 1200\nrent * 12\nRENT / 2"), ["1,200", "14,400", "600"])
        // `M` must not capture `m` (metres).
        XCTAssertEqual(answers("M = 3\n5 m\n5 M"), ["3", "5 m", "15"])
        XCTAssertEqual(answers("EUR = 1.1 USD\n10 eur"), ["$1.10", "$11.00"])
    }

    func testReservedWordsAreNotVariableNames() {
        // "in" cannot be a name, and the line says so.
        let doc = Engine.evaluate("in = 5\n10 km in m", settings: Fixture.settings())
        XCTAssertEqual(doc.lines.map(describe), ["ERR: Can't use 'in' as a name", "10,000 m"])
        XCTAssertEqual(doc.variableNames, [])
    }

    func testCSSVariables() {
        XCTAssertEqual(answers("2 em in px\nem = 20\n2 em in px\n40 px in em"), ["32 px", "20", "40 px", "2 em"])
        XCTAssertEqual(answers("1 inch in px\nppi = 72\n1 inch in px\n36 px in inches"), ["96 px", "72", "72 px", "0.5 in"])
    }

    func testPrevAndLineReferences() {
        let text = """
        prev
        10
        prev * 2
        just some words
        prev + 1
        line 2 + line3
        line 9
        """
        XCTAssertEqual(answers(text), ["ERR: Nothing above to use", "10", "20", "", "21", "30", "ERR: Line 9 comes later"])
    }

    func testSumStopsAtBlankLinesAndHeadings() {
        let text = """
        10
        20

        30
        some words
        40
        sum
        average
        count
        5
        total
        # Section
        7
        avg
        max
        total * 2
        """
        let doc = Engine.evaluate(text, settings: Fixture.settings())
        XCTAssertEqual(doc.lines.map(describe),
                       ["10", "20", "", "30", "", "40", "70", "35", "2", "5", "75", "", "7", "7", "7", "14"])
        XCTAssertEqual(doc.lines.map(\.isAggregate),
                       [false, false, false, false, false, false, true, true, true, false, true, false, false, true, true, true])
    }

    func testOtherAggregates() {
        XCTAssertEqual(answers("4\n10\n1\ncount\nmax\nmin\nmaximum\nminimum\nmax - minimum\ntotal in hex"),
                       ["4", "10", "1", "3", "10", "1", "10", "1", "9", "0xF"])
        // With parentheses these are ordinary functions, and "min" after a number is minutes.
        XCTAssertEqual(answers("4\nmax(1; 2)\nsum(1; 2; 3)\navg(2; 4)\n30 min"), ["4", "2", "6", "3", "30 min"])
        let doc = Engine.evaluate("4\nmax(1; 2)\nmax", settings: Fixture.settings())
        XCTAssertEqual(doc.lines.map(\.isAggregate), [false, false, true])
    }

    func testSumConvertsUnitsAndRefusesWhatCannotBeAdded() {
        let text = """
        $10
        €20
        5 kg
        20%
        today
        sum
        avg
        """
        XCTAssertEqual(answers(text), ["$10.00", "€20.00", "5 kg", "20%", "Wed, Dec 23, 2026",
                                       "ERR: Can't add $ and kg in one total", "ERR: Line 6 has a problem"])
        // €20 is $25 at the fixture rates; the % and date lines are skipped.
        XCTAssertEqual(answers(text.replacingOccurrences(of: "5 kg\n", with: "")),
                       ["$10.00", "€20.00", "20%", "Wed, Dec 23, 2026", "$35.00", "$17.50"])
        XCTAssertEqual(answers("1 km\n500 m\ntotal\ntotal in m"), ["1 km", "500 m", "1.5 km", "1,500 m"])
        // With nothing above to add up, "sum" is treated as a word, not as zero.
        XCTAssertEqual(answers("sum"), [""])
        XCTAssertEqual(answers("average"), [""])
    }

    func testTags() {
        let text = """
        Lunch $12 #food
        Taxi $30 #travel
        Dinner $28 #food #fun

        total of #food
        average of #food
        count of #food
        sum of #travel
        total of #nothing
        """
        let doc = Engine.evaluate(text, settings: Fixture.settings())
        XCTAssertEqual(doc.lines.map(describe), ["$12.00", "$30.00", "$28.00", "", "$40.00", "$20.00", "2", "$30.00", ""])
        XCTAssertEqual(doc.lines[0].tags, ["food"])
        XCTAssertEqual(doc.lines[2].tags, ["food", "fun"])
        XCTAssertEqual(doc.lines[4].tags, [], "a tag used as an argument does not tag the line")
        XCTAssertTrue(doc.lines[4].isAggregate)
        XCTAssertTrue(doc.lines[6].isAggregate)
        XCTAssertFalse(doc.lines[0].isAggregate)
    }

    func testStats() {
        let text = """
        # Trip
        $10
        €20
        5 kg
        hello
        sum
        $5
        """
        let doc = Engine.evaluate(text, settings: Fixture.settings())
        // Money and kg have no total.
        XCTAssertEqual(doc.stats(), DocumentStats(sum: "", average: "", min: "", max: "", count: 4))
        let money = Engine.evaluate(text.replacingOccurrences(of: "5 kg\n", with: ""), settings: Fixture.settings())
        XCTAssertEqual(money.stats(), DocumentStats(sum: "$40.00", average: "$13.33", min: "$5.00", max: "$25.00", count: 3))
        XCTAssertEqual(doc.stats(forLines: IndexSet([1, 6])),
                       DocumentStats(sum: "$15.00", average: "$7.50", min: "$5.00", max: "$10.00", count: 2))
        XCTAssertEqual(doc.stats(forLines: IndexSet([3])),
                       DocumentStats(sum: "5 kg", average: "5 kg", min: "5 kg", max: "5 kg", count: 1))
        // An aggregate line on its own contributes nothing.
        XCTAssertEqual(doc.stats(forLines: IndexSet([0, 4, 5])), DocumentStats(sum: "", average: "", min: "", max: "", count: 0))

        let plain = Engine.evaluate("1\n2\n3\n1,000.5", settings: Fixture.settings())
        XCTAssertEqual(plain.stats(), DocumentStats(sum: "1,006.5", average: "251.625", min: "1", max: "1,000.5", count: 4))
        XCTAssertEqual(Engine.evaluate("", settings: Fixture.settings()).stats().count, 0)
    }

    func testWindowsLineEndings() {
        XCTAssertEqual(answers("1 + 1\r\n# Title\r\n\r\n2 km in m\r"), ["2", "", "", "2,000 m"])
        let doc = Engine.evaluate("# Title\r\n\r\n", settings: Fixture.settings())
        XCTAssertEqual(doc.lines.map(\.kind), [.header, .empty, .empty])
    }

    /// Uses every frozen public name the app relies on, so a signature change fails to compile.
    func testPublicAPIShape() {
        var settings = EngineSettings()
        settings.precision = 4
        settings.defaultDollarCurrency = "USD"
        settings.locale = Locale(identifier: "en_US")
        settings.timeZone = TimeZone(identifier: "UTC")!
        settings.now = Fixture.now
        settings.rates = Fixture.rates
        let doc: DocumentResult = Engine.evaluate("x = $5 #tag", settings: settings)
        let line: LineResult = doc.lines[0]
        let _: Int = line.lineIndex
        let _: String = line.source
        let _: LineKind = line.kind
        let _: String = line.display
        let _: String = line.plain
        let _: String? = line.errorMessage
        let _: Bool = line.isAggregate
        let _: String? = line.assignedVariable
        let _: [String] = line.tags
        let spans: [TokenSpan] = line.spans
        let _: NSRange = spans[0].range
        let _: TokenKind = spans[0].kind
        let _: [String] = doc.variableNames
        let stats: DocumentStats = doc.stats(forLines: nil)
        XCTAssertEqual(stats, doc.stats())
        XCTAssertEqual(stats, DocumentStats(sum: "$5.00", average: "$5.00", min: "$5.00", max: "$5.00", count: 1))
        let _: [String] = Engine.completionWords
        let kinds: [LineKind] = [.empty, .header, .comment, .text, .value, .error]
        let tokens: [TokenKind] = [.number, .op, .unit, .variable, .function, .keyword, .constant, .date, .label, .comment, .header, .tag, .text]
        XCTAssertEqual(kinds.count + tokens.count, 19)
        XCTAssertEqual(TokenSpan(range: NSRange(location: 0, length: 1), kind: .op), TokenSpan(range: NSRange(location: 0, length: 1), kind: .op))
        let manual = LineResult(lineIndex: 0, source: "", kind: .empty)
        XCTAssertEqual(manual.display, "")
        // Default settings must work without any arguments.
        XCTAssertEqual(Engine.evaluate("1 + 1").lines[0].display, "2")
    }

    func testOneResultPerLine() {
        let text = "1\n\n# h\n// c\nwords\n2 +"
        let doc = Engine.evaluate(text, settings: Fixture.settings())
        XCTAssertEqual(doc.lines.count, 6)
        XCTAssertEqual(doc.lines.map(\.kind), [.value, .empty, .header, .comment, .text, .text])
        XCTAssertEqual(doc.lines.map(\.source), text.components(separatedBy: "\n"))
        XCTAssertEqual(Engine.evaluate("", settings: Fixture.settings()).lines.count, 1)
    }

    func testErrorsAreNotReused() {
        // An error line has no value: lines that would use it say so.
        XCTAssertEqual(answers("10\n5 km + 3 kg\nprev\nsum"),
                       ["10", "ERR: Can't add km and kg", "ERR: Line 2 has a problem", "ERR: Line 2 has a problem"])
        let doc = Engine.evaluate("5 km + 3 kg", settings: Fixture.settings())
        XCTAssertEqual(doc.lines[0].kind, .error)
        XCTAssertEqual(doc.lines[0].display, "")
        XCTAssertEqual(doc.lines[0].errorMessage, "Can't add km and kg")
    }
}
