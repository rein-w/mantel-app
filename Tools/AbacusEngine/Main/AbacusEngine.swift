// Public API of the AbacusEngine module. Every public declaration here is frozen: the Mac app is
// written against it. The implementation lives in the other files of this folder.
import Foundation
import AbacusData

public struct EngineSettings: Sendable {
    /// Maximum decimal places for plain numbers (trailing zeros are trimmed). Currencies use their own.
    public var precision: Int = 4
    /// The currency a bare "$" means, e.g. "USD" or "AUD".
    public var defaultDollarCurrency: String = "USD"
    /// Used for date display and for day-first vs month-first date parsing.
    public var locale: Locale = .current
    public var timeZone: TimeZone = .current
    /// Fixed "now" for tests; nil means the real clock.
    public var now: Date? = nil
    /// Exchange rates to use; nil means `RateStore.shared.table`.
    public var rates: RateTable? = nil
    /// Lines such as "gst = 10%" read before every note, so their names work in all of them.
    /// They are not lines of the note: nothing here is counted, totalled or referred to by number.
    public var globals: String = ""

    public init() {}
}

public enum LineKind: Sendable, Equatable {
    /// Blank line.
    case empty
    /// "# Heading" line.
    case header
    /// "// comment" line.
    case comment
    /// Words only; nothing to calculate.
    case text
    /// A line with an answer (see `display`).
    case value
    /// A line the engine understood but could not answer, e.g. mismatched units (see `errorMessage`).
    case error
}

public enum TokenKind: Sendable, Equatable {
    case number, op, unit, variable, function, keyword, constant, date, label, comment, header, tag, text
}

public struct TokenSpan: Sendable, Equatable {
    /// UTF-16 range relative to the start of the line.
    public let range: NSRange
    public let kind: TokenKind

    public init(range: NSRange, kind: TokenKind) {
        self.range = range; self.kind = kind
    }
}

public struct LineResult: Sendable {
    /// Zero-based line number in the document.
    public let lineIndex: Int
    public let source: String
    public let kind: LineKind
    /// Formatted answer for the results column, e.g. "1,259.3", "$12.50", "63.5 cm". Empty unless `kind == .value`.
    public let display: String
    /// The bare number without grouping or unit, e.g. "1259.3". Empty when the answer is not a number.
    public let plain: String
    /// Short human message when `kind == .error`, e.g. "Can't add km and kg".
    public let errorMessage: String?
    /// True for lines that are themselves a sum, total, average or count of other lines.
    public let isAggregate: Bool
    /// Name of the variable this line assigns, if any.
    public let assignedVariable: String?
    /// Tags on the line without the "#", e.g. ["food"].
    public let tags: [String]
    /// Syntax-colouring spans, in order, not overlapping.
    public let spans: [TokenSpan]

    public init(lineIndex: Int, source: String, kind: LineKind, display: String = "", plain: String = "",
                errorMessage: String? = nil, isAggregate: Bool = false, assignedVariable: String? = nil,
                tags: [String] = [], spans: [TokenSpan] = []) {
        self.lineIndex = lineIndex; self.source = source; self.kind = kind
        self.display = display; self.plain = plain; self.errorMessage = errorMessage
        self.isAggregate = isAggregate; self.assignedVariable = assignedVariable
        self.tags = tags; self.spans = spans
    }
}

public struct DocumentStats: Sendable, Equatable {
    /// Formatted like a line answer; empty strings when there is nothing to total.
    public let sum: String
    public let average: String
    public let min: String
    public let max: String
    /// Number of lines that contributed.
    public let count: Int

    public init(sum: String, average: String, min: String, max: String, count: Int) {
        self.sum = sum; self.average = average; self.min = min; self.max = max; self.count = count
    }
}

public struct DocumentResult: Sendable {
    /// One entry per line of the input, in order.
    public let lines: [LineResult]
    /// Variables defined anywhere in the document, for autocomplete.
    public let variableNames: [String]

    let records: [LineRecord]
    let context: UnitContext
    let settings: EngineSettings
    let now: Date

