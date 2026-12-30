// Export: the public types and the `Exporter` entry points.
// The text formats live in TextExport.swift, the page layout in DocumentLayout.swift.
import AppKit

public struct ExportLine: Sendable, Equatable {
    /// The line exactly as typed.
    public var source: String
    /// Formatted answer ("" when the line has none).
    public var result: String
    /// Bare number for spreadsheets ("" when the answer is not a number).
    public var plainResult: String
    public var isHeader: Bool
    public var isComment: Bool

    public init(source: String, result: String = "", plainResult: String = "", isHeader: Bool = false, isComment: Bool = false) {
        self.source = source; self.result = result; self.plainResult = plainResult
        self.isHeader = isHeader; self.isComment = isComment
    }
}

public enum ExportFormat: String, CaseIterable, Sendable {
    /// The note exactly as typed (.txt).
    case plainText
    /// Each line with its answer aligned in a right-hand column (.txt).
    case textWithAnswers
    /// Markdown: headings stay headings, calculation lines become a two-column table (.md).
    case markdown
    /// Columns: Line, Answer, Number (.csv).
    case csv
    /// A printable page that looks like the note (.pdf).
    case pdf

    public var fileExtension: String {
        switch self {
        case .plainText, .textWithAnswers: return "txt"
        case .markdown: return "md"
        case .csv: return "csv"
        case .pdf: return "pdf"
        }
    }

    public var displayName: String {
        switch self {
        case .plainText: return "Plain Text"
        case .textWithAnswers: return "Text with Answers"
        case .markdown: return "Markdown"
        case .csv: return "CSV"
        case .pdf: return "PDF"
        }
    }
}

public struct ExportOptions: Sendable {
    /// Note title, used as the document heading in PDF and print.
    public var title: String
    /// Optional footer line such as "Total: 1,259.3".
    public var totalLine: String?

    public init(title: String, totalLine: String? = nil) {
        self.title = title; self.totalLine = totalLine
    }
}

public enum Exporter {
    /// Text for every format except `.pdf` (which returns "").
    public static func string(for lines: [ExportLine], format: ExportFormat, options: ExportOptions) -> String {
        switch format {
        case .plainText: return TextExport.plainText(lines)
        case .textWithAnswers: return TextExport.textWithAnswers(lines, options: options)
        case .markdown: return TextExport.markdown(lines, options: options)
        case .csv: return TextExport.csv(lines)
        case .pdf: return ""
        }
    }

    /// A paginated PDF of the note: US Letter in the US, Canada and Mexico, A4 elsewhere.
    /// Needs no window and no running application.
    public static func pdfData(for lines: [ExportLine], options: ExportOptions) -> Data {
        pdfData(for: lines, options: options, paper: .current)
    }

    static func pdfData(for lines: [ExportLine], options: ExportOptions, paper: PaperSize) -> Data {
        let layout = DocumentLayout(lines: lines, options: options, paper: paper)
        let data = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: paper.width, height: paper.height)
        let title = options.title.trimmingCharacters(in: .whitespacesAndNewlines)
        var info: [CFString: Any] = [kCGPDFContextCreator: "Abacus"]
        if !title.isEmpty { info[kCGPDFContextTitle] = title }
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, info as CFDictionary) else { return Data() }
        for index in layout.pages.indices {
            context.beginPDFPage(nil)
            layout.draw(pageAt: index, in: context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    /// Writes any format, UTF-8 for the text ones. The file is replaced atomically.
    public static func write(_ lines: [ExportLine], format: ExportFormat, options: ExportOptions, to url: URL) throws {
        let data: Data
        if format == .pdf {
            data = pdfData(for: lines, options: options)
            if data.isEmpty { throw CocoaError(.fileWriteUnknown) }
        } else {
            data = Data(string(for: lines, format: format, options: options).utf8)
        }
        try data.write(to: url, options: .atomic)
    }

    /// Opens the system print dialog, as a sheet on `window` when given.
    /// The pages are laid out by the same code as the PDF, for the paper chosen in the dialog.
    @MainActor
    public static func print(_ lines: [ExportLine], options: ExportOptions, window: NSWindow?) {
        guard let info = NSPrintInfo.shared.copy() as? NSPrintInfo else { return }
        // The layout draws its own 54 pt margins on the full sheet.
        info.topMargin = 0; info.bottomMargin = 0; info.leftMargin = 0; info.rightMargin = 0
        info.horizontalPagination = .clip
        info.verticalPagination = .clip
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false

        let view = PrintPagesView(lines: lines, options: options, paper: PaperSize(info.paperSize))
        let operation = NSPrintOperation(view: view, printInfo: info)
        let title = options.title.trimmingCharacters(in: .whitespacesAndNewlines)
        operation.jobTitle = title.isEmpty ? "Abacus" : title
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        if let window {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
    }

    /// "line = answer" per line, for Copy All. Lines without an answer are copied as typed.
    public static func clipboardText(for lines: [ExportLine]) -> String {
        lines.map { line in
            line.role == .calculation ? "\(line.source.trimmingTrailingWhitespace()) = \(line.result)" : line.source
        }.joined(separator: "\n")
    }
}

// MARK: - Shared line classification

enum LineRole: Equatable {
    case blank, heading, comment, calculation, text
}

extension ExportLine {
    /// What the line is for export purposes. Headings and comments never count as calculations.
    var role: LineRole {
        if isHeader { return .heading }
        if isComment { return .comment }
        if !result.isEmpty { return .calculation }
        return source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .blank : .text
    }

    /// Heading level (1–6) and text without the leading "#" marks. Level is 0 when there are none.
    var heading: (level: Int, text: String) {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let marks = trimmed.prefix(while: { $0 == "#" }).count
        let text = trimmed.dropFirst(marks).trimmingCharacters(in: .whitespacesAndNewlines)
        return (min(marks, 6), text)
    }

    /// Comment text without the leading "//".
    var commentText: String {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let slashes = trimmed.prefix(while: { $0 == "/" }).count
        return trimmed.dropFirst(slashes).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension String {
    func trimmingTrailingWhitespace() -> String {
        var view = Substring(self)
        while let last = view.last, last.isWhitespace { view.removeLast() }
        return String(view)
    }
}
