import XCTest
@testable import AbacusSupport

/// A small note with every kind of line: heading, labelled calculations, a comment, a blank line,
/// a line with commas, quotes and pipes, and a line of plain words.
enum Fixture {
    static let awkward = "Snacks, \"treats\" | misc: 12.5 + 7"

    static let lines: [ExportLine] = [
        ExportLine(source: "# Trip budget", isHeader: true),
        ExportLine(source: "Flights: 2 * 450", result: "900", plainResult: "900"),
        ExportLine(source: "Hotel: 3 nights * $120", result: "$360.00", plainResult: "360"),
        ExportLine(source: "// booked in March", isComment: true),
        ExportLine(source: ""),
        ExportLine(source: awkward, result: "19.5", plainResult: "19.5"),
        ExportLine(source: "Remember passports"),
    ]

    static let options = ExportOptions(title: "Trip", totalLine: "Total: $1,279.50")
    static let plainOptions = ExportOptions(title: "Trip")
}

final class ExporterTextTests: XCTestCase {
    private func export(_ format: ExportFormat, _ options: ExportOptions = Fixture.options,
                        _ lines: [ExportLine] = Fixture.lines) -> String {
        Exporter.string(for: lines, format: format, options: options)
    }

    // MARK: Plain text

    func testPlainTextIsTheNoteAsTyped() {
        let expected = """
        # Trip budget
        Flights: 2 * 450
        Hotel: 3 nights * $120
        // booked in March

        Snacks, "treats" | misc: 12.5 + 7
        Remember passports
        """
        XCTAssertEqual(export(.plainText), expected)
    }

    func testPlainTextKeepsWhitespace() {
        let lines = [ExportLine(source: "  indented  ", result: "1"), ExportLine(source: "\tTabbed")]
        XCTAssertEqual(export(.plainText, Fixture.plainOptions, lines), "  indented  \n\tTabbed")
    }

    // MARK: Text with answers

    func testTextWithAnswersAlignsARightHandColumn() {
        // Longest source with an answer is 33 characters, widest answer 7: column 33, two spaces, answers end at 42.
        let expected = [
            "# Trip budget",
            "Flights: 2 * 450" + String(repeating: " ", count: 17) + "  " + "    900",
            "Hotel: 3 nights * $120" + String(repeating: " ", count: 11) + "  " + "$360.00",
            "// booked in March",
            "",
            "Snacks, \"treats\" | misc: 12.5 + 7" + "  " + "   19.5",
            "Remember passports",
            String(repeating: "-", count: 42),
            String(repeating: " ", count: 26) + "Total: $1,279.50",
        ].joined(separator: "\n")
        XCTAssertEqual(export(.textWithAnswers), expected)
    }

    func testTextWithAnswersEveryAnswerEndsInTheSameColumn() {
        let output = export(.textWithAnswers).components(separatedBy: "\n")
        let answered = Fixture.lines.enumerated().filter { !$0.element.result.isEmpty }
        XCTAssertEqual(answered.count, 3)
        for (index, line) in answered {
            XCTAssertEqual(output[index].count, 42, output[index])
            XCTAssertTrue(output[index].hasSuffix(line.result))
        }
        XCTAssertEqual(output.last?.count, 42)
    }

    func testTextWithAnswersWithoutTotalHasNoRule() {
        let output = export(.textWithAnswers, Fixture.plainOptions)
        XCTAssertFalse(output.contains("---"))
        XCTAssertEqual(output.components(separatedBy: "\n").count, Fixture.lines.count)
    }

    func testTextWithAnswersCapsTheColumnAtSixtyCharacters() {
        let long = String(repeating: "x", count: 70)
        let lines = [
            ExportLine(source: "a + b", result: "3"),
            ExportLine(source: long, result: "1,000"),
        ]
        let output = export(.textWithAnswers, Fixture.plainOptions, lines).components(separatedBy: "\n")
        // Column 60, two spaces, answers five wide.
        XCTAssertEqual(output[0], "a + b" + String(repeating: " ", count: 55) + "  " + "    3")
        XCTAssertEqual(output[0].count, 67)
        // The long line pushes its own answer out by two spaces.
        XCTAssertEqual(output[1], long + "  1,000")
    }

    func testTextWithAnswersCountsCharactersNotBytes() {
        let lines = [
            ExportLine(source: "café ☕️ × 2", result: "€7"),
            ExportLine(source: "tea × 3", result: "€9.50"),
        ]
        let output = export(.textWithAnswers, Fixture.plainOptions, lines).components(separatedBy: "\n")
        XCTAssertEqual(output[0].count, output[1].count)
        XCTAssertEqual(output[0].count, "café ☕️ × 2".count + 2 + 5)
    }

    func testTextWithAnswersWithNothingToAlignIsThePlainNote() {
        let lines = [ExportLine(source: "# Notes", isHeader: true), ExportLine(source: "just words")]
        XCTAssertEqual(export(.textWithAnswers, Fixture.plainOptions, lines), "# Notes\njust words")
    }

    // MARK: Markdown

