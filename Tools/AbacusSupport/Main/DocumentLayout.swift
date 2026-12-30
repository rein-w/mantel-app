// Page layout shared by the PDF export and printing: black text on white paper, laid out with CoreText.
// Coordinates inside the layout are measured from the top-left of the page; drawing flips them.
import AppKit
import CoreText

struct PaperSize: Equatable, Sendable {
    var width: CGFloat
    var height: CGFloat

    static let usLetter = PaperSize(width: 612, height: 792)
    static let a4 = PaperSize(width: 595.276, height: 841.89)

    init(width: CGFloat, height: CGFloat) {
        self.width = width; self.height = height
    }

    init(_ size: CGSize) {
        self.init(width: size.width, height: size.height)
    }

    /// US Letter in the United States, Canada and Mexico; A4 everywhere else.
    static func forRegion(_ regionCode: String?) -> PaperSize {
        guard let code = regionCode?.uppercased() else { return .a4 }
        return ["US", "CA", "MX"].contains(code) ? .usLetter : .a4
    }

    static var current: PaperSize {
        forRegion(Locale.current.region?.identifier)
    }
}

/// A font, colour and line height, with helpers to turn strings into CoreText lines.
struct TextStyle {
    let font: CTFont
    let color: CGColor
    let lineHeight: CGFloat

    /// Distance from the top of a line box to its baseline.
    var baselineOffset: CGFloat {
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        return (lineHeight - (ascent + descent)) / 2 + ascent
    }

    private func attributed(_ text: String) -> CFAttributedString {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        return NSAttributedString(string: text, attributes: attributes)
    }

    func line(_ text: String) -> CTLine {
        CTLineCreateWithAttributedString(attributed(text))
    }

    /// Wraps at word boundaries (falling back to characters) to fit `width`.
    func lines(_ text: String, width: CGFloat) -> [CTLine] {
        let string = attributed(text)
        let length = CFAttributedStringGetLength(string)
        guard length > 0 else { return [] }
        let typesetter = CTTypesetterCreateWithAttributedString(string)
        var result: [CTLine] = []
        var start = 0
        while start < length {
            var count = CTTypesetterSuggestLineBreak(typesetter, start, Double(max(width, 1)))
            if count <= 0 { count = length - start }
            result.append(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count)))
            start += count
        }
        return result
    }
}

struct DocumentLayout {
    enum Operation {
        /// A line of text whose origin is at `x`, with its baseline `baseline` points below the page top.
        case text(CTLine, x: CGFloat, baseline: CGFloat)
        /// A hairline `y` points below the page top.
        case rule(y: CGFloat, from: CGFloat, to: CGFloat)
    }

    struct Page {
        var operations: [Operation] = []
    }

    static let margin: CGFloat = 54
    static let ruleColor = CGColor(gray: 0.62, alpha: 1)
    static let ruleWidth: CGFloat = 0.5

    let paper: PaperSize
    let pages: [Page]

    // MARK: Styles

    private struct Styles {
        static let black = CGColor(gray: 0, alpha: 1)
        static let grey = CGColor(gray: 0.45, alpha: 1)

