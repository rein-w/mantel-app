// Which lines a total adds up. The rules, in one place:
//
// - A named line ("nights = 6") that another line reads is an input and is not counted; the line
//   that reads it is. In the total of a tag, only when the reading line has that tag too.
// - A line that carries on from the one above ("+ 200") is counted in place of that line.
// - A total is not counted by the next total. Nor is a line whose value comes from a total (through
//   prev, "line 3" or a variable), as long as that total lies in the lines being added up: its
//   amounts are there already. When the total lies outside them, the line is an ordinary amount.
// - A line that carries on from a total stands for the amounts the total added up, so a later total
//   counts it in their place.
// - A line that shows a message makes the total show one too: the rest alone would mislead.
import Foundation

/// The lines a total looks at.
enum TotalRange {
    /// Up to the nearest blank line or heading.
    case block
    /// Back to the previous subtotal, grand total or heading.
    case subtotal
    /// The subtotals back to the previous grand total and whatever stands beside them, from the
    /// section of the first subtotal on; with no subtotals, every answer since that grand total.
    case grandTotal
    /// Every line above with the tag (lower case).
    case tag(String)
}

/// What one line took from other lines. Part of the parser's flags, so abandoned readings of the
/// line leave no trace.
struct AcrossLines {
    /// Lines read through "prev" or "line 3".
    var lines: [Int] = []
    /// How many totals the line contains.
    var totals = 0
    var sum: SumTaken?
}

/// The value of a sum and the lines it counted. A class because the parser saves its flags at every
/// level of nesting, and this keeps them small on the stack.
final class SumTaken {
    let value: Value
    let covers: [Int]
    init(value: Value, covers: [Int]) { self.value = value; self.covers = covers }
}

/// The answers a total is taken over, in the order of their lines.
struct Gathered {
    var values: [Value] = []
    /// Every line these answers account for, including those another line stands in for.
    var covers: [Int] = []
    /// Why these answers must not be added up, when there is a reason.
    var problem: String?

    /// `candidates` run from the last line to the first; `start` is the first line of the range.
    /// `adding` is true for sums, where a line carried on from a total stands for its amounts; an
    /// average or a maximum looks at the amounts themselves. `grand` counts subtotals by their value.
    init(_ records: [LineRecord], candidates: [Int], start: Int, adding: Bool, grand: Bool = false, isInput: (Int) -> Bool) {
        var counted: [Int] = []
        /// Lines that a counted line carried on from.
        var replaced = Set<Int>()
        /// Lines whose amounts are inside a counted running total or subtotal.
        var included = Set<Int>()
        var failed: Int?

        func count(_ i: Int, _ value: Value) {
            values.append(value)
            counted.append(i)
            var above = records[i].absorbs
            while let line = above { replaced.insert(line); above = records[line].absorbs }
        }

        for i in candidates {
            let r = records[i]
            if r.kind == .error { failed = i; continue }
            guard r.kind == .value, let value = r.value, !replaced.contains(i), !included.contains(i) else { continue }
            if adding, let covers = r.covers, r.isRunning || (grand && r.isSubtotal) {
                if r.isPlainSum, included.isSuperset(of: covers) { continue }
                if let shared = covers.first(where: included.contains) {
                    problem = problem ?? "Line \(shared + 1) would be counted twice"
                    continue
                }
                count(i, value)
                included.formUnion(covers)
                continue
            }
            if grand, r.isSubtotal {
                // "subtotal * 0.1" may be a fee or a new subtotal; there is no telling.
                problem = problem ?? "Can't tell how to count line \(i + 1)"
                continue
            }
            if r.isAggregate || r.fromTotals.contains(where: { $0 >= start }) || isInput(i) { continue }
            count(i, value)
        }
        if let failed { problem = "Line \(failed + 1) has a problem" }
        values.reverse()
        covers = replaced.isEmpty && included.isEmpty ? counted.reversed() : Set(counted).union(replaced).union(included).sorted()
    }
}

