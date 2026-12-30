import AppKit
import AbacusEngine

/// The note editor: one TextKit 1 text view whose text container stops short of the right edge,
/// leaving a column where each line's answer is drawn level with the first row of that line.
@MainActor
final class EditorTextView: NSTextView, @MainActor NSLayoutManagerDelegate {
    enum Metrics {
        static let leftInset: CGFloat = 24
        static let topInset: CGFloat = 6
        /// Clear space between the end of a full text row and the column rule.
        static let textGap: CGFloat = 12
        static let columnLeftPad: CGFloat = 16
        static let columnRightPad: CGFloat = 22
        static let minColumn: CGFloat = 90
        static let maxColumnShare: CGFloat = 0.45
    }

    /// Called with the text that was put on the clipboard when an answer is clicked.
    var onCopyAnswer: ((String) -> Void)?

    /// Called with text files dropped on the note: they are imported, not pasted in as paths.
    /// Says whether it took them all. If not, whoever they came from keeps them.
    var onDropFiles: (([URL]) -> Bool)?

    /// The engine's answer for every line of the current text.
    private(set) var lines: [LineResult] = []
    private var variableNames: [String] = []
    /// Character range of every line, without its line break. Same count as the engine's lines.
    private(set) var lineRanges: [NSRange] = [NSRange(location: 0, length: 0)]
    private(set) var fonts = Theme.Fonts(size: 15)

    private var ownedStorage: NSTextStorage?
    /// Widths of answers already measured (by their text), so typing does not re-measure the note.
    private var answerWidths: [String: CGFloat] = [:]
    private var errorWidths: [String: CGFloat] = [:]
    /// True when fonts and colours must be redone for every line, not just the changed ones.
    private var needsFullRestyle = true
    /// Text edits since the last styling pass, and where the latest one was (current positions).
    private var editsSinceRestyle = 0
    private var lastEditedRange: NSRange?
    private var columnWidth: CGFloat = Metrics.minColumn
    private var widestAnswer: CGFloat = 0
    private var hoveredLine: Int?
    private var hoverArea: NSTrackingArea?
    /// A text change in progress that adds or removes lines: old lines from `fromLine` on move by `delta`.
    private var pendingShift: (fromLine: Int, delta: Int, oldLineCount: Int)?
    private var isRenumbering = false

    // MARK: Construction

    /// Builds the TextKit 1 stack by hand (so `layoutManager` is always there) inside a scroll view.
    static func makeInScrollView() -> (scrollView: NSScrollView, textView: EditorTextView) {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)

