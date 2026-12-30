import CoreGraphics
import Testing
@testable import GrabCore

private func line(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, height: CGFloat = 30) -> TextLine {
    TextLine(text: text, box: CGRect(x: x, y: y, width: width, height: height), confidence: 1)
}
private func layout(_ lines: [TextLine], codes: [String] = [], breaks: Bool = true, code: Bool = false) -> String {
    var o = ReadOptions(); o.keepLineBreaks = breaks; o.codeMode = code
    return TextLayout.text(lines: lines, codes: codes, options: o)
}

@Suite struct TextLayoutTests {
    let two = [line("One,", 20, 20, 80), line("two.", 20, 62, 80)]
    let columns = [line("First column one", 20, 20, 220), line("Second column one", 600, 20, 250),
                   line("First column two", 20, 70, 220), line("Second column two", 600, 70, 250)]

    @Test func keepsLineBreaks() { #expect(layout(two) == "One,\ntwo.") }
    @Test func joinsLines() { #expect(layout(two, breaks: false) == "One, two.") }
    @Test func keepsParagraphGap() {
        #expect(layout([line("One,", 20, 20, 80), line("two.", 20, 110, 80)], breaks: false) == "One,\n\ntwo.")
    }
    @Test func roomyLinesAreNotParagraphs() {
        let l = (0..<4).map { line("line \($0)", 20, CGFloat($0) * 50, 80, height: 24) }
        #expect(layout(l) == "line 0\nline 1\nline 2\nline 3")
    }
    @Test func findsParagraphInTightText() {
        let l = [0, 34, 68, 120, 154].map { line("x", 20, $0, 80, height: 25) }
        #expect(layout(l) == "x\nx\nx\n\nx\nx")
    }
    @Test func sortsShuffledLines() { #expect(layout(two.reversed()) == "One,\ntwo.") }
    @Test func readsColumns() {
        #expect(layout(columns) == "First column one\nFirst column two\nSecond column one\nSecond column two")
    }
    @Test func headingAboveColumnsStaysFirst() {
        let heading = line("A heading that runs across both of the columns", 20, -30, 830)
        #expect(layout([heading] + columns).hasPrefix("A heading that runs across both of the columns\nFirst column one\nFirst column two\n"))
    }
    @Test func readsLabelsAcross() {
        let l = [line("Total", 20, 20, 80), line("$42.00", 400, 20, 100), line("Due", 20, 70, 60), line("14 January", 400, 70, 160)]
        #expect(layout(l) == "Total\t$42.00\nDue\t14 January")
        #expect(layout(l, breaks: false) == "Total\t$42.00\nDue\t14 January")
    }
    @Test func keepsCodeIndent() {
        #expect(layout([line("if x {", 20, 20, 60), line("return", 60, 60, 60)], code: true) == "if x {\n    return")
    }
    @Test func joinsJapaneseWithoutSpaces() {
        #expect(layout([line("日本", 20, 20, 60), line("語です", 20, 62, 90)], breaks: false) == "日本語です")
    }
    @Test func appendsCodes() {
        #expect(layout([line("Scan me", 20, 20, 100)], codes: ["https://example.com"]) == "Scan me\nhttps://example.com")
    }
    @Test func emptyInput() { #expect(layout([]) == "") }
}