        let title = TextStyle(font: NSFont.systemFont(ofSize: 20, weight: .semibold), color: black, lineHeight: 26)
        let heading = TextStyle(font: NSFont.systemFont(ofSize: 13, weight: .semibold), color: black, lineHeight: 20)
        let body = TextStyle(font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), color: black, lineHeight: 16)
        let answer = TextStyle(font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium), color: black, lineHeight: 16)
        let comment = TextStyle(font: Styles.italic(NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)), color: grey, lineHeight: 16)
        let total = TextStyle(font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold), color: black, lineHeight: 18)
        let footer = TextStyle(font: NSFont.systemFont(ofSize: 9, weight: .regular), color: grey, lineHeight: 12)

        /// The italic face when the family has one, otherwise a slanted copy.
        static func italic(_ font: NSFont) -> CTFont {
            let base = font as CTFont
            if let italic = CTFontCreateCopyWithSymbolicTraits(base, 0, nil, .traitItalic, .traitItalic) {
                return italic
            }
            var slant = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)
            return CTFontCreateCopyWithAttributes(base, 0, &slant, nil)
        }
    }

    // MARK: Page builder

    private struct Builder {
        let left: CGFloat
        let right: CGFloat
        let top: CGFloat
        let bottom: CGFloat
        var pages = [Page()]
        var y: CGFloat
        /// True at the top of a page and right after the title, where spacing above a block is dropped.
        var atBlockStart = true
        var pageIsEmpty = true

        init(paper: PaperSize, margin: CGFloat) {
            left = margin; right = paper.width - margin
            top = margin; bottom = paper.height - margin
            y = margin
        }

        var width: CGFloat { right - left }

        func fits(_ height: CGFloat) -> Bool { y + height <= bottom + 0.01 }

        mutating func newPage() {
            pages.append(Page())
            y = top
            atBlockStart = true
            pageIsEmpty = true
        }

        /// Starts a new page unless `height` fits on this one (or the page is still empty).
        mutating func ensure(_ height: CGFloat) {
            if !fits(height) && !pageIsEmpty { newPage() }
        }

        /// Vertical space between blocks; dropped at the top of a page.
        mutating func space(_ height: CGFloat) {
            if !atBlockStart { y += height }
        }

        mutating func place(left leftLine: CTLine?, right rightLine: CTLine?, style: TextStyle) {
            ensure(style.lineHeight)
            let baseline = y + style.baselineOffset
            if let leftLine {
                pages[pages.count - 1].operations.append(.text(leftLine, x: left, baseline: baseline))
            }
            if let rightLine {
                let x = right - DocumentLayout.visibleWidth(of: rightLine)
                pages[pages.count - 1].operations.append(.text(rightLine, x: x, baseline: baseline))
            }
            y += style.lineHeight
            atBlockStart = false
            pageIsEmpty = false
        }

        mutating func rule() {
            pages[pages.count - 1].operations.append(.rule(y: y, from: left, to: right))
            pageIsEmpty = false
        }
    }

    // MARK: Layout

    init(lines: [ExportLine], options: ExportOptions, paper: PaperSize) {
        self.paper = paper
        let styles = Styles()
        var builder = Builder(paper: paper, margin: Self.margin)
        let contentWidth = builder.width

        // Title and hairline.
        let title = options.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty {
            for line in styles.title.lines(title, width: contentWidth) {
                builder.place(left: line, right: nil, style: styles.title)
            }
            builder.y += 6
            builder.rule()
            builder.y += 14
            builder.atBlockStart = true
        }

        // The answer column is as wide as the widest answer, but never more than half the page.
        var answers: [Int: CTLine] = [:]
        var widestAnswer: CGFloat = 0
        for (index, line) in lines.enumerated() where line.role == .calculation {
            let answer = styles.answer.line(line.result)
            answers[index] = answer
            widestAnswer = max(widestAnswer, Self.visibleWidth(of: answer))
        }
        let answerColumn = min(ceil(widestAnswer), floor(contentWidth * 0.5))
        let gutter: CGFloat = answers.isEmpty ? 0 : 18
        let sourceWidth = contentWidth - answerColumn - gutter

        for (index, line) in lines.enumerated() {
            switch line.role {
            case .blank:
                builder.space(styles.body.lineHeight * 0.6)

            case .heading:
                let parsed = line.heading.text
                let text = parsed.isEmpty ? Self.printable(line.source) : parsed
                let wrapped = styles.heading.lines(text, width: contentWidth)
                guard !wrapped.isEmpty else { continue }
                builder.space(8)
                // Keep a heading with at least one line of what follows.
                builder.ensure(CGFloat(wrapped.count) * styles.heading.lineHeight + styles.body.lineHeight)
                for textLine in wrapped { builder.place(left: textLine, right: nil, style: styles.heading) }
                builder.y += 2

            case .comment:
                let parsed = line.commentText
                let text = parsed.isEmpty ? Self.printable(line.source) : parsed
                let wrapped = styles.comment.lines(text, width: contentWidth)
                Self.keepTogether(wrapped.count, style: styles.comment, in: &builder)
                for textLine in wrapped { builder.place(left: textLine, right: nil, style: styles.comment) }

            case .text:
                let wrapped = styles.body.lines(Self.printable(line.source), width: contentWidth)
                Self.keepTogether(wrapped.count, style: styles.body, in: &builder)
                for textLine in wrapped { builder.place(left: textLine, right: nil, style: styles.body) }

            case .calculation:
                let wrapped = styles.body.lines(Self.printable(line.source), width: sourceWidth)
                guard let answer = answers[index] else { continue }
                if Self.visibleWidth(of: answer) <= answerColumn + 0.5 {
                    // The answer sits on the first line; a long source wraps underneath, short of the column.
                    Self.keepTogether(max(wrapped.count, 1), style: styles.body, in: &builder)
                    builder.place(left: wrapped.first, right: answer, style: styles.body)
                    for textLine in wrapped.dropFirst() { builder.place(left: textLine, right: nil, style: styles.body) }
                } else {
                    // An answer too wide for the column goes on its own lines below the source.
                    let answerLines = styles.answer.lines(line.result, width: contentWidth)
                    Self.keepTogether(wrapped.count + answerLines.count, style: styles.body, in: &builder)
                    for textLine in wrapped { builder.place(left: textLine, right: nil, style: styles.body) }
                    for answerLine in answerLines { builder.place(left: nil, right: answerLine, style: styles.answer) }
                }
            }
        }

        // Total, between two hairlines, kept on one page.
        if let total = options.totalLine?.trimmingCharacters(in: .whitespacesAndNewlines), !total.isEmpty {
            let wrapped = styles.total.lines(total, width: contentWidth)
            let height = 10 + 6 + CGFloat(wrapped.count) * styles.total.lineHeight + 6
            builder.ensure(height)
            builder.space(10)
            builder.rule()
            builder.y += 6
            for textLine in wrapped { builder.place(left: nil, right: textLine, style: styles.total) }
            builder.y += 6
            builder.rule()
        }

        // Page numbers, only when there is more than one page.
        var pages = builder.pages
        if pages.count > 1 {
            for index in pages.indices {
                let footer = styles.footer.line("Page \(index + 1) of \(pages.count)")
                let x = (paper.width - Self.visibleWidth(of: footer)) / 2
                pages[index].operations.append(.text(footer, x: x, baseline: paper.height - 30))
            }
        }
        self.pages = pages
    }

    /// Short blocks move to the next page whole; long ones are allowed to break between lines.
    private static func keepTogether(_ lineCount: Int, style: TextStyle, in builder: inout Builder) {
        guard lineCount > 1, lineCount <= 4 else { return }
        builder.ensure(CGFloat(lineCount) * style.lineHeight)
    }

    /// Tabs become four spaces (the default tab stops are too wide for a narrow page) and trailing space goes.
    private static func printable(_ source: String) -> String {
        source.replacingOccurrences(of: "\t", with: "    ").trimmingTrailingWhitespace()
    }

    static func visibleWidth(of line: CTLine) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
    }

    // MARK: Drawing

    /// Draws one page into a context whose origin is the bottom-left of the page, as in PDF.
    func draw(pageAt index: Int, in context: CGContext) {
        guard pages.indices.contains(index) else { return }
        context.saveGState()
        context.textMatrix = .identity
        context.setStrokeColor(Self.ruleColor)
        context.setLineWidth(Self.ruleWidth)
        for operation in pages[index].operations {
            switch operation {
            case let .text(line, x, baseline):
                context.textPosition = CGPoint(x: x, y: paper.height - baseline)
                CTLineDraw(line, context)
            case let .rule(y, from, to):
                context.move(to: CGPoint(x: from, y: paper.height - y))
                context.addLine(to: CGPoint(x: to, y: paper.height - y))
                context.strokePath()
            }
        }
        context.restoreGState()
    }
}

