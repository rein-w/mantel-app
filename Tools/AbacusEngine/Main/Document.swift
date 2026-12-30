// Document state (variables, earlier results) and the evaluation of a single line.
import Foundation
import AbacusData

struct LineRecord {
    var kind: LineKind
    var value: Value?
    var isAggregate: Bool
    /// Lower-cased tags on the line.
    var tags: [String]
    /// The mark ("-", "*", …) when the line is an item of a bulleted list.
    var bullet: String? = nil
    var isSubtotal = false
    var isGrandTotal = false
    /// True for "name = …" lines.
    var isNamed = false
    /// The name a "name = …" line without an answer failed to set.
    var failedName: String?

    // How the line hangs together with others (see Totals.swift). Such lines are never cached.
    /// Later lines that read this one, by its name, "prev" or "line 3".
    var readBy: [Int] = []
    /// The line this one carries on from ("+ 200"). Totals count this line in its place.
    var absorbs: Int?
    /// Totals that this line's value was worked out from.
    var fromTotals: [Int] = []
    /// For a sum, and a line carried on from one: the lines whose amounts are in it.
    var covers: [Int]?
    /// True for a line carried on from a sum: it stands for the amounts the sum covers.
    var isRunning = false
    /// True for a sum with nothing added to it.
    var isPlainSum = false
}

/// What later lines can see of the lines above them.
final class DocState {
    /// Values by `key(name)`.
    private var variables: [String: Value] = [:]
    /// The line of the note that set each variable; none for the variables of every note.
    private var definingLines: [String: Int] = [:]
    /// Variables whose latest "name = …" line has no answer, and the message for lines that use them.
    private var broken: [String: (name: String, message: String)] = [:]
    /// Largest number of words in any variable name, for greedy matching.
    private(set) var maxVarWords = 0
    var variableNames: [String] = []
    private(set) var records: [LineRecord] = []
    /// Line numbers of the records carrying each tag, in order, so a tag total does not have to
    /// walk the whole note.
    private var taggedLines: [String: [Int]] = [:]

    func append(_ record: LineRecord) {
        for tag in Set(record.tags) { taggedLines[tag, default: []].append(records.count) }
        records.append(record)
    }

    /// Drops the lines read so far and keeps their variables: the global lines are done.
    func forgetLines() {
        records.removeAll()
        taggedLines.removeAll()
        randomLines = 0
        touched = false
        definingLines.removeAll()
        // These lines cannot be seen from the note, so their numbers would mislead.
        for (key, entry) in broken { broken[key]?.message = "\(entry.name) has a problem" }
    }

    /// Lines with the tag (lower case), in order.
    func lines(tagged tag: String) -> [Int] { taggedLines[tag] ?? [] }

    func markRead(_ line: Int, by reader: Int) {
        if line >= 0, line < records.count { records[line].readBy.append(reader) }
    }

    /// The line above that shows a message and that the current line tried to carry on from.
    var carriedFromProblem: Int?

    /// The nearest answer above line `index` in the same block: what "+ 200" carries on from.
    func continuation(before index: Int) -> (line: Int, value: Value, isAggregate: Bool)? {
        touched = true
        var i = min(index, records.count) - 1
        while i >= 0 {
            let r = records[i]
            if r.kind == .empty || r.kind == .header { return nil }
            if r.kind == .error { carriedFromProblem = i; return nil }
            if r.kind == .value, let v = r.value { return (i, v, r.isAggregate) }
            i -= 1
        }
        return nil
    }

    /// How many lines so far drew a random number; each draw is seeded with it, so two identical
    /// lines give two different numbers.
    var randomLines = 0
    /// Set whenever a line reads a variable's value or another line's answer. Such a line cannot be
    /// reused from the line cache, because its answer depends on more than its own text.
    var touched = false
    /// Changes whenever the set of variable names changes. A line that reads no variable still
    /// depends on which names exist (a word that was noise becomes a variable), so cached lines
    /// are only reused under the same signature.
    private(set) var namesSignature = 0

