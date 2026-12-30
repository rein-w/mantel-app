import XCTest
import AbacusData
@testable import AbacusEngine

final class SpanTests: XCTestCase {
    /// (text, kind) pairs of a line's spans.
    private func spans(_ line: String, _ doc: String? = nil) -> [(String, TokenKind)] {
        let result = Engine.evaluate(doc ?? line, settings: Fixture.settings())
        let target = result.lines.last!
        return target.spans.map { ((target.source as NSString).substring(with: $0.range), $0.kind) }
    }

    private func assertSpans(_ line: String, doc: String? = nil, _ expected: [(String, TokenKind)],
                             file: StaticString = #filePath, lineNumber: UInt = #line) {
        let actual = spans(line, doc)
        XCTAssertEqual(actual.map(\.0), expected.map(\.0), "texts of \(line)", file: file, line: lineNumber)
        XCTAssertEqual(actual.map(\.1), expected.map(\.1), "kinds of \(line)", file: file, line: lineNumber)
    }

    func testKinds() {
        assertSpans("Label: 10 km in m #tag // note", [
            ("Label:", .label), ("10", .number), ("km", .unit), ("in", .keyword), ("m", .unit), ("#tag", .tag), ("// note", .comment),
        ])
        assertSpans("# Heading", [("# Heading", .header)])
        assertSpans("  // note", [("// note", .comment)])
        assertSpans("\"quoted\" 5 + sqrt 16", [("\"quoted\"", .comment), ("5", .number), ("+", .op), ("sqrt", .function), ("16", .number)])
        assertSpans("Rent for March 1200", [("Rent", .text), ("for", .text), ("March", .text), ("1200", .number)])
        assertSpans("$10 + 5 euros", [("$", .unit), ("10", .number), ("+", .op), ("5", .number), ("euros", .unit)])
        assertSpans("20% of 2 pi", [("20", .number), ("%", .unit), ("of", .keyword), ("2", .number), ("pi", .constant)])
        assertSpans("50 as a % of 200", [("50", .number), ("as", .keyword), ("a", .keyword), ("%", .keyword), ("of", .keyword), ("200", .number)])
        assertSpans("today + 2 weeks", [("today", .date), ("+", .op), ("2", .number), ("weeks", .unit)])
        assertSpans("8 Jan 2027 9am", [("8", .date), ("Jan", .date), ("2027", .date), ("9", .date), ("am", .date)])
        assertSpans("tax rate = 10%", [("tax", .variable), ("rate", .variable), ("=", .op), ("10", .number), ("%", .unit)])
        assertSpans("100 + tax rate", doc: "tax rate = 10%\n100 + tax rate",
                    [("100", .number), ("+", .op), ("tax", .variable), ("rate", .variable)])
        assertSpans("sum", doc: "1\nsum", [("sum", .keyword)])
        assertSpans("prev * 2", doc: "1\nprev * 2", [("prev", .keyword), ("*", .op), ("2", .number)])
        assertSpans("total of #food", doc: "1 #food\ntotal of #food", [("total", .keyword), ("of", .keyword), ("#food", .tag)])
        assertSpans("255 in hex", [("255", .number), ("in", .keyword), ("hex", .keyword)])
    }

    func testSpansUseUTF16Offsets() {
        // The emoji takes two UTF-16 units; ranges after it must still line up.
        assertSpans("🍕 pizza: 2 × €9", [("🍕 pizza:", .label), ("2", .number), ("×", .op), ("€", .unit), ("9", .number)])
        let line = Engine.evaluate("  café 🍕 12 km", settings: Fixture.settings()).lines[0]
        XCTAssertEqual(line.display, "12 km")
        let last = line.spans.last!
        XCTAssertEqual((line.source as NSString).substring(with: last.range), "km")
    }

