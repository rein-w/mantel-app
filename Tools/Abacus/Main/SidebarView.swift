import AppKit
import FamilyKit

/// The notes list: a search field over a table of title / preview / date rows.
@MainActor
final class SidebarView: NSVisualEffectView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    var onSelect: ((URL) -> Void)?
    var onDuplicate: ((URL) -> Void)?
    var onReveal: ((URL) -> Void)?
    var onDelete: ((URL) -> Void)?
    /// Return in the list, or Esc in an empty search field: back to the page.
    var onDone: (() -> Void)?

    private let searchField = NSSearchField()
    private let scrollView = NSScrollView()
    private let tableView = NotesTable()
    private let edge = NSBox()
    private let emptyLabel = NSTextField(labelWithString: "")

    private var allNotes: [Note] = []
    private var shownNotes: [Note] = []
    private var selectedName: String?
    private var updating = false

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .sidebar
        edge.boxType = .separator
        addSubview(edge)

        searchField.placeholderString = "Search"
        searchField.sendsSearchStringImmediately = true
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchChanged)
        searchField.setAccessibilityLabel("Search notes")
        addSubview(searchField)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("note"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .inset
        tableView.rowHeight = 44
        tableView.intercellSpacing = .zero
        tableView.backgroundColor = .clear
        tableView.allowsEmptySelection = true
        tableView.allowsMultipleSelection = false
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self
        tableView.setAccessibilityLabel("Notes")
        tableView.onDelete = { [weak self] in self?.deleteClicked() }
        tableView.onReturn = { [weak self] in self?.onDone?() }

        let menu = NSMenu()
        menu.addItem(withTitle: "Duplicate", action: #selector(duplicateClicked), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Reveal in Finder", action: #selector(revealClicked), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Delete Note", action: #selector(deleteClicked), keyEquivalent: "").target = self
        tableView.menu = menu

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        addSubview(scrollView)

        emptyLabel.font = .systemFont(ofSize: 13)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.lineBreakMode = .byTruncatingTail
        emptyLabel.isHidden = true
        addSubview(emptyLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("SidebarView is created in code")
    }

    override func layout() {
        super.layout()
        // The traffic lights sit over the top of the sidebar; start below them.
        edge.frame = NSRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height)
        searchField.frame = NSRect(x: Space.m, y: TopBarView.height + Space.xs, width: max(0, bounds.width - 2 * Space.m), height: 24)
        let listTop = searchField.frame.maxY + Space.s
        scrollView.frame = NSRect(x: 0, y: listTop, width: max(0, bounds.width - 1), height: max(0, bounds.height - listTop))
        emptyLabel.frame = NSRect(x: Space.m, y: listTop + Space.l, width: max(0, bounds.width - 2 * Space.m), height: 17)
        tableView.sizeLastColumnToFit()
    }

    // MARK: Data

    /// Shows `notes` (already sorted) and marks `selected` without reporting a selection change.
    func update(notes: [Note], selected: URL?) {
        allNotes = notes
        selectedName = selected?.lastPathComponent
        applyFilter()
    }

    private func applyFilter() {
        let query = NoteStore.fold(searchField.stringValue.trimmingCharacters(in: .whitespaces))
        shownNotes = query.isEmpty ? allNotes
            : allNotes.filter { NoteStore.fold($0.title).contains(query) || $0.searchText.contains(query) }
        updating = true
        tableView.reloadData()
        if let row = shownNotes.firstIndex(where: { $0.url.lastPathComponent == selectedName }) {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else {
            tableView.deselectAll(nil)
        }
        updating = false
        emptyLabel.isHidden = !shownNotes.isEmpty
        emptyLabel.stringValue = allNotes.isEmpty ? "No notes yet" : "No results for “\(searchField.stringValue)”"
    }

    @objc private func searchChanged() {
        applyFilter()
    }

    func controlTextDidChange(_ obj: Notification) {
        applyFilter()
    }

    /// Esc clears the search first (the field does that itself), then leaves it.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)), searchField.stringValue.isEmpty else { return false }
        onDone?()
        return true
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int {
        shownNotes.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < shownNotes.count else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("NoteCell")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: nil) as? NoteCellView) ?? NoteCellView()
        cell.identifier = identifier
        cell.configure(with: shownNotes[row])
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { NoteRowView() }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !updating else { return }
        let row = tableView.selectedRow
        guard row >= 0, row < shownNotes.count else { return }
        selectedName = shownNotes[row].url.lastPathComponent
        onSelect?(shownNotes[row].url)
    }

    private var clickedURL: URL? {
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        return row >= 0 && row < shownNotes.count ? shownNotes[row].url : nil
    }

    @objc private func duplicateClicked() { if let url = clickedURL { onDuplicate?(url) } }
    @objc private func revealClicked() { if let url = clickedURL { onReveal?(url) } }
    @objc private func deleteClicked() { if let url = clickedURL { onDelete?(url) } }
}