    /// Names of two or more letters are the same in any case. Single letters stay case-sensitive
    /// so a variable `M` does not capture `m` (metres).
    static func key(_ name: String) -> String { name.count >= 2 ? name.lowercased() : name }

    func define(_ name: String, _ value: Value, line: Int? = nil) {
        let key = DocState.key(name)
        if variables[key] == nil {
            var hasher = Hasher()
            hasher.combine(key)
            namesSignature ^= hasher.finalize()
        }
        variables[key] = value
        definingLines[key] = line
        broken[key] = nil
        maxVarWords = max(maxVarWords, name.split(separator: " ").count)
    }

    /// Line `line` was to set `name` but has no answer. Lines that use the name now show a message:
    /// an older value would be out of date.
    func fail(_ name: String, line: Int) {
        let key = DocState.key(name)
        let isProblem = records.last?.kind == .error
        if variables[key] == nil {
            // "Lunch = with Bob" is just text; "em" and "ppi" also work without a variable.
            guard isProblem, key != "em", key != "ppi" else { return }
            define(name, .number(1))
        }
        definingLines[key] = nil
        broken[key] = (name, "Line \(line + 1) has \(isProblem ? "a problem" : "no answer")")
    }

    func variable(_ phrase: String) -> Value? {
        guard let value = variables[DocState.key(phrase)] else { return nil }
        touched = true
        return value
    }

    func definingLine(of name: String) -> Int? { definingLines[DocState.key(name)] }

    /// The message for a line that uses `name`, when the line that should have set it has no answer.
    func problem(with name: String) -> String? { broken[DocState.key(name)]?.message }

    /// The nearest line above line `index` that has an answer or shows a message.
    func previousLine(before index: Int) -> Int? {
        touched = true
        return records[..<min(index, records.count)].lastIndex { $0.kind == .value || $0.kind == .error }
    }
}

/// Everything shared by the lines of one evaluation.
final class Env {
    let settings: EngineSettings
    private let clock: Date
    private let clockStartOfToday: Date
    /// The current moment. Reading it marks the line as depending on the clock.
    var now: Date { doc.touched = true; return clock }
    /// Midnight today. Reading it marks the line as depending on the clock.
    var startOfToday: Date { doc.touched = true; return clockStartOfToday }
    /// The current moment, without marking the line. For callers outside line evaluation and for
    /// the date parser, which marks the line itself once it has really found a date.
    var evaluationTime: Date { clock }
    /// Midnight today, without marking the line (see `evaluationTime`).
    var untrackedStartOfToday: Date { clockStartOfToday }
    /// Today's year, month and day, worked out once per evaluation.
    let todayYMD: (Int, Int, Int)
    var calc: Calc
    let currencies = CurrencyCatalog.shared
    let zones = TimeZoneCatalog.shared
    let calendar: Calendar
    /// True when the locale writes the day before the month (8/1/2027 = 8 January).
    let dayFirst: Bool
    let formatter: ValueFormatter
    let doc = DocState()
    var lineIndex = 0

    init(settings: EngineSettings) {
        self.settings = settings
        let now = settings.now ?? Date()
        clock = now
        calc = Calc(ctx: UnitContext(rates: settings.rates ?? RateStore.shared.table), timeZone: settings.timeZone)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = settings.timeZone
        calendar = cal
        clockStartOfToday = cal.startOfDay(for: now)
        let today = cal.dateComponents([.year, .month, .day], from: now)
        todayYMD = (today.year ?? 2000, today.month ?? 1, today.day ?? 1)
        let pattern = DateFormatter.dateFormat(fromTemplate: "dM", options: 0, locale: settings.locale) ?? "M/d"
        if let d = pattern.firstIndex(of: "d"), let m = pattern.firstIndex(of: "M") { dayFirst = d < m } else { dayFirst = false }
        formatter = ValueFormatter(settings: settings, now: now, currencies: CurrencyCatalog.shared)
    }
}

