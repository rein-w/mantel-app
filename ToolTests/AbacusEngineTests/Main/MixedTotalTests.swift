import XCTest
import AbacusData
@testable import AbacusEngine

/// Totals over lines where some have a currency or unit and some are plain numbers.
final class MixedTotalTests: XCTestCase {
    private func last(_ note: String) -> String { answers(note).last ?? "" }
    private func footer(_ note: String) -> DocumentStats { Engine.evaluate(note, settings: Fixture.settings()).stats() }

    func testPlainNumbersJoinTheCurrencyOfTheOthers() {
        // The same as writing "$840 + 405", whichever comes first.
        XCTAssertEqual(last("$840\n405\ntotal"), "$1,245.00")
        XCTAssertEqual(last("405\n$840\ntotal"), "$1,245.00")
        XCTAssertEqual(last("Taxi 45\nFlights $840\nHotel 3 * $135\nsum"), "$1,290.00")
        XCTAssertEqual(last("$10\n20\n30\naverage"), "$20.00")
        XCTAssertEqual(last("$10\n20\n30\ncount"), "3")
        XCTAssertEqual(last("$10\n20\n30\nmax"), "$30.00")
        XCTAssertEqual(last("20\n$10\n30\nmin"), "$10.00")
        XCTAssertEqual(last("5 km\n300\n2 km\nsum"), "ERR: Can't add a plain number to km")
    }

    func testANamedNumberThatAnotherLineReadsStaysOut() {
        // "nights" is an input of the hotel line, not six dollars.
        XCTAssertEqual(last("Flights $840\nnights = 6\nHotel nights * $135\ntotal"), "$1,650.00")
        XCTAssertEqual(last("nights = 6\nFlights $840\nHotel nights * $135\ntotal"), "$1,650.00")
        // Named lines that nothing reads count like any other line.
        XCTAssertEqual(last("rate = $85\nhours = 6\ntotal"), "$91.00")
        XCTAssertEqual(last("rent = $1450\nbills = $210\ntotal"), "$1,660.00")
        XCTAssertEqual(last("rent = 1450\nbills = 210\ntotal"), "1,660")
    }

    func testOtherKindsOfTotal() {
        XCTAssertEqual(last("$10 #a\n5 #a\n7\ntotal of #a"), "$15.00")
        XCTAssertEqual(last("10\n$5\n€8\nsubtotal"), "$25.00")
        XCTAssertEqual(last("10\n$5\nsubtotal\n\n3\n$2\nsubtotal\ngrand total"), "$20.00")
        XCTAssertEqual(last("$100\n+ 50\n25\ntotal"), "$175.00")
        // Units that cannot be added give a message; percentages are not amounts and stay out.
        XCTAssertEqual(last("$10\n5 km\ntotal"), "ERR: Can't add $ and km in one total")
        XCTAssertEqual(last("$10\n20%\n5\ntotal"), "$15.00")
    }

    func testFunctions() {
        check([("sum($10, 5)", "$15.00"), ("sum(5, $10)", "$15.00"), ("max(5, $10)", "$10.00"), ("min(20, $10, 30)", "$10.00"),
               ("average of $10, 20 and 30", "$20.00"), ("sum(1 km, 500 m, 2)", "ERR: Can't add a plain number to km"), ("sum(1 km, 500 m)", "1.5 km")])
    }

    func testFooterStatistics() {
        XCTAssertEqual(footer("$840\n405").sum, "$1,245.00")
        XCTAssertEqual(footer("405\n$840").sum, "$1,245.00")
        XCTAssertEqual(footer("405\n$840").count, 2)
        XCTAssertEqual(footer("Flights $840\nnights = 6\nHotel nights * $135").sum, "$1,650.00")
        XCTAssertEqual(footer("rent = 1450\nbills = 210").sum, "1,660")
        let only = Engine.evaluate("$840\n405\n5 km", settings: Fixture.settings()).stats(forLines: IndexSet([1, 2]))
        XCTAssertEqual(only.sum, "")
        XCTAssertEqual(only.count, 2)
    }
}
