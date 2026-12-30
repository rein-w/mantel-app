import XCTest
import AbacusData
@testable import AbacusEngine

/// Fixed settings so every test is deterministic: Wednesday 23 December 2026, 12:00 UTC, en_US,
/// and a made-up rate table with round numbers.
enum Fixture {
    static let now: Date = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 12))!
    }()

    static let rates = RateTable(date: now, rates: ["USD": 1, "AUD": 1.5, "EUR": 0.8, "GBP": 0.5, "JPY": 150, "BTC": 0.00002],
                                 isBundled: true)

    static func settings(dollar: String = "USD", locale: String = "en_US", precision: Int = 4) -> EngineSettings {
        var s = EngineSettings()
        s.precision = precision
        s.defaultDollarCurrency = dollar
        s.locale = Locale(identifier: locale)
        s.timeZone = TimeZone(identifier: "UTC")!
        s.now = now
        s.rates = rates
        return s
    }
}

/// Date formatters use narrow no-break spaces; compare with plain ones.
func normalized(_ s: String) -> String {
    s.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
}

/// The answer of a single line: the display string, "ERR: message" for errors, "" for text.
func answer(_ line: String, _ settings: EngineSettings = Fixture.settings()) -> String {
    describe(Engine.evaluate(line, settings: settings).lines[0])
}

func describe(_ line: LineResult) -> String {
    switch line.kind {
    case .value: return normalized(line.display)
    case .error: return "ERR: " + (line.errorMessage ?? "")
    default: return ""
    }
}

/// The answers of every line of a document.
func answers(_ text: String, _ settings: EngineSettings = Fixture.settings()) -> [String] {
    Engine.evaluate(text, settings: settings).lines.map(describe)
}

func check(_ cases: [(String, String)], _ settings: EngineSettings = Fixture.settings(),
           file: StaticString = #filePath, line: UInt = #line) {
    for (input, expected) in cases {
        XCTAssertEqual(answer(input, settings), expected, "input: \(input)", file: file, line: line)
    }
}