enum LineEvaluator {
    /// Single words that cannot be variable names because the grammar needs them.
    private static let reservedNames: Set<String> = Words.operators.union(["of", "on", "off", "is", "what"])

    /// Evaluates one line, reusing the cached answer when the line's text is unchanged and its
    /// answer depends on nothing but that text (no variables, other lines or the clock).
    static func evaluate(_ source: String, index: Int, env: Env, cache: LineCache?) -> LineResult {
        guard let cache else { return compute(source, index: index, env: env).result }
        let signature = env.signature
        if let hit = cache.entries[source], hit.signature == signature {
            env.doc.append(hit.record)
            if let name = hit.result.assignedVariable, let value = hit.record.value { assign(name, value, line: index, env: env) }
            if let name = hit.record.failedName { env.doc.fail(name, line: index) }
            return hit.result.lineIndex == index ? hit.result : hit.result.moved(to: index)
        }
        env.doc.touched = false
        let (result, record) = compute(source, index: index, env: env)
        var reusable = !env.doc.touched
        // A date's wording depends on today, even when the line itself never read the clock.
        if case .date = record.value { reusable = false }
        if reusable {
            cache.entries[source] = LineCache.Entry(signature: signature, result: result, record: record)
        }
        return result
    }

    private static func compute(_ source: String, index: Int, env: Env) -> (result: LineResult, record: LineRecord) {
        let result = computeResult(source, index: index, env: env)
        return (result, env.doc.records[env.doc.records.count - 1])
    }