/// Delete removes the selected note and Return goes to its page.
@MainActor
private final class NotesTable: NSTableView {
    var onDelete: (() -> Void)?
    var onReturn: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
        switch event.specialKey {
        case .delete? where plain, .deleteForward? where plain: onDelete?()
        case .carriageReturn? where plain, .enter? where plain: onReturn?()
        default: super.keyDown(with: event)
        }
    }
}

/// The Mac's own highlight colours, drawn plainly: orange while the list has the keyboard, otherwise grey.
@MainActor
private final class NoteRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        (isEmphasized ? NSColor.selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: Space.s, dy: 0), xRadius: Corner.small, yRadius: Corner.small).fill()
    }
}

@MainActor
private final class NoteCellView: NSTableCellView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let previewLabel = NSTextField(labelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        previewLabel.font = .systemFont(ofSize: 11)
        previewLabel.textColor = .secondaryLabelColor
        previewLabel.lineBreakMode = .byTruncatingTail
        dateLabel.font = .systemFont(ofSize: 11)
        dateLabel.textColor = .secondaryLabelColor
        for label in [titleLabel, previewLabel, dateLabel] {
            label.maximumNumberOfLines = 1
            label.allowsDefaultTighteningForTruncation = false
            addSubview(label)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("NoteCellView is created in code")
    }

    func configure(with note: Note) {
        titleLabel.stringValue = note.title
        toolTip = note.title
        // The editor draws a lone * as ×; the list does the same so the two agree.
        previewLabel.stringValue = note.preview.isEmpty ? "No more text" : note.preview.replacingOccurrences(of: " * ", with: " × ")
        dateLabel.stringValue = RelativeDate.string(for: note.modified)
        setAccessibilityLabel("\(note.title), \(dateLabel.stringValue)")
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let inset = Space.xs
        let width = max(0, bounds.width - inset * 2)
        // Title on its own row; under it the date, then as much of the preview as fits.
        let dateWidth = min(width * 0.6, ceil(dateLabel.intrinsicContentSize.width) + 4)
        titleLabel.frame = NSRect(x: inset, y: 5, width: width, height: 17)
        dateLabel.frame = NSRect(x: inset, y: 23, width: dateWidth, height: 15)
        previewLabel.frame = NSRect(x: inset + dateWidth + Space.xs, y: 23, width: max(0, width - dateWidth - Space.xs), height: 15)
    }
}

/// "Just now", "12 min ago", "Yesterday", "3 Dec".
enum RelativeDate {
    static func string(for date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "Just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if calendar.isDate(date, inSameDayAs: now) { return "\(Int(seconds / 3600)) hr ago" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let formatter = DateFormatter()
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            formatter.setLocalizedDateFormatFromTemplate("d MMM")
        } else {
            formatter.setLocalizedDateFormatFromTemplate("d MMM yyyy")
        }
        return formatter.string(from: date)
    }
}
