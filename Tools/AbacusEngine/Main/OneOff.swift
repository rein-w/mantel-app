// One-off calculations outside a note: the quick box, the Services menu and the Shortcuts action.
import Foundation

public struct OneOffAnswer: Sendable, Equatable {
    /// As the answers column shows it, e.g. "$23.00".
    public let display: String
    /// The bare number, e.g. "23". Empty when the answer is not a number.
    public let plain: String
}

public enum OneOffResult: Sendable, Equatable {
    case answer(OneOffAnswer)
    /// The text was understood but cannot be answered, e.g. "Can't add km and kg".
    case error(String)
    /// Nothing in the text is a calculation.
    case nothing
}

extension Engine {
    public enum AnswerStyle: Sendable {
        /// "12 * 4" becomes "12 * 4 = 48".
        case added
        /// "12 * 4" becomes "48".
        case replaced
    }

    /// The answer to a short piece of text: that of its last line that says something. Earlier
    /// lines count, so a variable set on the first line can be used on the last.
    public static func answer(to text: String, settings: EngineSettings) -> OneOffResult {
        let lines = evaluate(unixLines(text), settings: settings, useCache: false).lines
        guard let last = lines.last(where: { $0.kind == .value || $0.kind == .error }) else { return .nothing }
        if last.kind == .error { return .error(last.errorMessage ?? "Can't work that out") }
        return .answer(OneOffAnswer(display: last.display, plain: last.plain))
    }

    /// The text with the answer written after each line that has one, or in place of it.
    /// nil when that would change nothing. An answer that is already there is kept, or corrected
    /// when it is wrong, so rewriting a text twice is the same as rewriting it once.
    public static func rewrite(_ text: String, settings: EngineSettings, style: AnswerStyle) -> String? {
        let lines = evaluate(unixLines(text), settings: settings, useCache: false).lines
        let rewritten = lines.map { line -> String in
            guard line.kind == .value, !line.display.isEmpty else { return line.source }
            // A trailing "// note" stays behind the answer.
            let source = line.source as NSString
            var end = source.length
            if let last = line.spans.last, last.kind == .comment, source.substring(with: last.range).hasPrefix("//") { end = last.range.location }
            let body = trimmedEnd(source.substring(to: end))
            let rest = end < source.length ? source.substring(from: (body as NSString).length) : ""
            switch style {
            case .replaced: return repeatsItsAnswer(line, body: body) ? line.source : line.display
            case .added: return withAnswer(line, body: body, settings: settings).map { $0 + rest } ?? line.source
            }
        }
        return zip(lines, rewritten).contains { $0.source != $1 } ? rewritten.joined(separator: "\n") : nil
    }

    /// `body` (a line without its trailing comment) followed by the line's answer; nil when it
    /// should stay as it is.
    private static func withAnswer(_ line: LineResult, body: String, settings: EngineSettings) -> String? {
        let text = body as NSString
        // Where an answer may already stand: after the first "=", or the second in "x = 3 * 4 = 12".
        let equals = line.spans.map(\.range).filter { $0.length == 1 && NSMaxRange($0) <= text.length && text.substring(with: $0) == "=" }
        guard let sign = equals.dropFirst(line.assignedVariable == nil ? 0 : 1).first else {
            if repeatsItsAnswer(line, body: body) || readsAsName(line, body: body) { return nil }
            return body + " = " + line.display
        }
        // "3 != 4", "3 >= 4", "3 == 4"
        let before = sign.location > 0 ? text.substring(with: NSRange(location: sign.location - 1, length: 1)) : ""
        // Tags behind the figure stay: "12 * 4 = 50 #work".
        let tag = line.spans.first { $0.kind == .tag && $0.range.location > sign.location }?.range.location ?? text.length
        let written = trimmedEnd(trimmedStart(text.substring(with: NSRange(location: NSMaxRange(sign), length: max(0, tag - NSMaxRange(sign))))))
        if "!<>=".contains(before) && !before.isEmpty || written.hasPrefix("=") { return nil }
        let corrected = text.substring(to: NSMaxRange(sign)) + " " + line.display
            + (tag < text.length ? " " + text.substring(from: tag) : "")
        if written.isEmpty || written == "?" { return corrected }
        if bare(written) == bare(line.display) || bare(written) == bare(line.plain) { return nil }
        guard let own = evaluate(written, settings: settings, useCache: false).lines.first, own.kind == .value,
              own.display != line.display else { return nil }
        // Only a figure is corrected, never a calculation or words.
        let kinds = own.spans.map(\.kind)
        if kinds.contains(.function) || kinds.contains(.variable) || (kinds.contains(.op) && kinds.filter { $0 == .number }.count > 1) { return nil }
        return corrected
    }

    /// True when writing "= answer" after the line would turn it into something else: words alone
    /// ("total", "Trip: subtotal", "rent") would become a variable with a fixed value, and "line 2"
    /// a label.
    private static func readsAsName(_ line: LineResult, body: String) -> Bool {
        // "a = b" with "= 5" after it could be setting b.
        if line.assignedVariable != nil {
            let kinds = line.spans.map(\.kind)
            return kinds.filter { $0 == .variable }.count > 1 && kinds.allSatisfy { [.variable, .op, .comment, .tag].contains($0) }
                && kinds.filter { $0 == .op }.count == 1
        }
        guard !line.spans.contains(where: { $0.kind == .date }) else { return false }
        let text = body as NSString
        let parts = line.spans.filter { $0.kind != .label && NSMaxRange($0.range) <= text.length }
            .map { text.substring(with: $0.range) }
        let isReference = parts.count == 2 && parts[0].lowercased() == "line"
        return isReference || parts.allSatisfy { $0.first.map { $0.isLetter || $0 == "_" } ?? false }
    }

    /// True for lines such as "42", "Lunch: $85" or "x = 5": one figure and nothing worked out,
    /// so writing the answer after them adds nothing.
    private static func repeatsItsAnswer(_ line: LineResult, body: String) -> Bool {
        var written = body
        var start = 0
        if line.assignedVariable != nil, let equals = written.firstIndex(of: "=") {
            start = written.utf16.distance(from: written.startIndex, to: equals) + 1
            written = String(written[written.index(after: equals)...])
        }
        let kinds = line.spans.filter { $0.range.location >= start }.map(\.kind)
        let workedOut: [TokenKind] = [.op, .function, .variable, .keyword, .constant, .date]
        if kinds.filter({ $0 == .number }).count == 1, !kinds.contains(where: workedOut.contains) { return true }
        let shown = bare(written)
        return shown == bare(line.display) || (!line.plain.isEmpty && shown == bare(line.plain))
    }

    /// The text without spaces and thousands separators, for comparing figures.
    private static func bare(_ text: String) -> String {
        String(text.unicodeScalars.filter { !CharacterSet.whitespaces.contains($0) && $0 != "," })
    }

    private static func trimmedStart(_ text: String) -> String { String(text.drop(while: \.isWhitespace)) }

    private static func trimmedEnd(_ text: String) -> String {
        var end = text.endIndex
        while end > text.startIndex, text[text.index(before: end)].isWhitespace { end = text.index(before: end) }
        return String(text[..<end])
    }

    private static func unixLines(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
}