    private static func computeResult(_ source: String, index: Int, env: Env) -> LineResult {
        let lexer = Lexer(source, dayFirst: env.dayFirst, currencies: env.currencies)
        let chars = lexer.chars
        let count = chars.count
        var start = 0
        while start < count, chars[start].isWhitespace { start += 1 }

        func plainLine(_ kind: LineKind, _ span: TokenKind?) -> LineResult {
            env.doc.append(LineRecord(kind: kind, value: nil, isAggregate: false, tags: []))
            let spans = span.map { [TokenSpan(range: lexer.range(start, count), kind: $0)] } ?? []
            return LineResult(lineIndex: index, source: source, kind: kind, spans: spans)
        }
        if start == count { return plainLine(.empty, nil) }
        // "#food 20" is a tagged line; without a figure or an answer it is a heading like "# Food".
        let gluedTag = chars[start] == "#" && start + 1 < count && (chars[start + 1].isLetter || chars[start + 1].isNumber || chars[start + 1] == "_")
        if chars[start] == "#", !gluedTag { return plainLine(.header, .header) }
        if chars[start] == "/", start + 1 < count, chars[start + 1] == "/" { return plainLine(.comment, .comment) }

        // A trailing "// comment" and a leading "Label:", both outside quoted text.
        var end = count
        var labelEnd: Int?
        var inQuote = false
        for i in start..<count {
            let c = chars[i]
            if c == "\"" { inQuote.toggle(); continue }
            if inQuote { continue }
            if c == "/", i + 1 < count, chars[i + 1] == "/", i > 0, chars[i - 1].isWhitespace { end = i; break }
            if c == ":", labelEnd == nil, i + 1 == count || chars[i + 1].isWhitespace { labelEnd = i }
        }

        let tokens = LinkText.folded(lexer.tokens(from: labelEnd.map { $0 + 1 } ?? start, to: end), in: source)
        if gluedTag, !tokens.contains(where: { [.number, .currency, .time, .date].contains($0.kind) }) { return plainLine(.header, .header) }
        var kinds: [Int: TokenKind] = [:]

        env.lineIndex = index
        // Assignment: "name = expression". Without a valid name the left side is a label with a
        // number in it ("Week 1 = 500"), or the sum itself ("12 * 4 = 48").
        var exprRange = 0..<tokens.count
        var assigned: String?
        var equationError: String?
        var refusedName: String?
        var isComparison = false
        if let eq = tokens.firstIndex(where: { $0.kind == .symbol && $0.text == "=" }) {
            if let name = variableName(tokens[..<eq]) {
                assigned = name
                for k in 0..<eq { kinds[k] = .variable }
                kinds[eq] = .op
                exprRange = (eq + 1)..<tokens.count
                // "x = 3 * 4 = 12": the answer is written after the sum, as in "3 * 4 = 12".
                // "a = b = 5" could set either name, so it stays without an answer.
                if let second = tokens[exprRange].firstIndex(where: { $0.kind == .symbol && $0.text == "=" }), second > eq + 1,
                   canHaveAnswerAfterIt(tokens[(eq + 1)..<second]),
                   !isPartOfComparison(tokens, equals: second) {
                    exprRange = (eq + 1)..<second
                    for k in second..<tokens.count where tokens[k].kind != .tag && tokens[k].kind != .quoted { kinds[k] = .text }
                }
            } else if eq == 1, tokens[0].kind == .word, reservedNames.contains(tokens[0].lower) {
                refusedName = tokens[0].text
                exprRange = 2..<tokens.count
            } else if isNumberedLabel(Array(tokens[..<eq]), env: env) {
                for k in 0...eq { kinds[k] = .label }
                exprRange = (eq + 1)..<tokens.count
            } else {
                equationError = equationUnknown(tokens, equals: eq, env: env).map { "Can't solve for \($0)" }
                isComparison = isPartOfComparison(tokens, equals: eq)
                exprRange = 0..<eq
                for k in eq..<tokens.count where tokens[k].kind != .tag && tokens[k].kind != .quoted { kinds[k] = .text }
            }
        }

        env.lineIndex = index
        env.doc.carriedFromProblem = nil
        let parser = Parser(tokens: Array(tokens[exprRange]), env: env)
        parser.allowsContinuation = assigned == nil && exprRange.lowerBound == 0
        parser.hasLabel = assigned == nil && labelEnd.map { chars[start..<$0].contains(where: \.isLetter) } ?? false
        var value: Value?
        var errorMessage: String?
        do {
            value = try parser.parseLine()
        } catch let e as EvalError {
            errorMessage = e.message
        } catch {
            value = nil
        }
        if let v = value {
            let x = env.calc.scalar(v)
            if x.isNaN { value = nil; errorMessage = "Not a number" }
            if x.isInfinite { value = nil; errorMessage = "Result is too large" }
        }
        if isComparison { value = nil; errorMessage = nil }
        if let refusedName, value != nil { value = nil; errorMessage = "Can't use '\(refusedName)' as a name" }
        if let equationError, errorMessage == nil {
            value = nil
            errorMessage = equationError
        }
        // A line that uses an answer which is not there shows a message rather than a stale figure.
        if value != nil, let line = env.doc.carriedFromProblem {
            value = nil
            errorMessage = "Line \(line + 1) has a problem"
        }
        if value != nil || errorMessage != nil, let message = parser.usedVariables.lazy.compactMap(env.doc.problem).first {
            value = nil
            errorMessage = message
        }
        if gluedTag, value == nil, errorMessage == nil { return plainLine(.header, .header) }
        if parser.flags.usedRandom { env.doc.randomLines += 1 }
        for m in parser.marks { kinds[m.index + exprRange.lowerBound] = m.kind }

        // Tags, except those used as arguments ("total of #food").
        let usedTags = Set(parser.flags.usedTags.map { $0 + exprRange.lowerBound })
        var tags: [String] = []
        if let labelEnd {
            for t in lexer.tokens(from: start, to: labelEnd) where t.kind == .tag { tags.append(String(t.text.dropFirst())) }
        }
        for (k, t) in tokens.enumerated() where t.kind == .tag && !usedTags.contains(k) {
            tags.append(String(t.text.dropFirst()))
        }

        var spans: [TokenSpan] = []
        if let labelEnd { spans.append(TokenSpan(range: lexer.range(start, labelEnd + 1), kind: .label)) }
        for (k, t) in tokens.enumerated() {
            spans.append(TokenSpan(range: t.range, kind: kinds[k] ?? defaultKind(t.kind)))
        }
        if end < count { spans.append(TokenSpan(range: lexer.range(end, count), kind: .comment)) }

        let lowerTags = tags.map { $0.lowercased() }
        if let message = errorMessage {
            _ = noteReads(by: parser, index: index, env: env)
            env.doc.append(LineRecord(kind: .error, value: nil, isAggregate: false, tags: lowerTags,
                                      isSubtotal: parser.flags.isSubtotal, isGrandTotal: parser.flags.isGrandTotal, failedName: assigned))
            if let assigned { env.doc.fail(assigned, line: index) }
            return LineResult(lineIndex: index, source: source, kind: .error, errorMessage: message, tags: tags, spans: spans)
        }
        guard let value else {
            env.doc.append(LineRecord(kind: .text, value: nil, isAggregate: false, tags: lowerTags, failedName: assigned))
            if let assigned { env.doc.fail(assigned, line: index) }
            return LineResult(lineIndex: index, source: source, kind: .text, tags: tags, spans: spans)
        }

        let isAggregate = parser.flags.usedAggregate
        // "- Milk: 3.50": the bullet is in front of the label.
        let labelBullet = labelEnd != nil && start + 1 < count && chars[start + 1].isWhitespace
            && Parser.bulletMarks.contains(String(chars[start])) ? String(chars[start]) : nil
        var record = LineRecord(kind: .value, value: value, isAggregate: isAggregate, tags: lowerTags, bullet: parser.bullet ?? labelBullet,
                                isSubtotal: parser.flags.isSubtotal, isGrandTotal: parser.flags.isGrandTotal,
                                isNamed: assigned != nil)
        link(&record, parser: parser, index: index, env: env)
        if let name = assigned { assign(name, value, line: index, env: env) }
        env.doc.append(record)
        return LineResult(lineIndex: index, source: source, kind: .value,
                          display: env.formatter.display(value, style: parser.flags.style, fixedDecimals: parser.flags.fixedDecimals),
                          plain: env.formatter.plain(value), isAggregate: isAggregate, assignedVariable: assigned,
                          tags: tags, spans: spans)
    }

