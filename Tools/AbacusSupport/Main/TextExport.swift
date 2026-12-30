// The text export formats: plain text, text with an answer column, Markdown and CSV.
import Foundation

enum TextExport {
    /// Sources longer than this push their own answer out instead of widening the column.
    static let maxAnswerColumn = 60

    // MARK: Plain text

    static func plainText(_ lines: [ExportLine]) -> String {
        lines.map(\.source).joined(separator: "\n")
    }

    // MARK: Text with answers

    static func textWithAnswers(_ lines: [ExportLine], options: ExportOptions) -> String {
        let calculations = lines.filter { $0.role == .calculation }
        let longest = calculations.map { $0.source.trimmingTrailingWhitespace().count }.max() ?? 0
        let column = min(maxAnswerColumn, longest)
        let answerWidth = calculations.map(\.result.count).max() ?? 0
        let gap = calculations.isEmpty ? 0 : 2
        let fullWidth = column + gap + answerWidth

        var output = lines.map { line -> String in
            guard line.role == .calculation else { return line.source }
            let source = line.source.trimmingTrailingWhitespace()
            if source.count > column { return source + "  " + line.result }
            return source + spaces(column - source.count + gap) + leftPadded(line.result, to: answerWidth)
        }

        if let total = trimmedTotal(options) {
            output.append(String(repeating: "-", count: max(fullWidth, total.count)))
            output.append(leftPadded(total, to: fullWidth))
        }
        return output.joined(separator: "\n")
    }

    // MARK: Markdown

    static func markdown(_ lines: [ExportLine], options: ExportOptions) -> String {
        var blocks: [String] = []
        var tableRows: [String] = []

        func flushTable() {
            guard !tableRows.isEmpty else { return }
            blocks.append((["| Line | Answer |", "| :--- | ---: |"] + tableRows).joined(separator: "\n"))
            tableRows.removeAll()
        }

        let title = options.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let startsWithHeading = lines.first(where: { $0.role != .blank })?.role == .heading
        if !title.isEmpty && !startsWithHeading {
            blocks.append("# " + title)
        }

        for line in lines {
            switch line.role {
            case .calculation:
                let source = line.source.trimmingCharacters(in: .whitespaces)
                tableRows.append("| \(markdownCell(source)) | \(markdownCell(line.result)) |")
            case .blank:
                flushTable()
            case .heading:
                flushTable()
                let (level, text) = line.heading
                if !text.isEmpty {
                    blocks.append(String(repeating: "#", count: max(level, 1)) + " " + text)
                }
            case .comment:
                flushTable()
                let text = line.commentText
                if !text.isEmpty {
                    blocks.append("*" + text.replacingOccurrences(of: "*", with: "\\*") + "*")
                }
            case .text:
                flushTable()
                blocks.append(line.source.trimmingCharacters(in: .whitespaces))
            }
        }
        flushTable()

        if let total = trimmedTotal(options) {
            blocks.append("**" + total.replacingOccurrences(of: "*", with: "\\*") + "**")
        }
        return blocks.isEmpty ? "" : blocks.joined(separator: "\n\n") + "\n"
    }

    /// Escapes the characters that would break a table cell or turn arithmetic into emphasis.
    static func markdownCell(_ text: String) -> String {
        var out = ""
        for character in text {
            switch character {
            case "\\", "|", "*", "`": out.append("\\"); out.append(character)
            case "\n", "\r": out.append(" ")
            default: out.append(character)
            }
        }
        return out
    }

    // MARK: CSV

    static func csv(_ lines: [ExportLine]) -> String {
        var rows = ["Line,Answer,Number"]
        for line in lines where line.role != .blank {
            rows.append([line.source, line.result, line.plainResult].map(csvField).joined(separator: ","))
        }
        return rows.map { $0 + "\r\n" }.joined()
    }

    /// RFC 4180: fields with a comma, quote or line break are quoted, and quotes are doubled.
    static func csvField(_ field: String) -> String {
        // Unicode scalars, because "\r\n" is a single Character and would slip past a Character check.
        let needsQuoting = field.unicodeScalars.contains { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }
        guard needsQuoting else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    // MARK: Helpers

    private static func trimmedTotal(_ options: ExportOptions) -> String? {
        guard let total = options.totalLine?.trimmingCharacters(in: .whitespacesAndNewlines), !total.isEmpty else { return nil }
        return total
    }

    private static func spaces(_ count: Int) -> String {
        String(repeating: " ", count: max(0, count))
    }

    private static func leftPadded(_ text: String, to width: Int) -> String {
        spaces(width - text.count) + text
    }
}