        let textView = EditorTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 300), textContainer: container)
        textView.ownedStorage = storage
        layoutManager.delegate = textView
        NotificationCenter.default.addObserver(textView, selector: #selector(storageDidProcessEditing(_:)),
                                               name: NSTextStorage.didProcessEditingNotification, object: storage)
        textView.configure()

        let scrollView = EditorScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = Theme.background
        scrollView.documentView = textView
        return (scrollView, textView)
    }

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
    }

    required init?(coder: NSCoder) {
        fatalError("EditorTextView is created in code")
    }

    private func configure() {
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        usesFontPanel = false
        usesRuler = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        smartInsertDeleteEnabled = false

        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        minSize = NSSize(width: 0, height: 0)
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textContainerInset = NSSize(width: Metrics.leftInset, height: Metrics.topInset)

        drawsBackground = true
        backgroundColor = Theme.background
        insertionPointColor = Theme.brass
        selectedTextAttributes = [.backgroundColor: Theme.selection]
        font = fonts.body
        textColor = Theme.text
        typingAttributes = baseAttributes
        setAccessibilityLabel("Note")
    }

    private var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: fonts.body, .foregroundColor: Theme.text]
    }

    // MARK: Content

    /// Replaces the whole note (switching notes). Not undoable.
    func load(_ text: String) {
        needsFullRestyle = true
        string = text
        if let storage = textStorage {
            storage.setAttributes(baseAttributes, range: NSRange(location: 0, length: storage.length))
        }
        typingAttributes = baseAttributes
        undoManager?.removeAllActions()
        hoveredLine = nil
    }

    var fontSize: CGFloat {
        get { fonts.size }
        set {
            guard newValue != fonts.size else { return }
            fonts = Theme.Fonts(size: newValue)
            answerWidths.removeAll()
            errorWidths.removeAll()
            needsFullRestyle = true
            if let storage = textStorage {
                storage.addAttribute(.font, value: fonts.body, range: NSRange(location: 0, length: storage.length))
            }
            typingAttributes = baseAttributes
            apply(lines: lines, variableNames: variableNames)
        }
    }

    /// Takes a fresh evaluation of the current text: colours, heading fonts and the answers column.
    func apply(lines: [LineResult], variableNames: [String]) {
        let previous = self.lines
        self.lines = lines
        self.variableNames = variableNames
        lineRanges = Self.lineRanges(of: string as NSString)
        restyle(previous: previous)
        measureAnswers()
        updateColumnWidth()
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    /// Every line's range, split at line feeds. Reads the text in blocks: asking the text storage
    /// for one line at a time is slow on a long note.
    private static func lineRanges(of text: NSString) -> [NSRange] {
        let length = text.length
        var ranges: [NSRange] = []
        var start = 0
        var offset = 0
        var buffer = [unichar](repeating: 0, count: min(max(length, 1), 16_384))
        while offset < length {
            let count = min(buffer.count, length - offset)
            buffer.withUnsafeMutableBufferPointer { pointer in
                guard let base = pointer.baseAddress else { return }
                text.getCharacters(base, range: NSRange(location: offset, length: count))
            }
            for i in 0..<count where buffer[i] == 0x0A {
                ranges.append(NSRange(location: start, length: offset + i - start))
                start = offset + i + 1
            }
            offset += count
        }
        ranges.append(NSRange(location: start, length: length - start))
        return ranges
    }

    /// Index of the line holding the character at `location` (the caret counts as on its line).
    func lineIndex(forCharacter location: Int) -> Int {
        var low = 0
        var high = lineRanges.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lineRanges[middle].location <= location { low = middle } else { high = middle - 1 }
        }
        return max(0, low)
    }

    var currentLineIndex: Int { lineIndex(forCharacter: selectedRange().location) }

    /// The lines touched by the selection.
    var selectedLineIndexes: IndexSet {
        let selection = selectedRange()
        let first = lineIndex(forCharacter: selection.location)
        var last = lineIndex(forCharacter: NSMaxRange(selection))
        // A selection that ends right after a line break has not really entered the next line.
        if last > first, selection.length > 0, lineRanges[last].location == NSMaxRange(selection) { last -= 1 }
        return IndexSet(integersIn: first...last)
    }

    func lineResult(_ index: Int) -> LineResult? {
        guard index >= 0, index < lines.count, index < lineRanges.count else { return nil }
        return lines[index]
    }

    // MARK: Styling

    /// Colours go on as layout-manager temporary attributes so undo never sees them. Fonts (headings,
    /// italic comments) have to be real attributes; they are set on the storage directly, which does
    /// not register undo either.
    ///
    /// Only lines whose text or answer changed are redone: styling moves with the text when it is
    /// edited, so the rest of the note is already right. `previous` is the evaluation that the
    /// current styling was made from.
    private func restyle(previous: [LineResult]) {
        guard let layoutManager, let storage = textStorage else { return }
        // Leave the text alone while an input method is composing (marked text).
        guard !hasMarkedText() else {
            needsFullRestyle = true
            return
        }
        var changed = 0..<lineRanges.count
        if !needsFullRestyle, editsSinceRestyle <= 1 {
            changed = changedLines(from: previous, edited: editsSinceRestyle == 1 ? lastEditedRange : nil)
        }
        needsFullRestyle = false
        editsSinceRestyle = 0
        lastEditedRange = nil
        guard !changed.isEmpty else {
            typingAttributes = baseAttributes
            return
        }
        let firstCharacter = lineRanges[changed.lowerBound].location
        let endCharacter = changed.upperBound < lineRanges.count ? lineRanges[changed.upperBound].location : storage.length
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange:
            NSRange(location: firstCharacter, length: endCharacter - firstCharacter))

        storage.beginEditing()
        for index in changed {
            let content = lineRanges[index]
            let hasBreak = index < lineRanges.count - 1
            let full = NSRange(location: content.location, length: content.length + (hasBreak ? 1 : 0))
            guard full.length > 0 else { continue }
            let line = lineResult(index)
            let kind = line?.kind ?? .text
            let spans = (line?.spans ?? []).compactMap { span -> (NSRange, TokenKind)? in
                let range = NSIntersectionRange(NSRange(location: content.location + span.range.location, length: span.range.length), content)
                return range.length > 0 ? (range, span.kind) : nil
            }

            // Fonts
            if kind == .header {
                setFont(fonts.heading, range: full, in: storage)
            } else {
                var italic = spans.filter { $0.1 == .comment }.map { $0.0 }
                if kind == .comment && italic.isEmpty { italic = [content] }
                var cursor = full.location
                for range in italic where range.location >= cursor {
                    setFont(fonts.body, range: NSRange(location: cursor, length: range.location - cursor), in: storage)
                    setFont(fonts.comment, range: range, in: storage)
                    cursor = NSMaxRange(range)
                }
                setFont(fonts.body, range: NSRange(location: cursor, length: NSMaxRange(full) - cursor), in: storage)
            }

            // Colours
            guard content.length > 0 else { continue }
            switch kind {
            case .header:
                let text = (storage.string as NSString).substring(with: content)
                let marks = text.prefix { $0 == "#" || $0 == " " || $0 == "\t" }.utf16.count
                if marks > 0 {
                    layoutManager.addTemporaryAttribute(.foregroundColor, value: Theme.muted,
                                                        forCharacterRange: NSRange(location: content.location, length: marks))
                }
            case .comment, .text:
                layoutManager.addTemporaryAttribute(.foregroundColor, value: Theme.muted, forCharacterRange: content)
                fallthrough
            default:
                for (range, token) in spans {
                    guard let colour = Self.colour(for: token) else { continue }
                    layoutManager.addTemporaryAttribute(.foregroundColor, value: colour, forCharacterRange: range)
                }
            }
        }
        storage.endEditing()
        typingAttributes = baseAttributes
    }

    /// The lines that need their fonts and colours redone: those that differ from `previous`, plus
    /// those touched by the latest edit (their characters may be new even if the text reads the same).
    private func changedLines(from previous: [LineResult], edited: NSRange?) -> Range<Int> {
        func same(_ a: LineResult, _ b: LineResult) -> Bool {
            a.kind == b.kind && a.source == b.source && a.spans == b.spans
        }
        let count = min(lines.count, lineRanges.count)
        let limit = min(previous.count, count)
        var prefix = 0
        while prefix < limit, same(previous[prefix], lines[prefix]) { prefix += 1 }
        var suffix = 0
        while suffix < limit - prefix, same(previous[previous.count - 1 - suffix], lines[count - 1 - suffix]) { suffix += 1 }
        // With no shared ending, the last line gained or lost its line break: redo it too.
        if suffix == 0, previous.count != count { prefix = max(0, min(prefix, limit - 1)) }
        var lower = prefix
        var upper = lineRanges.count - suffix
        if let edited {
            let first = lineIndex(forCharacter: edited.location)
            let last = lineIndex(forCharacter: NSMaxRange(edited))
            lower = min(lower, first)
            upper = max(upper, last + 1)
        }
        lower = max(0, min(lower, lineRanges.count))
        upper = max(lower, min(upper, lineRanges.count))
        return lower..<upper
    }

    @objc private func storageDidProcessEditing(_ notification: Notification) {
        guard let storage = notification.object as? NSTextStorage, storage.editedMask.contains(.editedCharacters) else { return }
        editsSinceRestyle += 1
        lastEditedRange = storage.editedRange
    }

    /// Fonts and colours of the whole text, as text. The self-test compares the result of
    /// incremental styling with a fresh editor styled in one pass.
    func stylingFingerprint() -> String {
        guard let layoutManager, let storage = textStorage else { return "" }
        var out: [String] = []
        let whole = NSRange(location: 0, length: storage.length)
        var index = 0
        while index < storage.length {
            var run = NSRange()
            let font = storage.attribute(.font, at: index, longestEffectiveRange: &run, in: whole) as? NSFont
            let role: String
            if font == fonts.heading { role = "heading" }
            else if font == fonts.comment { role = "comment" }
            else if font == fonts.body { role = "body" }
            else { role = "\(font?.fontName ?? "-") \(font?.pointSize ?? 0)" }
            out.append("font \(run.location)+\(run.length) \(role)")
            index = NSMaxRange(run)
        }
        index = 0
        while index < storage.length {
            var run = NSRange()
            let colour = layoutManager.temporaryAttribute(.foregroundColor, atCharacterIndex: index,
                                                          longestEffectiveRange: &run, in: whole) as? NSColor
            let name: String
            if colour == nil { name = "plain" }
            else if colour === Theme.muted { name = "muted" }
            else if colour === Theme.verdigris { name = "verdigris" }
            else if colour === Theme.clay { name = "clay" }
            else { name = "other" }
            out.append("colour \(run.location)+\(run.length) \(name)")
            index = NSMaxRange(run)
        }
        return out.joined(separator: "\n")
    }

    /// The fingerprint a brand-new editor gives for the same text and answers (styled in one pass).
    func referenceStylingFingerprint() -> String {
        let fresh = EditorTextView.makeInScrollView().textView
        fresh.fontSize = fontSize
        fresh.load(string)
        fresh.apply(lines: lines, variableNames: variableNames)
        return fresh.stylingFingerprint()
    }

    private func setFont(_ font: NSFont, range: NSRange, in storage: NSTextStorage) {
        guard range.length > 0 else { return }
        var effective = NSRange()
        let current = storage.attribute(.font, at: range.location, longestEffectiveRange: &effective, in: range) as? NSFont
        if current == font && NSMaxRange(effective) >= NSMaxRange(range) { return }
        storage.addAttribute(.font, value: font, range: range)
    }

    /// nil means the ordinary text colour.
    private static func colour(for token: TokenKind) -> NSColor? {
        switch token {
        case .number, .header: return nil
        case .op, .label, .comment, .text: return Theme.muted
        case .unit, .keyword, .function, .constant, .date, .tag: return Theme.verdigris
        case .variable: return Theme.clay
        }
    }

    // MARK: Multiplication sign

    /// Draws a lone `*` in the typing face as ×. Only the picture changes: the note still holds
    /// `*`, so copying, saving and exporting are unaffected.
    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes: UnsafePointer<Int>,
                       font: NSFont,
                       forGlyphRange glyphRange: NSRange) -> Int {
        guard glyphRange.length > 0, font == fonts.body || font == fonts.comment,
              let text = textStorage?.string as NSString? else { return 0 }
        let star: unichar = 0x2A
        var swapped: [CGGlyph]?
        for i in 0..<glyphRange.length {
            let index = characterIndexes[i]
            guard index < text.length, text.character(at: index) == star else { continue }
            // "**" (a power) keeps its asterisks.
            if index > 0, text.character(at: index - 1) == star { continue }
            if index + 1 < text.length, text.character(at: index + 1) == star { continue }
            guard let times = Self.timesGlyph(in: font) else { return 0 }
            if swapped == nil { swapped = Array(UnsafeBufferPointer(start: glyphs, count: glyphRange.length)) }
            swapped?[i] = times
        }
        guard let swapped else { return 0 }
        layoutManager.setGlyphs(swapped, properties: properties, characterIndexes: characterIndexes,
                                font: font, forGlyphRange: glyphRange)
        return glyphRange.length
    }

    /// The font's own × glyph, if it has one.
    private static func timesGlyph(in font: NSFont) -> CGGlyph? {
        var character: unichar = 0x00D7
        var glyph: CGGlyph = 0
        guard CTFontGetGlyphsForCharacters(font as CTFont, &character, &glyph, 1), glyph != 0 else { return nil }
        return glyph
    }

    // MARK: Line metrics

    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
                       lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
                       baselineOffset: UnsafeMutablePointer<CGFloat>,
                       in textContainer: NSTextContainer,
                       forGlyphRange glyphRange: NSRange) -> Bool {
        var isHeading = false
        var startsParagraph = true
        if let storage = textStorage {
            let index = layoutManager.characterIndexForGlyph(at: glyphRange.location)
            if index < storage.length, let font = storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont {
                isHeading = font == fonts.heading
            }
            startsParagraph = index == 0 || (storage.string as NSString).character(at: index - 1) == 0x0A
        }
        // A heading gets a little air above its first row; wrapped rows sit at the normal pitch.
        let air = isHeading && startsParagraph ? fonts.headingExtraAbove : 0
        let natural = lineFragmentRect.pointee.height
        let target = max(natural, (isHeading ? fonts.headingLineHeight : fonts.lineHeight) + air)
        let extra = target - natural
        guard extra > 0.01 else { return false }
        // Share the remaining leading above and below the text.
        let above = air + ((extra - air) / 2).rounded(.down)
        lineFragmentRect.pointee.size.height = target
        lineFragmentUsedRect.pointee.size.height = target
        baselineOffset.pointee += above
        return true
    }

    func layoutManager(_ layoutManager: NSLayoutManager, didCompleteLayoutFor textContainer: NSTextContainer?, atEnd layoutFinishedFlag: Bool) {
        // The empty last line is not offered to the delegate above; give it the same height.
        guard layoutFinishedFlag, let container = layoutManager.extraLineFragmentTextContainer else { return }
        var rect = layoutManager.extraLineFragmentRect
        var used = layoutManager.extraLineFragmentUsedRect
        guard abs(rect.height - fonts.lineHeight) > 0.01 else { return }
        rect.size.height = fonts.lineHeight
        used.size.height = fonts.lineHeight
        layoutManager.setExtraLineFragmentRect(rect, usedRect: used, textContainer: container)
    }

    // MARK: Answers column

    private func answerString(forLine index: Int) -> NSAttributedString? {
        guard let line = lineResult(index) else { return nil }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right
        paragraph.lineBreakMode = .byTruncatingTail
        switch line.kind {
        case .value where !line.display.isEmpty:
            return NSAttributedString(string: line.display, attributes: [
                .font: fonts.answer, .foregroundColor: Theme.brass, .paragraphStyle: paragraph])
        case .error:
            guard let message = line.errorMessage, !message.isEmpty else { return nil }
            return NSAttributedString(string: message, attributes: [
                .font: fonts.error, .foregroundColor: Theme.error, .paragraphStyle: paragraph])
        default:
            return nil
        }
    }

    private func measureAnswers() {
        var widest: CGFloat = 0
        for index in 0..<lines.count {
            if let width = answerWidth(forLine: index) { widest = max(widest, width) }
        }
        widestAnswer = widest
    }

    /// Width of line `index`'s answer as drawn, measured once per distinct answer text.
    private func answerWidth(forLine index: Int) -> CGFloat? {
        guard let line = lineResult(index) else { return nil }
        switch line.kind {
        case .value where !line.display.isEmpty:
            if let known = answerWidths[line.display] { return known }
            guard let text = answerString(forLine: index) else { return nil }
            let width = ceil(text.size().width)
            if answerWidths.count > 20_000 { answerWidths.removeAll() }
            answerWidths[line.display] = width
            return width
        case .error:
            guard let message = line.errorMessage, !message.isEmpty else { return nil }
            if let known = errorWidths[message] { return known }
            guard let text = answerString(forLine: index) else { return nil }
            let width = ceil(text.size().width)
            if errorWidths.count > 20_000 { errorWidths.removeAll() }
            errorWidths[message] = width
            return width
        default:
            return nil
        }
    }

    /// As wide as the widest answer plus padding, between 90 pt and 45 % of the view. Rounded up to
    /// a 12 pt step so the column does not twitch with every digit.
    private func updateColumnWidth() {
        let limit = max(Metrics.minColumn, (bounds.width * Metrics.maxColumnShare).rounded(.down))
        let wanted = ((widestAnswer + Metrics.columnLeftPad + Metrics.columnRightPad) / 12).rounded(.up) * 12
        let width = min(max(Metrics.minColumn, wanted), limit)
        if abs(width - columnWidth) > 0.5 {
            columnWidth = width
            needsDisplay = true
        }
        guard let container = textContainer else { return }
        let textWidth = max(60, bounds.width - Metrics.leftInset - Metrics.textGap - columnWidth)
        if abs(container.size.width - textWidth) > 0.5 {
            container.size = NSSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude)
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateColumnWidth()
    }

    private struct AnswerPlacement {
        let text: NSAttributedString
        /// Where the text is drawn (full column width; the text is right-aligned inside).
        let drawRect: NSRect
        /// The inked area plus a little padding: hover highlight and click target.
        let hitRect: NSRect
        let isAggregate: Bool
    }

    private func placement(forLine index: Int) -> AnswerPlacement? {
        guard let layoutManager, index < lineRanges.count, lineRanges[index].length > 0,
              let text = answerString(forLine: index) else { return nil }
        let origin = textContainerOrigin
        let glyph = layoutManager.glyphIndexForCharacter(at: lineRanges[index].location)
        guard glyph < layoutManager.numberOfGlyphs else { return nil }
        // The first row of the line: wrapped lines keep their answer at the top.
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let baseline = origin.y + fragment.minY + layoutManager.location(forGlyphAt: glyph).y
        guard let font = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else { return nil }

        let left = bounds.width - columnWidth + Metrics.columnLeftPad
        let right = bounds.width - Metrics.columnRightPad
        let available = max(10, right - left)
        let top = baseline - layoutManager.defaultBaselineOffset(for: font)
        let height = layoutManager.defaultLineHeight(for: font)
        let drawRect = NSRect(x: left, y: top, width: available, height: height + 2)
        let inked = min(available, answerWidth(forLine: index) ?? ceil(text.size().width))
        let row = NSRect(x: 0, y: origin.y + fragment.minY, width: bounds.width, height: fragment.height)
        let rowHeight = min(row.height, fonts.lineHeight)
        let hitRect = NSRect(x: right - inked - 7, y: row.maxY - rowHeight + 1, width: inked + 14, height: rowHeight - 2)
        return AnswerPlacement(text: text, drawRect: drawRect, hitRect: hitRect, isAggregate: lineResult(index)?.isAggregate ?? false)
    }

    /// Lines with any part inside `rect` (view coordinates).
    private func lineIndexes(in rect: NSRect) -> ClosedRange<Int>? {
        guard let layoutManager, let container = textContainer, !lineRanges.isEmpty else { return nil }
        let origin = textContainerOrigin
        let query = NSRect(x: 0, y: rect.minY - origin.y, width: container.size.width, height: rect.height)
        let glyphs = layoutManager.glyphRange(forBoundingRect: query, in: container)
        let characters = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let first = lineIndex(forCharacter: characters.location)
        let last = lineIndex(forCharacter: NSMaxRange(characters))
        return first...max(first, last)
    }

    /// Centre of line `index`'s answer in view coordinates, if it has one (used by the self-test).
    func answerCentre(forLine index: Int) -> NSPoint? {
        placement(forLine: index).map { NSPoint(x: $0.hitRect.midX, y: $0.hitRect.midY) }
    }

    private func answerLine(at point: NSPoint) -> Int? {
        guard point.x >= bounds.width - columnWidth,
              let lines = lineIndexes(in: NSRect(x: 0, y: point.y - 1, width: 1, height: 2)) else { return nil }
        for index in lines {
            if let placement = placement(forLine: index), placement.hitRect.contains(point) { return index }
        }
        return nil
    }

    // MARK: Drawing

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        // The ledger rule between the text and its answers.
        let ruleX = (bounds.width - columnWidth).rounded()
        if rect.minX <= ruleX + 1 && rect.maxX >= ruleX {
            Theme.hairline.setFill()
            NSRect(x: ruleX, y: rect.minY, width: 1, height: rect.height).fill(using: .sourceOver)
        }
        if let hoveredLine, let placement = placement(forLine: hoveredLine), placement.hitRect.intersects(rect) {
            Theme.answerHover.setFill()
            NSBezierPath(roundedRect: placement.hitRect, xRadius: 5, yRadius: 5).fill()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // NSTextView narrows the clip to the text container while drawing and leaves it that way;
        // restore it so the answers column can be drawn.
        NSGraphicsContext.saveGraphicsState()
        super.draw(dirtyRect)
        NSGraphicsContext.restoreGraphicsState()
        if textStorage?.length == 0 {
            // An empty note says what it is for.
            let hint = NSAttributedString(string: "Type a sum, e.g. 12 * 4.50", attributes: [.font: fonts.comment, .foregroundColor: Theme.muted.withAlphaComponent(0.7)])
            let origin = textContainerOrigin
            hint.draw(with: NSRect(x: origin.x, y: origin.y + ((fonts.lineHeight - (layoutManager?.defaultLineHeight(for: fonts.body) ?? fonts.lineHeight)) / 2).rounded(.down),
                                   width: max(10, bounds.width - origin.x - 12), height: fonts.lineHeight),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            return
        }
        guard dirtyRect.maxX >= bounds.width - columnWidth, let lines = lineIndexes(in: dirtyRect) else { return }
        for index in lines {
            guard let placement = placement(forLine: index), placement.drawRect.intersects(dirtyRect.insetBy(dx: 0, dy: -4)) else { continue }
            if placement.isAggregate {
                // A summing rule above totals, as in a ledger.
                Theme.muted.withAlphaComponent(0.55).setFill()
                NSRect(x: placement.hitRect.minX + 7, y: placement.hitRect.minY - 1, width: placement.hitRect.width - 14, height: 1)
                    .fill(using: .sourceOver)
            }
            placement.text.draw(with: placement.drawRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    /// Snapshot mode: show the hover highlight without a pointer.
    func setHoveredLineForSnapshot(_ index: Int?) {
        hoveredLine = index
        needsDisplay = true
    }

    // MARK: VoiceOver

    /// The answers are drawn, not typed, so VoiceOver finds them in a list of their own beside the note.
    private(set) lazy var answerList = AnswerList(textView: self)

    var linesWithAnswers: [Int] { lines.indices.filter { spokenAnswer(forLine: $0) != nil } }

    /// “Answer 42”, or why there is none.
    func spokenAnswer(forLine index: Int) -> String? {
        guard let line = lineResult(index) else { return nil }
        switch line.kind {
        case .value where !line.display.isEmpty: return "Answer \(line.display)"
        case .error: return line.errorMessage.flatMap { $0.isEmpty ? nil : $0 }
        default: return nil
        }
    }

    /// Where an answer is on screen. nil gives the whole column.
    fileprivate func answerFrame(forLine index: Int?) -> NSRect {
        guard let window else { return .zero }
        let rect = index.map { placement(forLine: $0)?.hitRect ?? .zero }
            ?? NSRect(x: bounds.width - columnWidth, y: visibleRect.minY, width: columnWidth, height: visibleRect.height)
        return window.convertToScreen(convert(rect, to: nil))
    }

    fileprivate func copyAnswer(ofLine index: Int, plain: Bool = false) {
        guard let line = lineResult(index) else { return }
        copyAnswer(line.kind == .error ? (line.errorMessage ?? "") : plain ? line.plain : line.display)
    }

    /// Kept, so VoiceOver does not lose its place each time an answer changes.
    private var answerElements: [Int: AnswerElement] = [:]

    fileprivate func answerElement(forLine line: Int) -> AnswerElement {
        if let known = answerElements[line] { return known }
        let new = AnswerElement(textView: self, line: line)
        answerElements[line] = new
        return new
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        nonisolated(unsafe) var answer: AnswerElement?
        MainActor.assumeIsolated {
            guard let window, let line = answerLine(at: convert(window.convertPoint(fromScreen: point), from: nil)) else { return }
            answer = answerElement(forLine: line)
        }
        return answer ?? super.accessibilityHitTest(point)
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    private func updateHover(with event: NSEvent) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        let line = visibleRect.contains(point) ? answerLine(at: point) : nil
        if line != hoveredLine {
            hoveredLine = line
            needsDisplay = true
        }
        return line != nil
    }

    /// Pointing hand over an answer, arrow over the rest of the answers column. Returns false over
    /// the text, where NSTextView keeps its own I-beam.
    private func setColumnCursor(with event: NSEvent) -> Bool {
        if updateHover(with: event) {
            NSCursor.pointingHand.set()
            return true
        }
        if convert(event.locationInWindow, from: nil).x >= bounds.width - columnWidth {
            NSCursor.arrow.set()
            return true
        }
        return false
    }

    override func mouseMoved(with event: NSEvent) {
        if !setColumnCursor(with: event) { super.mouseMoved(with: event) }
    }

    override func cursorUpdate(with event: NSEvent) {
        if !setColumnCursor(with: event) { super.cursorUpdate(with: event) }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if hoveredLine != nil {
            hoveredLine = nil
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = answerLine(at: point), let line = lineResult(index) {
            // ⌘-click puts a reference to the answer where the caret is.
            if event.modifierFlags.contains(.command) {
                insertReference(toLine: index)
                return
            }
            let wantsPlain = event.modifierFlags.contains(.option) && !line.plain.isEmpty
            let text = line.kind == .error ? (line.errorMessage ?? "") : (wantsPlain ? line.plain : line.display)
            guard !text.isEmpty else { return }
            Clipboard.copy(text)
            onCopyAnswer?(text)
            return
        }
        super.mouseDown(with: event)
    }

    // MARK: References to other lines

    /// True when a reference to line `index` can go at the caret: the caret must be further down.
    func canInsertReference(toLine index: Int) -> Bool {
        guard let line = lineResult(index), line.kind == .value else { return false }
        return currentLineIndex > index
    }

    /// Writes a reference to line `index` at the caret: the variable the line sets, or "line 3".
    @discardableResult
    func insertReference(toLine index: Int) -> Bool {
        guard canInsertReference(toLine: index), let line = lineResult(index) else {
            NSSound.beep()
            return false
        }
        var reference = line.assignedVariable ?? "line \(index + 1)"
        let selection = selectedRange()
        let text = string as NSString
        func joins(_ character: unichar, _ open: String) -> Bool {
            guard let scalar = UnicodeScalar(character) else { return false }
            return CharacterSet.whitespacesAndNewlines.contains(scalar) || open.unicodeScalars.contains(scalar)
        }
        if selection.location > 0, !joins(text.character(at: selection.location - 1), "(") { reference = " " + reference }
        if NSMaxRange(selection) < text.length, !joins(text.character(at: NSMaxRange(selection)), ")") { reference += " " }
        insertText(reference, replacementRange: selection)
        window?.makeFirstResponder(self)
        return true
    }

    /// Right-clicking an answer offers to copy it or refer to it.
    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = answerLine(at: point), let line = lineResult(index) else { return super.menu(for: event) }
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.tag = index
            item.isEnabled = enabled
            menu.addItem(item)
        }
        if line.kind == .error {
            add("Copy Message", #selector(copyAnswerFromMenu(_:)))
            return menu
        }
        add("Copy Answer", #selector(copyAnswerFromMenu(_:)))
        if !line.plain.isEmpty, line.plain != line.display { add("Copy Number", #selector(copyNumberFromMenu(_:))) }
        menu.addItem(.separator())
        add("Insert Reference", #selector(insertReferenceFromMenu(_:)), enabled: canInsertReference(toLine: index))
        return menu
    }

    @objc private func copyAnswerFromMenu(_ sender: NSMenuItem) {
        copyAnswer(ofLine: sender.tag)
    }

    @objc private func copyNumberFromMenu(_ sender: NSMenuItem) {
        copyAnswer(ofLine: sender.tag, plain: true)
    }

    @objc private func insertReferenceFromMenu(_ sender: NSMenuItem) {
        insertReference(toLine: sender.tag)
    }

    private func copyAnswer(_ text: String) {
        guard !text.isEmpty else { return }
        Clipboard.copy(text)
        onCopyAnswer?(text)
    }

    /// The line numbers a line refers to ("line 3", "line3"): where the digits are and what they say.
    private static func referenceNumbers(in line: LineResult) -> [(range: NSRange, number: Int)] {
        let source = line.source as NSString
        var found: [(NSRange, Int)] = []
        for (i, span) in line.spans.enumerated() where span.kind == .keyword && NSMaxRange(span.range) <= source.length {
            let word = source.substring(with: span.range).lowercased()
            guard word.hasPrefix("line") else { continue }
            if word == "line" {
                guard i + 1 < line.spans.count, line.spans[i + 1].kind == .number,
                      NSMaxRange(line.spans[i + 1].range) <= source.length,
                      let number = Int(source.substring(with: line.spans[i + 1].range)) else { continue }
                found.append((line.spans[i + 1].range, number))
            } else if let number = Int(word.dropFirst(4)) {
                found.append((NSRange(location: span.range.location + 4, length: span.range.length - 4), number))
            }
        }
        return found
    }

    /// The lines a change is about to move: old lines from `fromLine` on shift by `delta`.
    private func lineShift(for affectedCharRange: NSRange, replacement: String?) -> (fromLine: Int, delta: Int, oldLineCount: Int)? {
        let length = (string as NSString).length
        guard !isRenumbering, let replacement, undoManager?.isUndoing != true, undoManager?.isRedoing != true,
              lines.count == lineRanges.count, let lastRange = lineRanges.last, NSMaxRange(lastRange) == length,
              NSMaxRange(affectedCharRange) <= length else { return nil }
        let first = lineIndex(forCharacter: affectedCharRange.location)
        let last = lineIndex(forCharacter: NSMaxRange(affectedCharRange))
        let added = replacement.utf16.reduce(0) { $0 + ($1 == 0x0A ? 1 : 0) }
        let delta = added - (last - first)
        guard delta != 0 else { return nil }
        // The line the change ends on keeps its number only when the change began inside it.
        let endsAtLineStart = NSMaxRange(affectedCharRange) == lineRanges[last].location
        let fromLine = endsAtLineStart || first != last ? last : last + 1
        // Nothing to do unless a later line names one of the lines that move.
        let moves = lines[min(max(fromLine, 0), lines.count)...].contains { line in
            Self.referenceNumbers(in: line).contains { $0.number - 1 >= fromLine }
        }
        return moves ? (fromLine, delta, lineRanges.count) : nil
    }

    /// Notes which lines a change is about to move, so references to them can follow.
    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        let shift = lineShift(for: affectedCharRange, replacement: replacementString)
        guard super.shouldChangeText(in: affectedCharRange, replacementString: replacementString) else {
            pendingShift = nil
            return false
        }
        pendingShift = shift
        return true
    }

    /// The renumbering happens in the same event as the change that moved the lines, so both are
    /// one undo step.
    override func didChangeText() {
        if let shift = pendingShift {
            pendingShift = nil
            renumberReferences(fromLine: shift.fromLine, by: shift.delta, oldLineCount: shift.oldLineCount)
        }
        super.didChangeText()
    }

    /// After lines were added or removed above them, rewrites "line 7" so it still names the same
    /// line. It is part of the same undo step as the change that moved the lines.
    private func renumberReferences(fromLine: Int, by delta: Int, oldLineCount: Int) {
        guard let storage = textStorage, lines.count == oldLineCount else { return }
        let text = storage.string as NSString
        let newRanges = Self.lineRanges(of: text)
        guard newRanges.count == oldLineCount + delta else { return }
        var ranges: [NSValue] = []
        var numbers: [String] = []
        // A reference sits below the line it names, so only lines after the change can hold one.
        for old in max(fromLine, 0)..<lines.count {
            let new = old + delta
            guard new >= 0, new < newRanges.count else { continue }
            for target in Self.referenceNumbers(in: lines[old]) where target.number - 1 >= fromLine && target.number + delta >= 1 {
                let range = NSRange(location: newRanges[new].location + target.range.location, length: target.range.length)
                guard NSMaxRange(range) <= NSMaxRange(newRanges[new]), text.substring(with: range) == String(target.number) else { continue }
                ranges.append(NSValue(range: range))
                numbers.append(String(target.number + delta))
            }
        }
        guard !ranges.isEmpty else { return }
        isRenumbering = true
        defer { isRenumbering = false }
        guard super.shouldChangeText(inRanges: ranges, replacementStrings: numbers) else { return }
        storage.beginEditing()
        for (range, number) in zip(ranges, numbers).reversed() {
            storage.replaceCharacters(in: range.rangeValue, with: number)
        }
        storage.endEditing()
    }

    // MARK: Editing helpers

    /// Pasted and dropped text is normalised to "\n" line breaks so lines stay in step with the engine.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { super.acceptableDragTypes + [.fileURL] }

    static func droppedFiles(on board: NSPasteboard) -> [URL] {
        board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        Self.droppedFiles(on: sender.draggingPasteboard).isEmpty ? super.draggingEntered(sender) : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        Self.droppedFiles(on: sender.draggingPasteboard).isEmpty ? super.draggingUpdated(sender) : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let files = Self.droppedFiles(on: sender.draggingPasteboard)
        guard !files.isEmpty else { return super.performDragOperation(sender) }
        return onDropFiles?(files) ?? false
    }

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if type == .string, let text = pboard.string(forType: .string) {
            insertText(NoteStore.normalise(text), replacementRange: selectedRange())
            return true
        }
        return super.readSelection(from: pboard, type: type)
    }

    override func completions(forPartialWordRange charRange: NSRange, indexOfSelectedItem index: UnsafeMutablePointer<Int>) -> [String]? {
        let text = string as NSString
        guard charRange.length > 0, NSMaxRange(charRange) <= text.length else { return [] }
        let prefix = text.substring(with: charRange).lowercased()
        var seen = Set<String>()
        let matches = (variableNames + Engine.completionWords).filter { word in
            let lower = word.lowercased()
            return lower.hasPrefix(prefix) && lower != prefix && seen.insert(lower).inserted
        }
        index.pointee = matches.isEmpty ? -1 : 0
        return matches
    }

    /// Wraps the selection in parentheses, or the current line's expression when nothing is selected.
    func surroundWithParentheses() {
        var range = selectedRange()
        if range.length == 0 { range = expressionRangeOfCurrentLine() }
        let inner = (string as NSString).substring(with: range)
        insertText("(\(inner))", replacementRange: range)
        setSelectedRange(range.length == 0 ? NSRange(location: range.location + 1, length: 0)
                                           : NSRange(location: range.location + 1, length: range.length))
    }

    /// The current line without a leading label, a trailing comment or surrounding spaces.
    private func expressionRangeOfCurrentLine() -> NSRange {
        let index = currentLineIndex
        guard index < lineRanges.count else { return selectedRange() }
        let content = lineRanges[index]
        var start = content.location
        var end = NSMaxRange(content)
        for span in lineResult(index)?.spans ?? [] {
            let range = NSRange(location: content.location + span.range.location, length: span.range.length)
            if span.kind == .label, range.location <= start + 1 { start = max(start, min(end, NSMaxRange(range))) }
            if span.kind == .comment { end = min(end, max(start, range.location)) }
        }
        let text = string as NSString
        let spaces = CharacterSet.whitespaces
        while start < end, let scalar = UnicodeScalar(text.character(at: start)), spaces.contains(scalar) { start += 1 }
        while end > start, let scalar = UnicodeScalar(text.character(at: end - 1)), spaces.contains(scalar) { end -= 1 }
        return NSRange(location: start, length: end - start)
    }
}

/// Keeps the text view exactly as wide as the visible area, so text wraps and never scrolls sideways.
@MainActor
final class EditorScrollView: NSScrollView {
    override func tile() {
        super.tile()
        guard let document = documentView else { return }
        let width = contentSize.width
        if abs(document.frame.width - width) > 0.5 {
            document.setFrameSize(NSSize(width: width, height: document.frame.height))
        }
    }

    override func accessibilityChildren() -> [Any]? {
        (super.accessibilityChildren() ?? []) + [(documentView as? EditorTextView)?.answerList].compactMap { $0 }
    }
}

/// The answers as VoiceOver sees them. AppKit declares these methods without an actor but calls them
/// on the main thread, hence `onMain`.
class AnswerAccessibility: NSAccessibilityElement {
    private weak var textView: EditorTextView?

    init(textView: EditorTextView, role: NSAccessibility.Role) {
        self.textView = textView
        super.init()
        setAccessibilityRole(role)
    }

    fileprivate func onMain<Result>(_ body: @MainActor (EditorTextView) -> Result) -> Result? {
        guard let textView else { return nil }
        nonisolated(unsafe) var result: Result?
        MainActor.assumeIsolated { result = body(textView) }
        return result
    }
}

/// The whole column.
final class AnswerList: AnswerAccessibility {
    @MainActor init(textView: EditorTextView) {
        super.init(textView: textView, role: .list)
        setAccessibilityLabel("Answers")
        setAccessibilityParent(textView.enclosingScrollView)
    }

    override func accessibilityFrame() -> NSRect { onMain { $0.answerFrame(forLine: nil) } ?? .zero }
    override func accessibilityChildren() -> [Any]? { onMain { view in view.linesWithAnswers.map { view.answerElement(forLine: $0) } } }
}

/// One answer: its line, then the answer. Pressing it copies the answer, as a click does.
final class AnswerElement: AnswerAccessibility {
    private let line: Int

    @MainActor init(textView: EditorTextView, line: Int) {
        self.line = line
        super.init(textView: textView, role: .button)
        setAccessibilityParent(textView.answerList)
        setAccessibilityHelp("Copies the answer")
        setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: "Copy Number") { [weak textView] in
                MainActor.assumeIsolated { textView?.copyAnswer(ofLine: line, plain: true) != nil }
            },
            NSAccessibilityCustomAction(name: "Insert Reference") { [weak textView] in
                MainActor.assumeIsolated { textView?.insertReference(toLine: line) ?? false }
            },
        ])
    }

    override func accessibilityFrame() -> NSRect { onMain { [line] in $0.answerFrame(forLine: line) } ?? .zero }

    override func accessibilityLabel() -> String? {
        onMain { [line] view in
            guard let answer = view.spokenAnswer(forLine: line), let source = view.lineResult(line)?.source else { return nil }
            return "\(source.trimmingCharacters(in: .whitespaces)). \(answer)"
        } ?? nil
    }

    override func accessibilityPerformPress() -> Bool { onMain { [line] in $0.copyAnswer(ofLine: line) } != nil }
}

/// Where "copy" goes. The self-test swaps in a private pasteboard so it never touches the user's.
@MainActor
enum Clipboard {
    static var pasteboard = NSPasteboard.general

    static func copy(_ text: String, html: String? = nil) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        if let html { pasteboard.setString(html, forType: .html) }
    }
}