    /// The variable name written by these tokens: one or more words, each starting with a letter.
    private static func variableName(_ tokens: ArraySlice<Token>) -> String? {
        guard !tokens.isEmpty else { return nil }
        for t in tokens {
            guard t.kind == .word, let first = t.text.first, first.isLetter || first == "_" else { return nil }
        }
        if tokens.count == 1, let only = tokens.first {
            if reservedNames.contains(only.lower) { return nil }
            // "x² = 16" is an equation.
            if only.text.count == 2, only.text.hasSuffix("²") || only.text.hasSuffix("³") { return nil }
        }
        return tokens.map(\.text).joined(separator: " ")
    }

    /// True for a sum ("3 * 4") or a total. Not for a lone figure or a name, which "= 5" could be setting.
    private static func canHaveAnswerAfterIt(_ expression: ArraySlice<Token>) -> Bool {
        let totals: Set<String> = ["total", "sum", "subtotal", "grand", "average", "avg", "count", "min", "max", "prev", "previous"]
        if let first = expression.first, first.kind == .word, totals.contains(first.lower) { return true }
        return expression.count > 1 && variableName(expression) == nil
    }

    /// "3 != 4", "3 == 3": a comparison is not a sum.
    private static func isPartOfComparison(_ tokens: [Token], equals eq: Int) -> Bool {
        func isPart(_ i: Int) -> Bool { tokens.indices.contains(i) && tokens[i].kind == .symbol && ["!", "=", "~", "≠"].contains(tokens[i].text) }
        return (!tokens[eq].spaceBefore && isPart(eq - 1)) || (eq + 1 < tokens.count && !tokens[eq + 1].spaceBefore && isPart(eq + 1))
    }

