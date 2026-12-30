// What "Copy to Clipboard" can put on the clipboard.
import Foundation

public enum NoteCopyStyle: String, CaseIterable, Sendable {
    /// "line = answer" on every line that has one.
    case withAnswers
    /// The note exactly as typed.
    case textOnly
    /// Just the answers, one per line.
    case answersOnly
    /// Two columns, which arrive as a real table in spreadsheets, documents and mail.
    case table

    public var displayName: String {
        switch self {
        case .withAnswers: return "Note with Answers"
        case .textOnly: return "Note Only"
        case .answersOnly: return "Answers Only"
        case .table: return "Table for Spreadsheets"
        }
    }
}

public struct NoteCopy: Equatable, Sendable {
    public var text: String
    /// Set for tables only; apps that understand it paste cells instead of text.
    public var html: String?
}

extension Exporter {
    public static func copy(_ lines: [ExportLine], style: NoteCopyStyle) -> NoteCopy {
        switch style {
        case .withAnswers:
            return NoteCopy(text: clipboardText(for: lines))
        case .textOnly:
            return NoteCopy(text: lines.map(\.source).joined(separator: "\n"))
        case .answersOnly:
            return NoteCopy(text: lines.filter { $0.role == .calculation }.map(\.result).joined(separator: "\n"))
        case .table:
            let rows = lines.filter { $0.role != .blank }.map { line in
                (line.source.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\t", with: " "),
                 line.role == .calculation ? line.result : "")
            }
            let text = rows.map { "\($0.0)\t\($0.1)" }.joined(separator: "\n")
            // The first column is marked as text, so a spreadsheet does not take "+ 200" for a formula.
            let cells = rows.map { row in
                "<tr><td style=\"mso-number-format:'\\@'\">\(escaped(row.0))</td><td align=\"right\">\(escaped(row.1))</td></tr>"
            }.joined()
            return NoteCopy(text: text, html: "<meta charset=\"utf-8\"><table>\(cells)</table>")
        }
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