// MARK: - Printing

/// Stacks the laid-out pages top to bottom so `NSPrintOperation` can ask for them one at a time.
final class PrintPagesView: NSView {
    private let lines: [ExportLine]
    private let options: ExportOptions
    private var layout: DocumentLayout

    init(lines: [ExportLine], options: ExportOptions, paper: PaperSize) {
        self.lines = lines
        self.options = options
        self.layout = DocumentLayout(lines: lines, options: options, paper: paper)
        super.init(frame: .zero)
        resizeToFitPages()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var pageCount: Int { layout.pages.count }

    private func resizeToFitPages() {
        setFrameSize(NSSize(width: layout.paper.width, height: layout.paper.height * CGFloat(layout.pages.count)))
    }

    /// Lays the note out again when the paper or orientation is changed in the print dialog.
    private func adoptPaper(of info: NSPrintInfo?) {
        guard let size = info?.paperSize, size.width > 0, size.height > 0 else { return }
        let paper = PaperSize(size)
        guard paper != layout.paper else { return }
        layout = DocumentLayout(lines: lines, options: options, paper: paper)
        resizeToFitPages()
    }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        adoptPaper(of: NSPrintOperation.current?.printInfo)
        range.pointee = NSRange(location: 1, length: layout.pages.count)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        let paper = layout.paper
        // Not flipped: page 1 is the top slice of the view.
        return NSRect(x: 0, y: CGFloat(layout.pages.count - page) * paper.height, width: paper.width, height: paper.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for index in layout.pages.indices {
            let pageRect = rectForPage(index + 1)
            guard pageRect.intersects(dirtyRect) else { continue }
            context.saveGState()
            context.translateBy(x: 0, y: pageRect.minY)
            layout.draw(pageAt: index, in: context)
            context.restoreGState()
        }
    }
}
