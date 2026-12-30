import XCTest
import AbacusData
@testable import AbacusEngine

/// The line cache must never change an answer: every note here is evaluated through the cache
/// (which carries over from one note to the next, as it does while typing) and again from scratch.
final class CacheTests: XCTestCase {
    private func fingerprint(_ doc: DocumentResult) -> [String] {
        doc.lines.map { line in
            let spans = line.spans.map { "\($0.range.location)+\($0.range.length):\($0.kind)" }.joined(separator: ",")
            return "\(line.lineIndex)|\(line.source)|\(line.kind)|\(line.display)|\(line.plain)|\(line.errorMessage ?? "-")|"
                + "\(line.isAggregate)|\(line.assignedVariable ?? "-")|\(line.tags)|\(spans)"
        }
    }

    private func assertSame(_ text: String, settings: EngineSettings, file: StaticString = #filePath, line: UInt = #line) {
        let cached = Engine.evaluate(text, settings: settings)
        let fresh = Engine.evaluate(text, settings: settings, useCache: false)
        XCTAssertEqual(fingerprint(cached), fingerprint(fresh), "note:\n\(text)", file: file, line: line)
        XCTAssertEqual(cached.variableNames, fresh.variableNames, file: file, line: line)
        XCTAssertEqual(cached.stats(), fresh.stats(), file: file, line: line)
        XCTAssertEqual(cached.stats(forLines: IndexSet(integersIn: 0..<2)), fresh.stats(forLines: IndexSet(integersIn: 0..<2)),
                       file: file, line: line)
    }

    func testEditingSequencesMatchUncachedAnswers() {
        let settings = Fixture.settings()
        let steps = [
            "5 km\n10 + 5\n$20 in EUR",
            // The same lines again, moved down by a heading and a blank line.
            "# Trip\n\n5 km\n10 + 5\n$20 in EUR",
            // A word that was a unit becomes a variable, then stops being one.
            "km = 3\n5 km\n10 + 5",
            "5 km\n10 + 5",
            "kg = 2\n5 km\n10 + 5",
            // Single letters stay case-sensitive.
            "M = 3\n5 m\n5 M",
            "5 m\n5 M",
            // A variable's value changes while the lines that read it keep their text.
            "rate = 10\nrate * 2\n7 + 1\nprev + 1",
            "rate = 12\nrate * 2\n7 + 1\nprev + 1",
            "rate = 12\n\nrate * 2\n7 + 2\nprev + 1",
            // Sums, tags and line references read other lines.
            "10\n20\nsum\naverage\ncount",
            "10\n25\nsum\naverage\ncount",
            "Lunch 12 #food\nBus 3 #travel\ntotal of #food\nline 1 + 1",
            "Lunch 15 #food\nBus 3 #travel\ntotal of #food\nline 1 + 1",
            "Bus 3 #travel\nLunch 15 #food\ntotal of #food\nline 1 + 1",
            // CSS settings change what an unchanged line means.
            "2 em in px\n1 inch in px",
            "em = 20px\n2 em in px\n1 inch in px",
            "ppi = 326\n2 em in px\n1 inch in px",
            "2 em in px\n1 inch in px",
            // Assignments reused from the cache still define their variable.
            "a = 5\nb = 7\na * b",
            "b = 7\na = 5\na * b\na = 6\na * b",
            // Dates depend on the clock.
            "today + 2 weeks\nnext friday\nfromunix(1446587186)\n8 Jan 2027 - today\nnow in UTC",
            // Errors and plain text.
            "5 km + 2 kg\njust words\n// note\n1 / 0\n10 USD in XXX",
            "total cost 500\nsum\n\nsum",
        ]
        // Twice over, so every note also meets a cache warmed by all the others.
        for _ in 0..<2 {
            for text in steps { assertSame(text, settings: settings) }
        }
    }

    func testSettingsThatChangeAnswersEmptyTheCache() {
        var settings = Fixture.settings()
        let text = "10 / 3\n$5 + $5\n10 USD in EUR\n8/1/2027"
        assertSame(text, settings: settings)
        settings.precision = 1
        assertSame(text, settings: settings)
        XCTAssertEqual(Engine.evaluate(text, settings: settings).lines[0].display, "3.3")
        settings.defaultDollarCurrency = "AUD"
        assertSame(text, settings: settings)
        var rates = settings.rates ?? RateStore.shared.table
        rates.rates["EUR"] = (rates.rates["EUR"] ?? 1) * 2
        settings.rates = rates
        assertSame(text, settings: settings)
        settings.locale = Locale(identifier: "en_AU")
        assertSame(text, settings: settings)
        settings.locale = Locale(identifier: "en_US")
        assertSame(text, settings: settings)
    }

    func testUnchangedLinesAreServedFromTheCache() {
        let settings = Fixture.settings()
        let body = (0..<400).map { "Item \($0): \($0) * 1.1 + 3 km in m" }.joined(separator: "\n")
        _ = Engine.evaluate(body, settings: settings)
        let stored = LineCache.shared.withLockUnchecked { $0.entries.count }
        XCTAssertGreaterThanOrEqual(stored, 400)
        assertSame(body + "\n1 + 1", settings: settings)
    }
}
