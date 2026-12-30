import XCTest
@testable import AbacusSupport

final class NoteCopyTests: XCTestCase {
    func testWithAnswersMatchesCopyAll() {
        let copy = Exporter.copy(Fixture.lines, style: .withAnswers)
        XCTAssertEqual(copy.text, Exporter.clipboardText(for: Fixture.lines))
        XCTAssertNil(copy.html)
    }

    func testNoteOnlyIsTheNoteAsTyped() {
        XCTAssertEqual(Exporter.copy(Fixture.lines, style: .textOnly).text, Fixture.lines.map(\.source).joined(separator: "\n"))
    }

    func testAnswersOnly() {
        XCTAssertEqual(Exporter.copy(Fixture.lines, style: .answersOnly).text, "900\n$360.00\n19.5")
        XCTAssertEqual(Exporter.copy([ExportLine(source: "hello")], style: .answersOnly).text, "")
    }

    func testTable() {
        let copy = Exporter.copy([
            ExportLine(source: "Rent\t2 * 5", result: "10", plainResult: "10"),
            ExportLine(source: ""),
            ExportLine(source: "a < b & c"),
            ExportLine(source: "+ 200", result: "210", plainResult: "210"),
        ], style: .table)
        XCTAssertEqual(copy.text, "Rent 2 * 5\t10\na < b & c\t\n+ 200\t210")
        XCTAssertEqual(copy.html?.components(separatedBy: "<tr>").count, 4)
        XCTAssertTrue(copy.html?.contains("a &lt; b &amp; c") ?? false)
    }
}