    /// Totals over the given line indexes (nil means every line), by the rules of a total line (see
    /// Totals.swift): amounts are counted once, so a "total" line, an input that another of these
    /// lines reads and a line that another of them carries on from are left out. A figure that
    /// cannot be worked out, such as the sum of km and kg, is empty.
    public func stats(forLines lines: IndexSet? = nil) -> DocumentStats {
        let picked = records.indices.reversed().filter { lines?.contains($0) ?? true }
        func gather(adding: Bool) -> Gathered {
            Gathered(records, candidates: picked, start: picked.last ?? 0, adding: adding) { i in
                records[i].isNamed && records[i].readBy.contains { lines?.contains($0) ?? true }
            }
        }
        let formatter = ValueFormatter(settings: settings, now: now, currencies: CurrencyCatalog.shared)
        func text(_ found: Gathered, _ purpose: Tally.Purpose, _ figure: (Tally) -> Double?) -> String {
            guard found.problem == nil, let tally = try? Tally(found.values, ctx: context, for: purpose), tally.count > 0,
                  let x = figure(tally), x.isFinite else { return "" }
            return formatter.display(tally.quantity(x))
        }
        let items = gather(adding: false)
        return DocumentStats(sum: text(gather(adding: true), .adding) { $0.sum },
                             average: text(items, .adding) { $0.sum / Double($0.count) },
                             min: text(items, .comparing) { $0.numbers.min() }, max: text(items, .comparing) { $0.numbers.max() },
                             count: items.values.count)
    }
}

public enum Engine {
    /// Evaluates a whole note. Never throws; lines it cannot answer come back as `.text` or `.error`.
    public static func evaluate(_ text: String, settings: EngineSettings = EngineSettings()) -> DocumentResult {
        evaluate(text, settings: settings, useCache: true)
    }

    /// `useCache: false` works every line out from scratch; the tests use it to prove that the
    /// cached path gives identical answers.
    static func evaluate(_ text: String, settings: EngineSettings, useCache: Bool) -> DocumentResult {
        useCache ? LineCache.shared.withLockUnchecked { evaluate(text, settings: settings, cache: $0) }
                 : evaluate(text, settings: settings, cache: nil)
    }

    private static func evaluate(_ text: String, settings: EngineSettings, cache: LineCache?) -> DocumentResult {
        let env = Env(settings: settings)
        let sources = text.components(separatedBy: "\n")
        cache?.prepare(settings: settings, rates: env.calc.ctx.rates, lineCount: sources.count)
        if !settings.globals.isEmpty {
            for (i, line) in settings.globals.components(separatedBy: "\n").enumerated() {
                _ = LineEvaluator.evaluate(line, index: i, env: env, cache: nil)
            }
            env.doc.forgetLines()
        }
        var results: [LineResult] = []
        results.reserveCapacity(sources.count)
        for (i, line) in sources.enumerated() {
            results.append(LineEvaluator.evaluate(line, index: i, env: env, cache: cache))
        }
        return DocumentResult(lines: results, variableNames: env.doc.variableNames,
                              records: env.doc.records, context: env.calc.ctx,
                              settings: settings, now: env.evaluationTime)
    }

    /// Function names, keywords and common units, for autocomplete.
    public static var completionWords: [String] { completions }

    private static let completions: [String] = {
        let keywords = [
            "in", "into", "to", "as", "of", "on", "off", "plus", "minus", "times", "divided by", "mod", "xor", "per",
            "sum", "total", "subtotal", "grand total", "average", "avg", "count", "prev", "line", "percent", "what",
            "hex", "binary", "octal", "decimal", "scientific", "dp", "decimal places",
            "pi", "tau", "thousand", "million", "billion",
            "half of", "midpoint between", "average of", "larger of", "smaller of", "remainder of",
            "random number between", "days between", "days until", "days since", "workdays between",
            "time difference between",
        ]
        let dates = [
            "today", "tomorrow", "yesterday", "now", "time", "next", "last", "this", "week", "noon", "midnight",
            "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
            "january", "february", "march", "april", "may", "june", "july", "august", "september", "october",
            "november", "december",
        ]
        let catalog = CurrencyCatalog.shared
        var money = ["dollars"]
        for code in catalog.dollarCurrencyCodes + ["EUR", "GBP", "JPY", "CAD", "CHF", "CNY", "INR", "NZD", "BTC", "ETH"]
        where catalog.info(code: code) != nil && !money.contains(code) {
            money.append(code)
        }
        var seen = Set<String>()
        return (Functions.completionWords + keywords + dates + UnitTable.completionWords + money).filter { seen.insert($0).inserted }
    }()
}