    func testMarkdownShape() {
        let expected = """
        # Trip budget

        | Line | Answer |
        | :--- | ---: |
        | Flights: 2 \\* 450 | 900 |
        | Hotel: 3 nights \\* $120 | $360.00 |

        *booked in March*

        | Line | Answer |
        | :--- | ---: |
        | Snacks, "treats" \\| misc: 12.5 + 7 | 19.5 |

        Remember passports

        **Total: $1,279.50**

        """
        XCTAssertEqual(export(.markdown), expected)
    }

    func testMarkdownDoesNotRepeatATitleWhenTheNoteStartsWithAHeading() {
        let output = export(.markdown)
        XCTAssertTrue(output.hasPrefix("# Trip budget\n"))
        XCTAssertFalse(output.contains("# Trip\n"))
    }

    func testMarkdownAddsTheTitleWhenTheNoteHasNoHeading() {
        let lines = [
            ExportLine(source: ""),
            ExportLine(source: "1 + 1", result: "2", plainResult: "2"),
            ExportLine(source: "2 + 2", result: "4", plainResult: "4"),
            ExportLine(source: "## Later", isHeader: true),
        ]
        let expected = """
        # Trip

        | Line | Answer |
        | :--- | ---: |
        | 1 + 1 | 2 |
        | 2 + 2 | 4 |

        ## Later

        """
        XCTAssertEqual(export(.markdown, Fixture.plainOptions, lines), expected)
    }

    func testMarkdownTableRowsAllHaveTwoColumns() {
        let rows = export(.markdown).components(separatedBy: "\n").filter { $0.hasPrefix("|") }
        XCTAssertEqual(rows.count, 7) // two tables: header + divider each, three data rows
        XCTAssertEqual(rows.filter { $0 == "| :--- | ---: |" }.count, 2)
        for row in rows {
            // Three unescaped pipes: start, middle, end.
            let unescaped = row.replacingOccurrences(of: "\\|", with: "")
            XCTAssertEqual(unescaped.filter { $0 == "|" }.count, 3, row)
        }
    }

    // MARK: CSV

    func testCSV() {
        let expected = [
            "Line,Answer,Number",
            "# Trip budget,,",
            "Flights: 2 * 450,900,900",
            "Hotel: 3 nights * $120,$360.00,360",
            "// booked in March,,",
            "\"Snacks, \"\"treats\"\" | misc: 12.5 + 7\",19.5,19.5",
            "Remember passports,,",
        ].map { $0 + "\r\n" }.joined()
        XCTAssertEqual(export(.csv), expected)
    }

    func testCSVQuoting() {
        XCTAssertEqual(TextExport.csvField("plain"), "plain")
        XCTAssertEqual(TextExport.csvField(""), "")
        XCTAssertEqual(TextExport.csvField("1,259.3"), "\"1,259.3\"")
        XCTAssertEqual(TextExport.csvField("say \"hi\""), "\"say \"\"hi\"\"\"")
        XCTAssertEqual(TextExport.csvField("two\nlines"), "\"two\nlines\"")
        XCTAssertEqual(TextExport.csvField("carriage\r\nreturn"), "\"carriage\r\nreturn\"")
        XCTAssertEqual(TextExport.csvField(" spaces kept "), " spaces kept ")
    }

    func testCSVQuotesAnswersWithGroupingCommas() {
        let lines = [ExportLine(source: "rent * 12", result: "14,400", plainResult: "14400")]
        XCTAssertEqual(export(.csv, Fixture.plainOptions, lines), "Line,Answer,Number\r\nrent * 12,\"14,400\",14400\r\n")
    }

    func testCSVSkipsBlankLinesOnly() {
        let rows = export(.csv).components(separatedBy: "\r\n")
        XCTAssertEqual(rows.count, 8) // header, six lines, and the empty piece after the final line end
        XCTAssertEqual(rows.last, "")
    }

    // MARK: Clipboard

    func testClipboardText() {
        let expected = """
        # Trip budget
        Flights: 2 * 450 = 900
        Hotel: 3 nights * $120 = $360.00
        // booked in March

        Snacks, "treats" | misc: 12.5 + 7 = 19.5
        Remember passports
        """
        XCTAssertEqual(Exporter.clipboardText(for: Fixture.lines), expected)
    }

    // MARK: Files

    func testWriteProducesUTF8Files() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("abacus-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let lines = Fixture.lines + [ExportLine(source: "café × 2", result: "€7", plainResult: "7")]
        for format in ExportFormat.allCases {
            let url = folder.appendingPathComponent("note").appendingPathExtension(format.fileExtension)
            try Exporter.write(lines, format: format, options: Fixture.options, to: url)
            let data = try Data(contentsOf: url)
            if format == .pdf {
                XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "%PDF")
            } else {
                XCTAssertEqual(String(data: data, encoding: .utf8), Exporter.string(for: lines, format: format, options: Fixture.options))
            }
            // Writing again replaces the file.
            try Exporter.write(lines, format: format, options: Fixture.options, to: url)
        }
        XCTAssertEqual(Exporter.string(for: lines, format: .pdf, options: Fixture.options), "")
    }

    func testFormatMetadata() {
        XCTAssertEqual(ExportFormat.allCases.map(\.fileExtension), ["txt", "txt", "md", "csv", "pdf"])
        XCTAssertEqual(ExportFormat.textWithAnswers.displayName, "Text with Answers")
    }
}
