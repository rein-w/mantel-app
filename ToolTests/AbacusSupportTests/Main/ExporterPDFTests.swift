import XCTest
import CoreGraphics
import PDFKit
@testable import AbacusSupport

final class ExporterPDFTests: XCTestCase {
    private func document(_ data: Data) -> CGPDFDocument? {
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGPDFDocument(provider)
    }

    private func manyLines(_ count: Int) -> [ExportLine] {
        (1...count).map { ExportLine(source: "Item \($0): \($0) * 2", result: "\($0 * 2)", plainResult: "\($0 * 2)") }
    }

    func testPDFStartsWithTheHeaderAndHasOnePageForAShortNote() throws {
        let data = Exporter.pdfData(for: Fixture.lines, options: Fixture.options)
        XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "%PDF")
        let pdf = try XCTUnwrap(document(data))
        XCTAssertEqual(pdf.numberOfPages, 1)
    }

    func testPDFPaginatesTwoHundredLines() throws {
        let data = Exporter.pdfData(for: manyLines(200), options: ExportOptions(title: "Long note", totalLine: "Total: 40,200"))
        XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "%PDF")
        let pdf = try XCTUnwrap(document(data))
        XCTAssertGreaterThan(pdf.numberOfPages, 1)
        // 200 lines of 16 pt on a page with 54 pt margins is five pages on A4 or US Letter.
        XCTAssertEqual(pdf.numberOfPages, 5)
    }

    func testPDFPageSizeFollowsTheRegion() throws {
        XCTAssertEqual(PaperSize.forRegion("US"), .usLetter)
        XCTAssertEqual(PaperSize.forRegion("CA"), .usLetter)
        XCTAssertEqual(PaperSize.forRegion("mx"), .usLetter)
        XCTAssertEqual(PaperSize.forRegion("AU"), .a4)
        XCTAssertEqual(PaperSize.forRegion("DE"), .a4)
        XCTAssertEqual(PaperSize.forRegion(nil), .a4)

        for paper in [PaperSize.usLetter, PaperSize.a4] {
            let data = Exporter.pdfData(for: Fixture.lines, options: Fixture.options, paper: paper)
            let page = try XCTUnwrap(document(data)?.page(at: 1))
            let box = page.getBoxRect(.mediaBox)
            XCTAssertEqual(box.width, paper.width, accuracy: 0.01)
            XCTAssertEqual(box.height, paper.height, accuracy: 0.01)
        }

        let current = try XCTUnwrap(document(Exporter.pdfData(for: Fixture.lines, options: Fixture.options))?.page(at: 1))
        XCTAssertEqual(current.getBoxRect(.mediaBox).width, PaperSize.current.width, accuracy: 0.01)
    }

    func testPDFContainsTheTextOfTheNote() throws {
        let data = Exporter.pdfData(for: Fixture.lines, options: Fixture.options)
        let text = try XCTUnwrap(PDFDocument(data: data)?.string)
        XCTAssertTrue(text.contains("Trip"), text)
        XCTAssertTrue(text.contains("Trip budget"), text)
        XCTAssertTrue(text.contains("Flights: 2 * 450"), text)
        XCTAssertTrue(text.contains("$360.00"), text)
        XCTAssertTrue(text.contains("booked in March"), text)
        XCTAssertTrue(text.contains("Total: $1,279.50"), text)
        XCTAssertFalse(text.contains("Page 1 of"), "a single page has no page number")
    }

    func testPDFNumbersPagesWhenThereAreSeveral() throws {
        let data = Exporter.pdfData(for: manyLines(200), options: ExportOptions(title: "Long note"))
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        let count = pdf.pageCount
        XCTAssertGreaterThan(count, 1)
        XCTAssertTrue(try XCTUnwrap(pdf.page(at: 0)?.string).contains("Page 1 of \(count)"))
        XCTAssertTrue(try XCTUnwrap(pdf.page(at: count - 1)?.string).contains("Page \(count) of \(count)"))
    }

    func testPDFOfAnEmptyNoteIsStillAValidOnePageDocument() throws {
        let data = Exporter.pdfData(for: [], options: ExportOptions(title: ""))
        XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "%PDF")
        XCTAssertEqual(try XCTUnwrap(document(data)).numberOfPages, 1)
    }

    func testLayoutKeepsTextInsideTheMargins() {
        let long = String(repeating: "a very long calculation line ", count: 12) + "+ 1"
        let lines = [
            ExportLine(source: long, result: "1"),
            ExportLine(source: "short", result: String(repeating: "9", count: 140)),
            ExportLine(source: "// " + String(repeating: "a long comment ", count: 20), isComment: true),
        ]
        let paper = PaperSize.a4
        let layout = DocumentLayout(lines: lines, options: ExportOptions(title: String(repeating: "Title ", count: 40), totalLine: "Total: 1"),
                                    paper: paper)
        XCTAssertEqual(layout.pages.count, 1)
        var textLines = 0
        for operation in layout.pages[0].operations {
            switch operation {
            case let .text(line, x, baseline):
                textLines += 1
                XCTAssertGreaterThanOrEqual(x, DocumentLayout.margin - 0.5)
                XCTAssertLessThanOrEqual(x + DocumentLayout.visibleWidth(of: line), paper.width - DocumentLayout.margin + 0.5)
                XCTAssertGreaterThan(baseline, DocumentLayout.margin)
                XCTAssertLessThan(baseline, paper.height - DocumentLayout.margin)
            case let .rule(y, from, to):
                XCTAssertEqual(from, DocumentLayout.margin)
                XCTAssertEqual(to, paper.width - DocumentLayout.margin)
                XCTAssertLessThan(y, paper.height - DocumentLayout.margin)
            }
        }
        // Everything wrapped: far more drawn lines than source lines.
        XCTAssertGreaterThan(textLines, 10)
    }

    @MainActor
    func testPrintViewOffersTheSamePagesAsThePDF() throws {
        let lines = manyLines(200)
        let options = ExportOptions(title: "Long note")
        let paper = PaperSize.a4
        let pdf = try XCTUnwrap(document(Exporter.pdfData(for: lines, options: options, paper: paper)))
        let view = PrintPagesView(lines: lines, options: options, paper: paper)
        XCTAssertEqual(view.pageCount, pdf.numberOfPages)
        XCTAssertEqual(view.frame.height, paper.height * CGFloat(view.pageCount), accuracy: 0.01)
        // Page 1 is the top slice.
        XCTAssertEqual(view.rectForPage(1).maxY, view.frame.height, accuracy: 0.01)
        XCTAssertEqual(view.rectForPage(view.pageCount).minY, 0, accuracy: 0.01)
    }
}

