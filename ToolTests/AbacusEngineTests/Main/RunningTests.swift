import XCTest
import AbacusData
@testable import AbacusEngine

/// Lines that carry on from the line above, subtotals, and variables shared by every note.
final class RunningTests: XCTestCase {
    private func sum(_ note: String, _ settings: EngineSettings = Fixture.settings()) -> String {
        Engine.evaluate(note, settings: settings).stats().sum
    }

    func testLineStartingWithAnOperatorCarriesOn() {
        XCTAssertEqual(answers("1000\n+ 200"), ["1,000", "1,200"])
        XCTAssertEqual(answers("1000\n+ 200\n* 2\n- 400\n/ 4"), ["1,000", "1,200", "2,400", "2,000", "500"])
        XCTAssertEqual(answers("100\n+ 10%\n- 50%"), ["100", "110", "55"])
        XCTAssertEqual(answers("$50\n× 3\n÷ 2"), ["$50.00", "$150.00", "$75.00"])
        XCTAssertEqual(answers("Price: $80\nTax: + 10%"), ["$80.00", "$88.00"])
        // The rest of the line is worked out first, as if the answer above were written in front.
        XCTAssertEqual(answers("1000\n+ 200 * 2"), ["1,000", "1,400"])
        XCTAssertEqual(answers("1000\n* 2 + 5"), ["1,000", "2,005"])
        XCTAssertEqual(answers("10 km\n+ 500 m in m"), ["10 km", "10,500 m"])
        XCTAssertEqual(answers("1000\nplus 200\ntimes 3\nminus 600\ndivided by 4"), ["1,000", "1,200", "3,600", "3,000", "750"])
        XCTAssertEqual(answers("x = 5\n+ 3"), ["5", "8"])
        // Words between the two lines do not break the chain.
        XCTAssertEqual(answers("1000\nless the deposit\n- 200"), ["1,000", "", "800"])
        XCTAssertEqual(answers("1 km\n+ 5 kg"), ["1 km", "ERR: Can't add km and kg"])
    }

    func testLinesThatDoNotCarryOn() {
        // Nothing above, or a blank line or heading in between.
        XCTAssertEqual(answers("+ 200"), ["200"])
        XCTAssertEqual(answers("- 200"), ["-200"])
        XCTAssertEqual(answers("1000\n\n+ 200"), ["1,000", "", "200"])
        XCTAssertEqual(answers("1000\n# Next\n+ 200"), ["1,000", "", "200"])
        // A minus sign glued to its number is a negative number.
        XCTAssertEqual(answers("1000\n-200"), ["1,000", "-200"])
        // Bullets.
        XCTAssertEqual(answers("1000\n- Milk 3.50"), ["1,000", "3.5"])
        XCTAssertEqual(answers("1000\n* Milk 3.50"), ["1,000", "3.5"])
        XCTAssertEqual(answers("1000\n*note*"), ["1,000", ""])
        // An assignment is never a continuation.
        XCTAssertEqual(answers("1000\ny = + 3"), ["1,000", "3"])
    }

    func testCarriedLinesAreCountedOnce() {
        XCTAssertEqual(sum("1000\n+ 200"), "1,200")
        XCTAssertEqual(Engine.evaluate("1000\n+ 200", settings: Fixture.settings()).stats().count, 1)
        // Taking amounts off step by step totals the same as listing them as negatives.
        XCTAssertEqual(answers("5000\n- 1200\n- 300\ntotal"), ["5,000", "3,800", "3,500", "3,500"])
        XCTAssertEqual(answers("5000\n-1200\n-300\ntotal"), ["5,000", "-1,200", "-300", "3,500"])
        XCTAssertEqual(sum("5000\n- 1200\n- 300"), "3,500")
        // Adding to a total does not add the total to itself.
        XCTAssertEqual(answers("100\n50\ntotal\n+ 10%"), ["100", "50", "150", "165"])
        XCTAssertEqual(sum("100\n50\ntotal\n+ 10%"), "165")
        XCTAssertEqual(answers("Coffee 4 #food\n+ 1 #food\ntotal of #food"), ["4", "5", "5"])
    }

    func testContinuationSpans() {
        let line = Engine.evaluate("1000\n+ 200", settings: Fixture.settings()).lines[1]
        XCTAssertEqual(line.spans.map(\.kind), [.op, .number])
    }