    /// True for "Week 1", "Room 204": words, then a number, and nothing that calculates.
    private static func isNumberedLabel(_ left: [Token], env: Env) -> Bool {
        guard left.first?.kind == .word, left.contains(where: { $0.kind == .number }),
              !left.contains(where: { $0.kind == .currency || ($0.kind == .symbol && Parser.sumSymbols.contains($0.text)) }) else { return false }
        // "sqrt 16 = 4", "half of 90 = 45": the words are part of the sum.
        let parser = Parser(tokens: left, env: env)
        do { _ = try parser.parseConversion() } catch is ParseFail { return !parser.beginsPhrase(at: 0) } catch { return false }
        let numberAt = left.firstIndex { $0.kind == .number } ?? 0
        return !parser.marks.contains { $0.kind != .text && $0.kind != .date && ($0.index < numberAt || $0.kind == .op || $0.kind == .keyword) && left[$0.index].kind == .word }
    }

    /// The unknown of an equation such as "x + 5 = 12": a single letter that is not a variable,
    /// sits next to an operator, and has a number on the other side of the "=". Abacus does not
    /// solve equations, and answering "5" from the leftovers would mislead.
    private static func equationUnknown(_ tokens: [Token], equals eq: Int, env: Env) -> String? {
        guard tokens[(eq + 1)...].contains(where: { $0.kind == .number }) else { return nil }
        let operators: Set<String> = ["+", "-", "−", "*", "×", "·", "/", "÷", "^"]
        func isOperator(_ i: Int) -> Bool { i >= 0 && i < eq && tokens[i].kind == .symbol && operators.contains(tokens[i].text) }
        for i in 0..<eq {
            let t = tokens[i]
            guard t.kind == .word, let first = t.text.first, first.isLetter, t.lower != "e", env.doc.variable(String(first)) == nil else { continue }
            if t.text.count == 2, t.text.hasSuffix("²") || t.text.hasSuffix("³"), eq == 1 || isOperator(i - 1) || isOperator(i + 1) { return String(first) }
            // "2x = 10"
            let isFactor = i > 0 && tokens[i - 1].kind == .number && !t.spaceBefore && (i + 1 == eq || isOperator(i + 1))
            guard t.text.count == 1, isOperator(i - 1) || isOperator(i + 1) || isFactor else { continue }
            // "5 m + 2 = 7": a letter straight after a number is its unit.
            if i > 0, tokens[i - 1].kind == .number, UnitTable.shared.lookup(t.text) != nil { continue }
            return t.text
        }
        return nil
    }

    private static func assign(_ name: String, _ value: Value, line: Int, env: Env) {
        let doc = env.doc
        if !doc.variableNames.contains(where: { DocState.key($0) == DocState.key(name) }) { doc.variableNames.append(name) }
        // "em" and "ppi" tune the CSS units.
        if name == "em", case .quantity(let q) = value, q.value > 0 {
            if q.unit.isNone {
                env.calc.ctx.em = q.value
            } else if let px = try? env.calc.ctx.convert(q.value, from: q.unit, to: Unit(Std.pixel)) {
                env.calc.ctx.em = px
            }
            return
        }
        if name == "ppi", case .quantity(let q) = value, q.unit.isNone, q.value > 0 { env.calc.ctx.ppi = q.value }
        doc.define(name, value, line: line)
    }

    private static func defaultKind(_ kind: TokKind) -> TokenKind {
        switch kind {
        case .number: return .number
        case .word: return .text
        case .symbol: return .op
        case .currency: return .unit
        case .time, .date: return .date
        case .tag: return .tag
        case .quoted: return .comment
        }
    }
}