extension DocState {
    /// The answers above line `index` that a total over `range` takes in. `skipping` names lines
    /// the total's own line uses as a factor ("total / guests").
    func gather(_ range: TotalRange, before index: Int, adding: Bool, skipping: Set<Int> = []) -> Gathered {
        touched = true
        var candidates: [Int] = []
        var start = 0
        var grand = false
        if case .tag(let tag) = range {
            candidates = lines(tagged: tag).filter { $0 < index }.reversed()
        } else {
            var i = min(index, records.count) - 1
            scan: while i >= 0 {
                let r = records[i]
                switch range {
                case .block: if r.kind == .empty || r.kind == .header { break scan }
                case .subtotal: if r.kind == .header || r.isSubtotal || r.isGrandTotal { break scan }
                default: if r.isGrandTotal { break scan }
                }
                candidates.append(i)
                i -= 1
            }
            start = i + 1
            if case .grandTotal = range {
                grand = true
                if let first = candidates.last(where: { records[$0].isSubtotal }) {
                    var top = first
                    while top > start, !records[top - 1].isSubtotal, records[top - 1].kind != .header { top -= 1 }
                    start = top
                    candidates.removeAll { $0 < top }
                }
            }
        }
        // Someone who tagged a line asked for it to be counted, unless the line that reads it has the
        // same tag and so brings its amount in already.
        let tagged: Set<Int>?
        if case .tag = range { tagged = Set(candidates) } else { tagged = nil }
        return Gathered(records, candidates: candidates, start: start, adding: adding, grand: grand) { line in
            guard !skipping.contains(line) else { return true }
            return self.records[line].isNamed && self.records[line].readBy.contains { tagged?.contains($0) ?? true }
        }
    }
}

extension Parser {
    /// The variables this line really used, as written (tried and abandoned readings are not here).
    var usedVariables: [String] {
        var kinds: [Int: TokenKind] = [:]
        for m in marks { kinds[m.index] = m.kind }
        var names: [String] = []
        var i = 0
        while i < toks.count {
            if kinds[i] == .variable, let m = matchVariable(at: i) {
                names.append(m.name)
                i += m.count
            } else {
                i += 1
            }
        }
        return names
    }

    /// True when the line is its total, or that total with amounts added or taken off
    /// ("total", "Trip: total in EUR", "subtotal + 10%"). Products and shares such as
    /// "total * 0.1" are amounts of their own. `plain` is true when nothing is added.
    fileprivate func standsForItsSum(_ value: Value) -> (stands: Bool, plain: Bool) {
        guard flags.across.totals == 1, let sum = flags.across.sum?.value else { return (false, false) }
        switch (value, sum) {
        case (.quantity(let a), .quantity(let b)) where a.unit.dims == b.unit.dims: break
        case (.percent, .percent): break
        default: return (false, false)
        }
        var kinds: [Int: TokenKind] = [:]
        for m in marks { kinds[m.index] = m.kind }
        var started = false, plain = true
        for (i, t) in toks.enumerated() {
            guard let kind = kinds[i], kind != .text, kind != .tag else { continue }
            if !started, kind != .keyword { return (false, false) }
            started = true
            if kind == .function || (kind == .keyword && ["is", "what", "until", "till"].contains(t.lower)) { return (false, false) }
            if kind == .op {
                guard ["+", "-", "−", "plus", "minus", "and", "with", "without", "subtract"].contains(t.lower) else { return (false, false) }
                plain = false
            }
        }
        return (started, plain)
    }
}

extension LineEvaluator {
    /// Notes on the lines above that line `index` read them.
    static func noteReads(by parser: Parser, index: Int, env: Env) -> Set<Int> {
        let reads = Set(parser.flags.across.lines + parser.usedVariables.compactMap(env.doc.definingLine))
        for line in reads { env.doc.markRead(line, by: index) }
        return reads
    }

    /// Fills in how line `index` hangs together with the lines above it.
    static func link(_ record: inout LineRecord, parser: Parser, index: Int, env: Env) {
        let doc = env.doc
        var totals = Set<Int>()
        for line in noteReads(by: parser, index: index, env: env) {
            if doc.records[line].isAggregate { totals.insert(line) } else { totals.formUnion(doc.records[line].fromTotals) }
        }
        let ownTotals = totals
        if parser.flags.continues, let line = doc.continuation(before: index)?.line {
            let above = doc.records[line]
            record.absorbs = line
            record.tags += above.tags.filter { !record.tags.contains($0) }
            totals.formUnion(above.fromTotals)
            if above.isAggregate {
                record.isSubtotal = above.isSubtotal
                record.isGrandTotal = above.isGrandTotal
                if ownTotals.isEmpty, parser.flags.across.totals == 0 {
                    record.covers = above.covers
                    record.isRunning = above.covers != nil
                }
            }
        } else if totals.isEmpty, let value = record.value {
            let own = parser.standsForItsSum(value)
            if own.stands {
                record.covers = parser.flags.across.sum?.covers
                record.isPlainSum = own.plain
            }
        }
        record.fromTotals = totals.sorted()
    }
}