    static let samples: [String] = [
        "", "   ", "# Heading", "// comment", "Label: 10 * 2", "Label:", "a: b: 5", "x = 5", "tax rate = 10%", "5 + 5 = ten",
        "1,234.56 + 5 300", "$2k + 2M eur", "6 (3)", "1 meter 20 cm", "3 nights $120", "Rent for March 1200",
        "60 km/h × 30 min", "$50 / $20", "5 km + 3 kg", "5 kg in m", "20% of what is 30", "50 to 75 is what %",
        "30 is what % of 150", "30 is 20% of what", "50 as a % of 200", "sqrt(16) + root 3 (8) + log 2 (8)",
        "round(3.14159; 2)", "max(1, 2; 3)", "sin 45° + cos(pi)", "255 in hex", "1/3 to 2 dp", "0.25 as %",
        "today + 2 weeks", "next friday + 2 weeks", "8 Jan 2027 - 3 months", "January 8, 2027 at 9am",
        "2:30 pm PST in Sydney", "8 Jan 2027 9am Sydney in New York", "PST time", "time in Sydney", "gmt+2 time",
        "Lunch 12.50 #food \"with Bob\" // note", "total of #food", "sum", "prev * 2", "line 1 + line2",
        "Dinner (with Bob) 50", "5-star hotel 200", "e-bike 500", "- Milk 3.50", "(((", ")))", "((1+2)", "1 +", "+ 1", "* 2",
        "5 ft 3\"", "5′ 3″", "100 °C in °F", "$160 per day to $/hour", "A$10 + US$5 + 10$", "🍕 pizza: 2 × €9 #food",
        "naïve café 12 µm in nm", "1 | 2 xor 3 & 1 << 2 >> 1", "= 5", "==", "5 = = 5", ":", ": 5", "\"unterminated 5", "#", "5 #",
        "10 m / 2 s^2", "2^3^2", "-$5", "$", "€", "% of 5", "of on off in to as", "in", "per", "5 per", "is what %",
        "what is 5", "1e400", "0x", "0b2", "1.2.3", "1..2", "8/1/2027", "99/99/9999", "25:99", "12:30:45 pm",
    ]

    func testSpansAreOrderedDisjointAndInRange() {
        let doc = Engine.evaluate(SpanTests.samples.joined(separator: "\n"), settings: Fixture.settings())
        XCTAssertEqual(doc.lines.count, SpanTests.samples.count)
        for line in doc.lines { assertValidSpans(line) }
    }

    /// Pseudo-random mixtures of fragments: nothing may crash, and spans must stay valid.
    func testRandomLinesNeverBreakInvariants() {
        let fragments = [
            "5", "12.5", "1,000", "0xFF", "$", "€", "%", "km", "m", "kg", "h", "min", "in", "to", "as", "of", "on", "off",
            "is", "what", "a", "+", "-", "*", "/", "^", "(", ")", ";", ",", "=", ":", "#tag", "\"q\"", "//", "sqrt", "log",
            "round", "max", "min", "sum", "total", "prev", "line", "today", "next", "friday", "Jan", "2027", "9am", "2:30",
            "pm", "PST", "Sydney", "New", "York", "time", "now", "x", "tax", "rate", "pi", "e", "hex", "dp", "per", "and",
            "USD", "euros", "dollars", "2027-01-08", "8/1/2027", "°", "°C", "²", "sq", "cubic", "k", "M", "million", "th",
            "<<", "|", "&", "xor", "mod", "🍕", "é", " ", "  ",
        ]
        var state: UInt64 = 0x9E3779B97F4A7C15
        func next() -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int(truncatingIfNeeded: state >> 33)
        }
        var lines = ["x = 5", "tax rate = 10%", "box = 12 kg"]
        for _ in 0..<1500 {
            var parts: [String] = []
            for _ in 0..<(1 + next() % 8) { parts.append(fragments[next() % fragments.count]) }
            lines.append(parts.joined(separator: next() % 4 == 0 ? "" : " "))
        }
        let doc = Engine.evaluate(lines.joined(separator: "\n"), settings: Fixture.settings())
        XCTAssertEqual(doc.lines.count, lines.count)
        for line in doc.lines {
            assertValidSpans(line)
            switch line.kind {
            case .value:
                XCTAssertFalse(line.display.isEmpty, "value without display: \(line.source)")
                XCTAssertNil(line.errorMessage)
            case .error:
                XCTAssertEqual(line.display, "")
                XCTAssertFalse((line.errorMessage ?? "").isEmpty, "error without message: \(line.source)")
            default:
                XCTAssertEqual(line.display, "")
                XCTAssertNil(line.errorMessage)
            }
        }
        _ = doc.stats()
    }

    private func assertValidSpans(_ line: LineResult, file: StaticString = #filePath, lineNumber: UInt = #line) {
        let length = (line.source as NSString).length
        var cursor = 0
        for span in line.spans {
            XCTAssertGreaterThan(span.range.length, 0, "empty span in: \(line.source)", file: file, line: lineNumber)
            XCTAssertGreaterThanOrEqual(span.range.location, cursor, "overlapping or unordered spans in: \(line.source)", file: file, line: lineNumber)
            XCTAssertLessThanOrEqual(NSMaxRange(span.range), length, "span out of range in: \(line.source)", file: file, line: lineNumber)
            cursor = NSMaxRange(span.range)
        }
    }
}
