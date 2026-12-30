import XCTest
import AbacusData
@testable import AbacusEngine

/// One-off calculations outside a note: the quick box, the Services menu and the Shortcuts action.
final class OneOffTests: XCTestCase {
    private func answer(to text: String, _ settings: EngineSettings = Fixture.settings()) -> String {
        switch Engine.answer(to: text, settings: settings) {
        case .answer(let answer): return normalized(answer.display) + " | " + answer.plain
        case .error(let message): return "ERR: " + message
        case .nothing: return "nothing"
        }
    }

    private func rewrite(_ text: String, _ style: Engine.AnswerStyle, _ settings: EngineSettings = Fixture.settings()) -> String? {
        Engine.rewrite(text, settings: settings, style: style).map(normalized)
    }

    func testAnswerToOneLine() {
        XCTAssertEqual(answer(to: "12 * 4"), "48 | 48")
        XCTAssertEqual(answer(to: "  1000 + 234.5  "), "1,234.5 | 1234.5")
        XCTAssertEqual(answer(to: "$20 + 15%"), "$23.00 | 23")
        XCTAssertEqual(answer(to: "5 km in m"), "5,000 m | 5000")
        XCTAssertEqual(answer(to: "1 km + 5 kg"), "ERR: Can't add km and kg")
        XCTAssertEqual(answer(to: ""), "nothing")
        XCTAssertEqual(answer(to: "   \n\n"), "nothing")
        XCTAssertEqual(answer(to: "just some words"), "nothing")
        XCTAssertEqual(answer(to: "// 5 + 5"), "nothing")
    }

    func testAnswerToSeveralLinesIsTheLastOne() {
        XCTAssertEqual(answer(to: "rate = 85\nhours = 6\nrate * hours"), "510 | 510")
        XCTAssertEqual(answer(to: "10\n20\ntotal\n"), "30 | 30")
        XCTAssertEqual(answer(to: "10\n20\nthanks"), "20 | 20")
        XCTAssertEqual(answer(to: "10\n1 km + 5 kg"), "ERR: Can't add km and kg")
        XCTAssertEqual(answer(to: "10\r\n20\r\nsum\r\n"), "30 | 30")
    }

    func testAnswerUsesGlobalVariables() {
        var settings = Fixture.settings()
        settings.globals = "gst = 10%"
        XCTAssertEqual(answer(to: "200 + gst", settings), "220 | 220")
    }

    func testAddingAnswers() {
        XCTAssertEqual(rewrite("12 * 4", .added), "12 * 4 = 48")
        XCTAssertEqual(rewrite("12 * 4  ", .added), "12 * 4 = 48")
        XCTAssertEqual(rewrite("12 * 4\n", .added), "12 * 4 = 48\n")
        XCTAssertEqual(rewrite("# Trip\nFlights: $420 * 2\nnotes here\nHotel 3 * $135\n\ngrand total", .added),
                       "# Trip\nFlights: $420 * 2 = $840.00\nnotes here\nHotel 3 * $135 = $405.00\n\ngrand total")
        // An answer that only repeats the line is left out.
        XCTAssertEqual(rewrite("42", .added), nil)
        XCTAssertEqual(rewrite("x = 5\nx * 1,000", .added), "x = 5\nx * 1,000 = 5,000")
        XCTAssertEqual(rewrite("1,234.5\n$20.00\n3 + 4", .added), "1,234.5\n$20.00\n3 + 4 = 7")
        XCTAssertEqual(rewrite("price = 3 * 4", .added), "price = 3 * 4 = 12")
        XCTAssertEqual(rewrite("rate = $85\nrate * 37.5", .added), "rate = $85\nrate * 37.5 = $3,187.50")
        XCTAssertEqual(rewrite("Lunch: $85\nTaxi 12\n5 km\n20%\n-5", .added), nil)
        XCTAssertEqual(rewrite("Lunch: $85 + 10%\n5 km in m", .added), "Lunch: $85 + 10% = $93.50\n5 km in m = 5,000 m")
        // Lines that cannot be answered stay as they are.
        XCTAssertEqual(rewrite("1 km + 5 kg\n2 + 2", .added), "1 km + 5 kg\n2 + 2 = 4")
        XCTAssertEqual(rewrite("no sums here", .added), nil)
        XCTAssertEqual(rewrite("", .added), nil)
        XCTAssertEqual(rewrite("a\r\n2 + 2\r\n", .added), "a\n2 + 2 = 4\n")
    }

    func testReplacingWithAnswers() {
        XCTAssertEqual(rewrite("12 * 4", .replaced), "48")
        XCTAssertEqual(rewrite("  5 km in m\n", .replaced), "5,000 m\n")
        XCTAssertEqual(rewrite("Lunch 12 + 6\nnotes\n$20 + 15%", .replaced), "18\nnotes\n$23.00")
        XCTAssertEqual(rewrite("42", .replaced), nil)
        XCTAssertEqual(rewrite("no sums here", .replaced), nil)
        XCTAssertEqual(rewrite("1 km + 5 kg", .replaced), nil)
    }
}
