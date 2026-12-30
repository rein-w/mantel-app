// Reuse of line answers between evaluations of a note, so a keystroke only re-works the lines it
// can actually change.
import Foundation
import os
import AbacusData

/// Answers of lines whose result depends only on their own text, keyed by that text.
/// One cache serves every note: it is cleared whenever a setting that changes answers changes.
final class LineCache {
    struct Entry {
        /// The variable names and CSS settings in force when the line was evaluated.
        let signature: Int
        let result: LineResult
        let record: LineRecord
    }

    /// The lock hands the cache to one evaluation at a time; there is no other way to reach it.
    static let shared = OSAllocatedUnfairLock(uncheckedState: LineCache())
    var entries: [String: Entry] = [:]
    private var fingerprint = ""
    /// Past this many answers (or four times the note's length, if that is more) the cache starts
    /// again, which keeps its memory to a few megabytes.
    private let limit = 20_000

    /// Empties the cache when anything outside the note that affects answers has changed.
    func prepare(settings: EngineSettings, rates: RateTable, lineCount: Int) {
        let now = settings.now.map { String($0.timeIntervalSince1970) } ?? "live"
        let current = [
            String(settings.precision), settings.defaultDollarCurrency, settings.locale.identifier,
            settings.timeZone.identifier, now, String(rates.date.timeIntervalSince1970),
            String(Self.digest(of: rates.rates)), String(rates.isBundled),
        ].joined(separator: "|")
        if current != fingerprint || entries.count > max(limit, lineCount * 4) {
            entries.removeAll(keepingCapacity: true)
            fingerprint = current
        }
    }

    /// Order-independent digest of a rate table, so any changed rate empties the cache.
    private static func digest(of rates: [String: Double]) -> Int {
        var total = rates.count
        for (code, rate) in rates {
            var hasher = Hasher()
            hasher.combine(code)
            hasher.combine(rate)
            total ^= hasher.finalize()
        }
        return total
    }
}

extension Env {
    /// What a line can depend on besides its own text without reading a value: which variable
    /// names exist, and the CSS em and ppi settings.
    var signature: Int {
        var hasher = Hasher()
        hasher.combine(doc.namesSignature)
        hasher.combine(calc.ctx.em)
        hasher.combine(calc.ctx.ppi)
        return hasher.finalize()
    }
}

extension LineResult {
    /// The same answer at another line number.
    func moved(to index: Int) -> LineResult {
        LineResult(lineIndex: index, source: source, kind: kind, display: display, plain: plain,
                   errorMessage: errorMessage, isAggregate: isAggregate, assignedVariable: assignedVariable,
                   tags: tags, spans: spans)
    }
}