    func testSubtotals() {
        let note = """
        Mains 192
        Wine 54
        subtotal

        Dessert 56
        Coffee 20
        subtotal

        grand total
        """
        XCTAssertEqual(answers(note), ["192", "54", "246", "", "56", "20", "76", "", "322"])
        XCTAssertEqual(sum(note), "322")
        // A heading starts a subtotal afresh; a blank line does not.
        XCTAssertEqual(answers("10\n# Next\n20\nsubtotal"), ["10", "", "20", "20"])
        XCTAssertEqual(answers("10\n\n20\nsubtotal"), ["10", "", "20", "30"])
        // "total" still adds up its own block and skips the subtotals in it.
        XCTAssertEqual(answers("10\n20\nsubtotal\n30\nsubtotal\ntotal"), ["10", "20", "30", "30", "30", "60"])
        // A grand total adds the subtotals above it, across headings, up to the previous grand total.
        XCTAssertEqual(answers("# A\n10\nsubtotal\n# B\n20\nsubtotal\n# All\ngrand total\n5\nsubtotal\ngrand total"),
                       ["", "10", "10", "", "20", "20", "", "30", "5", "5", "5"])
        // With no subtotals it adds everything above.
        XCTAssertEqual(answers("10\n\n20\ngrand total"), ["10", "", "20", "30"])
        XCTAssertEqual(answers("Food subtotal"), [""])
        XCTAssertEqual(answers("10\nFood subtotal #x\n5\nsub total"), ["10", "10", "5", "5"])
        XCTAssertEqual(answers("$10\n€8\nsubtotal"), ["$10.00", "€8.00", "$20.00"])
        XCTAssertEqual(answers("100\nsubtotal\n+ 10%"), ["100", "100", "110"])
        // As ordinary words they are still prose.
        XCTAssertEqual(answers("10\nSubtotal 500"), ["10", "500"])
        XCTAssertEqual(answers("10\nGrand total hotel 500"), ["10", "500"])
        XCTAssertEqual(answers("subtotal\ngrand total"), ["", ""])
        let kinds = Engine.evaluate("10\ngrand total", settings: Fixture.settings()).lines[1].spans.map(\.kind)
        XCTAssertEqual(kinds, [.keyword, .keyword])
        XCTAssertTrue(Engine.evaluate("10\nsubtotal", settings: Fixture.settings()).lines[1].isAggregate)
    }

    func testGlobalVariables() {
        var settings = Fixture.settings()
        settings.globals = "gst = 10%\nhourly rate = $85\nnot a variable\n\n# heading\n7 #tagged"
        XCTAssertEqual(answers("100 + gst\n2 * hourly rate", settings), ["110", "$170.00"])
        let result = Engine.evaluate("100 + gst", settings: settings)
        XCTAssertEqual(result.lines.count, 1)
        XCTAssertEqual(result.variableNames, ["gst", "hourly rate"])
        XCTAssertEqual(result.lines[0].spans.map(\.kind), [.number, .op, .variable])
        // A note can give a name its own value.
        XCTAssertEqual(answers("gst = 15%\n100 + gst", settings), ["15%", "115"])
        // Globals are not lines of the note: they are not counted, referred to or totalled.
        XCTAssertEqual(answers("5\nline 1 * 2\nprev + 1\nsum", settings), ["5", "10", "11", "26"])
        XCTAssertEqual(answers("prev + 1", settings), ["ERR: Nothing above to use"])
        XCTAssertEqual(answers("sum", settings), [""])
        XCTAssertEqual(answers("+ 5", settings), ["5"])
        XCTAssertEqual(answers("total of #tagged", settings), [""])
        XCTAssertEqual(sum("5\n6", settings), "11")
        // A changed global changes the answers that use it.
        settings.globals = "gst = 20%"
        XCTAssertEqual(answers("100 + gst\n2 * hourly rate", settings), ["120", ""])
        settings.globals = ""
        XCTAssertEqual(answers("100 + gst", settings), [""])
    }

    /// The answer cache must not change any of this.
    func testCachedAnswersMatch() {
        var settings = Fixture.settings()
        settings.globals = "gst = 10%"
        let notes = [
            "1000\n+ 200\n* 2\ntotal", "1000\n+ 200\n\n+ 200", "10\n20\nsubtotal\n\n30\nsubtotal\ngrand total",
            "100 + gst\n+ gst\nsubtotal", "5000\n- 1200\n- 300\ntotal\n+ 10%",
        ]
        for _ in 0..<2 {
            for note in notes {
                let cached = Engine.evaluate(note, settings: settings, useCache: true)
                let fresh = Engine.evaluate(note, settings: settings, useCache: false)
                XCTAssertEqual(cached.lines.map(describe), fresh.lines.map(describe), note)
                XCTAssertEqual(cached.stats(), fresh.stats(), note)
            }
        }
    }
}