/// Writes sample PDFs for a visual check when ABACUS_PDF_PREVIEW_DIR is set; skipped otherwise.
final class ExporterPDFPreviewTests: XCTestCase {
    func testWritePreviewFiles() throws {
        guard let folder = ProcessInfo.processInfo.environment["ABACUS_PDF_PREVIEW_DIR"], !folder.isEmpty else {
            throw XCTSkip("Set ABACUS_PDF_PREVIEW_DIR to write sample PDFs")
        }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var lines = Fixture.lines
        lines.append(ExportLine(source: ""))
        lines.append(ExportLine(source: "## Getting around", isHeader: true))
        lines.append(ExportLine(source: "Car hire for the week including the extra insurance, a child seat, one tank of fuel and the airport pick-up fee: 7 * 68 + 45 + 30 + 95 + 25",
                                result: "$671.00", plainResult: "671"))
        lines.append(ExportLine(source: "Train: 2 * 34.50 in EUR", result: "€69.00", plainResult: "69"))
        lines.append(ExportLine(source: "// prices checked on the operator's site, may change before we book", isComment: true))
        lines.append(ExportLine(source: "distance = 412 km in miles", result: "256.0049 mi", plainResult: "256.0049"))
        try Exporter.write(lines, format: .pdf, options: Fixture.options, to: directory.appendingPathComponent("short.pdf"))

        let many = (1...200).map { ExportLine(source: "Item \($0): \($0) * 2", result: "\($0 * 2)", plainResult: "\($0 * 2)") }
        try Exporter.write(many, format: .pdf, options: ExportOptions(title: "Long note", totalLine: "Total: 40,200"),
                           to: directory.appendingPathComponent("long.pdf"))
    }
}
