import AppKit
import UniformTypeIdentifiers
import AbacusEngine
import AbacusData
import AbacusSupport
import Accessibility
import FamilyKit
import SwiftUI

/// The one window: owns the editor, the notes list and the current note, and everything the
/// File / Edit / View menus do to them.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate, NSTextViewDelegate, NSMenuItemValidation {
    let window: NSWindow
    let textView: EditorTextView

    private let settings: AppSettings
    private let store: NoteStore
    private let persistent: Bool
    private let root: RootView
    private let topBar = TopBarView()
    private let footer = FooterView()
    private let sidebar = SidebarView()
    private let scrollView: NSScrollView

    private var currentURL: URL?
    private var dirty = false
    /// A run-loop timer, not a task: it waits while a menu is open or the mouse is held down, so a
    /// save cannot reorder the notes list under its own right-click menu.
    private var saveTimer: Timer?
    /// How long to wait before trying again after a save has failed.
    var retryPause: TimeInterval = 5
    /// Typing without a pause is saved this often.
    var longestWait: TimeInterval = 5
    /// Asks whether text that can't be saved may be lost. It is given a way to try again meanwhile.
    lazy var askToLose: (_ trySaving: @escaping () -> Bool) -> Bool = { [weak self] trySaving in
        guard let self else { return true }
        return UnsavedQuestion(title: currentTitle, reason: saveProblem ?? "", trySaving: trySaving).ask()
    }
    private(set) var result: DocumentResult?
    private var lines: [LineResult] = []
    /// Snapshot mode can dress the stub engine's lines up to exercise every drawing path.
    var lineDecorator: (([LineResult]) -> [LineResult])?
    private var exportAccessory: ExportAccessory?
    /// What the notice under the page says, while there is one.
    private(set) var noticeText: String?
    /// The line whose answer VoiceOver was last told.
    private var spokenLine: Int?

    /// Opens Settings (wired by the app delegate).
    var onOpenSettings: (() -> Void)?

    init(settings: AppSettings, store: NoteStore, persistent: Bool = true) {
        self.settings = settings
        self.store = store
        self.persistent = persistent

        let editor = EditorTextView.makeInScrollView()
        scrollView = editor.scrollView
        textView = editor.textView
        root = RootView(sidebar: sidebar, topBar: topBar, editor: scrollView, footer: footer)

        let size = NSSize(width: 680, height: 440)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        super.init()

        window.title = "Abacus"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.contentMinSize = NSSize(width: 420, height: 240)
        window.contentView = root
        window.delegate = self
        window.setContentSize(size)
        if persistent {
            if !window.setFrameUsingName("AbacusMainWindow") { window.center() }
            window.setFrameAutosaveName("AbacusMainWindow")
        }
        window.level = settings.alwaysOnTop ? .floating : .normal
        window.appearance = settings.theme.appearance

        textView.delegate = self
        textView.fontSize = CGFloat(settings.fontSize)
        textView.onDropFiles = { [weak self] urls in self?.importFiles(urls) ?? false }
        textView.onCopyAnswer = { [weak self] text in self?.confirm("Copied \(text)") }

        topBar.newButton.target = self
        topBar.newButton.action = #selector(newNote(_:))
        topBar.sidebarButton.target = self
        topBar.sidebarButton.action = #selector(toggleSidebar(_:))

        footer.settingsButton.target = self
        footer.settingsButton.action = #selector(openSettings(_:))
        footer.exportButton.target = self
        footer.exportButton.action = #selector(showExportMenu(_:))
        footer.statButton.target = self
        footer.statButton.action = #selector(copyStatistic(_:))
        footer.statButton.menu = makeStatMenu()
        footer.statMenuButton.target = self
        footer.statMenuButton.action = #selector(showStatMenu(_:))

        sidebar.onSelect = { [weak self] url in self?.open(url) }
        sidebar.onDuplicate = { [weak self] url in self?.duplicate(url) }
        sidebar.onReveal = { url in NSWorkspace.shared.activateFileViewerSelecting([url]) }
        sidebar.onDelete = { [weak self] url in self?.delete(url) }
        sidebar.onDone = { [weak self] in _ = self?.window.makeFirstResponder(self?.textView) }

        applySidebarVisibility()
        settings.observe { [weak self] key in self?.settingChanged(key) }
    }

    // MARK: Start-up

    /// Opens the last note, or the first one, creating the welcome note in an empty folder.
    func openInitialNote() {
        let welcome = store.createWelcomeIfEmpty()
        let remembered = settings.lastNote.map { store.folder.appendingPathComponent($0) }
        if let remembered, store.note(for: remembered) != nil {
            open(remembered)
        } else if let first = welcome ?? store.notes.first?.url {
            open(first)
        } else if let created = store.create(text: "") {
            open(created)
        } else {
            // The folder is not writable: still give the user a working scratch pad.
            show(text: "")
            refreshSidebar()
        }
    }

    /// Open, or in the Dock.
    var isOpen: Bool { window.isVisible || window.isMiniaturized }

    func showWindow() {
        guard persistent else { return } // snapshot and self-test runs stay off screen
        // Nobody looked at the folder while the window was closed.
        if !isOpen { refreshFromDisk() }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
    }

    // MARK: Notes

    var currentTitle: String { NoteStore.title(for: textView.string) }

    var hasText: Bool { !textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The newest notes, for the menu bar menu.
    func recentNotes(limit: Int) -> [(title: String, url: URL, isOpen: Bool)] {
        saveNow()
        return store.notes.prefix(limit).map { ($0.title, $0.url, $0.url.lastPathComponent == currentURL?.lastPathComponent) }
    }

    func openNote(_ url: URL) { open(url) }

    /// The file behind the editor, if any.
    var currentNoteURL: URL? { currentURL }
    /// The footer statistic as text, e.g. "Total: 12"; nil when there is nothing to total.
    var statisticText: String? { footer.statText }

    func open(_ url: URL) {
        if let currentURL, currentURL.lastPathComponent == url.lastPathComponent { return }
        guard saveNow() else { return refreshSidebar() }
        guard let text = store.read(url) else {
            store.reload()
            refreshSidebar()
            return
        }
        currentURL = url
        settings.lastNote = url.lastPathComponent
        show(text: text)
        refreshSidebar()
    }

    /// Puts `text` in the editor as the current note's content (not an edit).
    private func show(text: String) {
        saveTimer?.invalidate()
        saveTimer = nil
        dirty = false
        saveProblem = nil
        typingSince = nil
        fileText = text
        textView.load(text) // clears the undo list
        registerUndoDelete()
        if !noticeStays { hideNotice() }
        // Short notes open ready to continue at the end; long ones open at the top.
        let length = (text as NSString).length
        textView.setSelectedRange(NSRange(location: length <= 1500 ? length : 0, length: 0))
        evaluate()
        textView.scroll(.zero)
    }

    /// Used by snapshot mode: show text that belongs to no file.
    func showDetached(text: String) {
        currentURL = nil
        show(text: NoteStore.normalise(text))
        refreshSidebar()
    }

    private func refreshSidebar() {
        sidebar.update(notes: store.notes, selected: currentURL)
    }

    /// When the first edit since the last try to save was made.
    private var typingSince: Date?
    /// What the note's file held when it was last read or written.
    private var fileText: String? = ""
    /// How often a note was found changed elsewhere.
    private var conflicts = 0

    private func scheduleSave() {
        let since = typingSince ?? .now
        typingSince = since
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(timeInterval: max(0, min(0.5, longestWait + since.timeIntervalSinceNow)), target: self, selector: #selector(saveTimerFired), userInfo: nil, repeats: false)
    }

    @objc private func saveTimerFired() {
        saveNow()
    }

    /// Writes pending edits (called 0.5 s after typing stops, every few seconds while it doesn't, and on switching notes, deactivating and quitting).
    /// False if that failed. The text then exists only in the editor, so nothing may replace it there.
    @discardableResult
    func saveNow() -> Bool {
        saveTimer?.invalidate()
        saveTimer = nil
        typingSince = nil
        guard dirty else { return true }
        let text = textView.string
        // Another app, or another Mac that shares the folder, wrote something else meanwhile. That stays, and this becomes a note of its own.
        let asRead = NoteStore.decode(Data(text.utf8)).map(NoteStore.normalise), old = currentURL
        let isTaken = old.map { store.contains($0) && ![fileText, asRead].contains(store.read($0)) } ?? false
        do {
            currentURL = try currentURL.flatMap { isTaken ? nil : try store.save(text: text, to: $0) } ?? store.add(text: text)
        } catch {
            saveProblem = error.localizedDescription
            saveTimer = Timer.scheduledTimer(timeInterval: retryPause, target: self, selector: #selector(saveTimerFired), userInfo: nil, repeats: false)
            if noticeText != Self.notSaved { showNotice(Self.notSaved, detail: "\(error.localizedDescription) Abacus keeps trying.", kind: .failure, canRetry: true) }
            return false
        }
        dirty = false
        saveProblem = nil
        fileText = asRead
        if noticeText == Self.notSaved { hideNotice() }
        if isTaken {
            conflicts += 1
            // By place, as the list shows the same title for both.
            showNotice("“\(currentTitle)” was also changed elsewhere", detail: "Both versions are in the list now, with yours at the top.", kind: .info, stays: true)
        }
        settings.lastNote = currentURL?.lastPathComponent
        refreshSidebar()
        return true
    }

    /// Why the last save failed.
    private var saveProblem: String? {
        didSet { if (saveProblem == nil) != (oldValue == nil) { onSaveProblem(saveProblem != nil) } }
    }
    /// Told when saving stops working, and when it works again. The window may be closed by then.
    var onSaveProblem: (Bool) -> Void = { _ in }
    private static let notSaved = "Couldn’t save this note"

    /// Saves, before the window goes for good. If that fails, asks whether the text may be lost.
    func mayClose() -> Bool {
        saveNow() || askToLose { [weak self] in self?.saveNow() ?? true }
    }

    /// Lets go of text that couldn't be saved, for a window that is never shown again. A later try could write it over something newer.
    func discard() {
        saveTimer?.invalidate()
        saveTimer = nil
        dirty = false
        saveProblem = nil
    }

    /// Called when the app becomes active: other apps may have changed the folder.
    func refreshFromDisk() {
        guard saveNow() else { return }
        store.reload()
        if let url = currentURL {
            if !store.contains(url) {
                currentURL = nil
                if let first = store.notes.first?.url {
                    open(first)
                } else if let created = store.create(text: "") {
                    open(created)
                }
                return
            } else if let text = store.read(url), text != textView.string {
                show(text: text)
            }
        }
        refreshSidebar()
    }

    @objc func newNote(_ sender: Any?) {
        showWindow()
        if currentURL != nil, textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return // already on an empty note
        }
        guard saveNow() else { return }
        guard let url = store.create(text: "") else {
            NSSound.beep()
            return
        }
        open(url)
        window.makeFirstResponder(textView)
    }

    private func duplicate(_ url: URL) {
        let isCurrent = url.lastPathComponent == currentURL?.lastPathComponent
        guard saveNow() else { return }
        let source = isCurrent ? (currentURL ?? url) : url
        if let copy = store.duplicate(source) { open(copy) }
    }

    @objc func deleteNote(_ sender: Any?) {
        if currentURL == nil { saveNow() }
        if let url = currentURL { delete(url) }
    }

    /// Notes in the Bin that Undo can bring back, latest last.
    private var deletedNotes: [DeletedNote] = []

    /// Straight to the Bin, with Undo. The next note in the list opens.
    func delete(_ url: URL) {
        let isCurrent = url.lastPathComponent == currentURL?.lastPathComponent, before = conflicts
        saveNow()
        // The open note is in two versions now, so which one should go is asked again.
        guard !isCurrent || conflicts == before else { return }
        let target = isCurrent ? (currentURL ?? url) : url
        let title = store.note(for: target)?.title ?? NoteStore.untitled
        // The file is what goes to the Bin, so it has to hold everything on the page.
        if isCurrent, store.read(target) != textView.string {
            showNotice("Couldn’t delete “\(title)”", detail: "Its latest text isn’t in its file yet, so it would be lost.", kind: .failure)
            return
        }
        let index = store.notes.firstIndex { $0.url.lastPathComponent == target.lastPathComponent } ?? 0
        do {
            deletedNotes.append(try store.delete(target))
        } catch {
            showNotice("Couldn’t delete “\(title)”", detail: error.localizedDescription, kind: .failure)
            return
        }
        if isCurrent {
            saveTimer?.invalidate()
            dirty = false
            saveProblem = nil
            currentURL = nil
            if !store.notes.isEmpty {
                open(store.notes[min(index, store.notes.count - 1)].url)
            } else if let created = store.create(text: "") {
                open(created)
            } else {
                show(text: "")
                refreshSidebar()
            }
        } else {
            refreshSidebar()
            registerUndoDelete()
        }
        if conflicts == before { showNotice("Moved “\(title)” to the Bin", kind: .info, canUndo: true) }
    }

    private func registerUndoDelete() {
        guard !deletedNotes.isEmpty, let undo = textView.undoManager else { return }
        undo.registerUndo(withTarget: self) { controller in
            // Opening a note clears the undo list, which can't happen in the middle of an undo.
            MainActor.assumeIsolated { _ = Task { controller.restoreLastDeleted() } }
        }
        undo.setActionName("Delete Note")
    }

    func restoreLastDeleted() {
        guard !deletedNotes.isEmpty else { return }
        guard saveNow() else { return registerUndoDelete() }
        let note = deletedNotes.removeLast()
        if !noticeStays { hideNotice() }
        do {
            open(try store.restore(note))
        } catch {
            deletedNotes.append(note)
            registerUndoDelete()
            showNotice("Couldn’t bring the note back", detail: error.localizedDescription, kind: .failure, canUndo: true)
        }
    }

    // MARK: Notices

    /// A line between the page and the footer. It stays until it's closed, or until you type or open another note, unless it `stays`.
    private func showNotice(_ title: String, detail: String? = nil, kind: MessageKind, canUndo: Bool = false, canRetry: Bool = false, stays: Bool = false) {
        noticeText = title
        noticeStays = stays
        root.setNotice(NoticeBar(title, detail: detail, kind: kind, actions: {
            if canUndo { Button("Undo") { [weak self] in self?.restoreLastDeleted() }.help("Undo ⌘Z") }
            if canRetry { Button("Try Again") { [weak self] in _ = self?.saveNow() } }
        }, onClose: canRetry ? nil : { [weak self] in self?.hideNotice() }))
        AccessibilityNotification.Announcement(title).post()
    }

    private var noticeStays = false

    private func hideNotice() {
        guard noticeText != nil else { return }
        noticeText = nil
        noticeStays = false
        root.setNotice(nil as EmptyView?)
    }

    @objc func showSyntaxGuide(_ sender: Any?) {
        showWindow()
        guard saveNow() else { return }
        if let url = store.guideURL() {
            open(url)
        } else {
            NSSound.beep()
        }
    }

    // MARK: Evaluation

    func evaluate() {
        let evaluated = Engine.evaluate(textView.string, settings: settings.engineSettings)
        result = evaluated
        lines = lineDecorator?(evaluated.lines) ?? evaluated.lines
        textView.apply(lines: lines, variableNames: evaluated.variableNames)
        let title = currentTitle
        if topBar.titleLabel.stringValue != title { topBar.titleLabel.stringValue = title }
        if window.title != title { window.title = title }
        updateStatistic()
    }

    func textDidChange(_ notification: Notification) {
        dirty = true
        // That one goes when the text is saved.
        if noticeText != Self.notSaved, !noticeStays { hideNotice() }
        scheduleSave()
        evaluate()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        updateStatistic()
        speakAnswer()
    }

    /// VoiceOver reads the line the caret moves to, then its answer.
    private func speakAnswer() {
        let line = textView.currentLineIndex
        guard line != spokenLine else { return }
        spokenLine = line
        guard NSWorkspace.shared.isVoiceOverEnabled, let answer = textView.spokenAnswer(forLine: line) else { return }
        var words = AttributedString(answer)
        words.accessibilitySpeechAnnouncementPriority = .low
        AccessibilityNotification.Announcement(words).post()
    }

    /// Once a minute: answers such as "now" move on, and so do the list's relative dates.
    func minuteTick() {
        evaluate()
        refreshSidebar()
    }

    /// The chosen statistic over some lines (nil = the whole note). Empty when nothing can be totalled.
    private func statisticValue(forLines lines: IndexSet?) -> String {
        guard let stats = result?.stats(forLines: lines) else { return "" }
        switch settings.statKind {
        case .total: return stats.sum
        case .average: return stats.average
        case .count: return stats.count > 0 ? String(stats.count) : ""
        case .minimum: return stats.min
        case .maximum: return stats.max
        }
    }

    private func updateStatistic() {
        let selected = textView.selectedLineIndexes
        let useSelection = textView.selectedRange().length > 0 && selected.count >= 2
        let title = settings.statKind.title
        footer.setStat(label: useSelection ? "Selected \(title.lowercased())" : title,
                       value: statisticValue(forLines: useSelection ? selected : nil))
    }

    @objc private func copyStatistic(_ sender: Any?) {
        let value = footer.statValueText
        guard !value.isEmpty else { return }
        Clipboard.copy(value)
        confirm("Copied \(value)")
    }

    private func makeStatMenu() -> NSMenu {
        let menu = NSMenu()
        for kind in StatKind.allCases {
            let item = menu.addItem(withTitle: kind.title, action: #selector(chooseStatistic(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = kind.rawValue
        }
        return menu
    }

    @objc private func showStatMenu(_ sender: NSView) {
        let menu = makeStatMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }

    @objc private func chooseStatistic(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let kind = StatKind(rawValue: raw) { settings.statKind = kind }
    }

    // MARK: Clipboard and editing commands

    /// Says what was copied: in the footer, or in a pill when the window isn't open.
    private func confirm(_ message: String, _ kind: MessageKind = .success) {
        if window.isVisible || !persistent { footer.flash(message, kind) } else { Pill.shared.show(message, kind) }
    }

    private var exportLines: [ExportLine] {
        lines.map { line in
            ExportLine(source: line.source, result: line.kind == .value ? line.display : "",
                       plainResult: line.kind == .value ? line.plain : "",
                       isHeader: line.kind == .header, isComment: line.kind == .comment)
        }
    }

    /// Exports always carry the whole note's statistic, whatever happens to be selected.
    private var exportOptions: ExportOptions {
        let value = statisticValue(forLines: nil)
        return ExportOptions(title: currentTitle, totalLine: value.isEmpty ? nil : "\(settings.statKind.title): \(value)")
    }

    @objc func copyAnswer(_ sender: Any?) {
        guard let line = textView.lineResult(textView.currentLineIndex), line.kind == .value, !line.display.isEmpty else {
            NSSound.beep()
            return
        }
        Clipboard.copy(line.display)
        confirm("Copied \(line.display)")
    }

    @objc func copyLineWithAnswer(_ sender: Any?) {
        guard let line = textView.lineResult(textView.currentLineIndex) else {
            NSSound.beep()
            return
        }
        let export = ExportLine(source: line.source, result: line.kind == .value ? line.display : "")
        Clipboard.copy(Exporter.clipboardText(for: [export]))
        confirm("Copied line")
    }

    @objc func copyAll(_ sender: Any?) {
        Clipboard.copy(Exporter.clipboardText(for: exportLines))
        confirm("Copied note")
    }

    /// One of the choices under "Copy to Clipboard"; the menu item carries which.
    @objc func copyNote(_ sender: Any?) {
        let chosen = (sender as? NSMenuItem)?.representedObject as? String
        copyNote(style: chosen.flatMap(NoteCopyStyle.init(rawValue:)) ?? .withAnswers)
    }

    func copyNote(style: NoteCopyStyle) {
        let copy = Exporter.copy(exportLines, style: style)
        guard !copy.text.isEmpty else {
            NSSound.beep()
            confirm("Nothing to copy", .warning)
            return
        }
        Clipboard.copy(copy.text, html: copy.html)
        confirm("Copied \(style.displayName.lowercased())")
    }

    @objc func surroundWithParentheses(_ sender: Any?) {
        window.makeFirstResponder(textView)
        textView.surroundWithParentheses()
    }

    // MARK: Import, export, print

    @objc func importNotes(_ sender: Any?) {
        showWindow()
        let panel = NSOpenPanel()
        panel.title = "Import Notes"
        panel.message = "Choose text files (.txt, .md or any plain text). Each becomes a new note."
        panel.prompt = "Import"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK else { return }
            self.importFiles(panel.urls)
        }
    }

    /// Makes a note of each text file and opens the last one. A file that is already one of the
    /// notes is opened as it is.
    @discardableResult func importFiles(_ urls: [URL]) -> Bool {
        guard saveNow() else { return false }
        let folder = store.folder.standardizedFileURL.path
        let own = urls.filter { $0.standardizedFileURL.deletingLastPathComponent().path == folder }
        let outcome = store.importFiles(urls.filter { !own.contains($0) })
        if let last = outcome.imported.last ?? own.last {
            open(last)
        } else {
            refreshSidebar()
        }
        if outcome.skipped > 0 {
            showNotice(outcome.skipped == 1 ? "Couldn’t import one file" : "Couldn’t import \(outcome.skipped) files",
                       detail: "Only plain text files up to 5 MB can be imported.", kind: .warning)
        }
        return outcome.skipped == 0
    }

    @objc func exportNote(_ sender: Any?) {
        let chosen = (sender as? NSMenuItem)?.representedObject as? String
        export(format: chosen.flatMap(ExportFormat.init(rawValue:)) ?? settings.exportFormat)
    }

    private func export(format: ExportFormat) {
        showWindow()
        let lines = exportLines
        let options = exportOptions
        let panel = NSSavePanel()
        panel.title = "Export Note"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = NoteStore.fileName(forTitle: options.title)
        let accessory = ExportAccessory(panel: panel, format: format)
        exportAccessory = accessory
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            self.exportAccessory = nil
            guard response == .OK, let url = panel.url else { return }
            self.settings.exportFormat = accessory.format
            do {
                try Exporter.write(lines, format: accessory.format, options: options, to: url)
            } catch {
                self.showNotice("Couldn’t export the note", detail: error.localizedDescription, kind: .failure)
            }
        }
    }

    @objc func printNote(_ sender: Any?) {
        showWindow()
        Exporter.print(exportLines, options: exportOptions, window: window)
    }

    @objc private func showExportMenu(_ sender: NSView) {
        let menu = NSMenu()
        for format in ExportFormat.allCases {
            let item = menu.addItem(withTitle: "Export as \(format.displayName)…", action: #selector(exportNote(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = format.rawValue
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Copy All", action: #selector(copyAll(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Print…", action: #selector(printNote(_:)), keyEquivalent: "").target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -6), in: sender)
    }

    // MARK: View commands

    @objc private func openSettings(_ sender: Any?) {
        onOpenSettings?()
    }

    @objc func toggleSidebar(_ sender: Any?) {
        settings.sidebarVisible.toggle()
    }

    private func applySidebarVisibility() {
        let visible = settings.sidebarVisible
        root.sidebarVisible = visible
        topBar.sidebarButton.setLabel(visible ? "Hide Sidebar" : "Show Sidebar", shortcut: "⌃⌘S")
        if visible { refreshSidebar() }
    }

    @objc func toggleAlwaysOnTop(_ sender: Any?) {
        settings.alwaysOnTop.toggle()
    }

    @objc func biggerText(_ sender: Any?) {
        settings.fontSize = min(AppSettings.fontSizeRange.upperBound, settings.fontSize + 1)
    }

    @objc func smallerText(_ sender: Any?) {
        settings.fontSize = max(AppSettings.fontSizeRange.lowerBound, settings.fontSize - 1)
    }

    private func settingChanged(_ key: AppSettings.Key) {
        switch key {
        case .theme:
            window.appearance = settings.theme.appearance
        case .fontSize:
            textView.fontSize = CGFloat(settings.fontSize)
        case .precision, .dollarCurrency, .globals:
            evaluate()
        case .alwaysOnTop:
            window.level = settings.alwaysOnTop ? .floating : .normal
        case .sidebarVisible:
            applySidebarVisibility()
        case .statKind:
            updateStatistic()
        case .notesFolder:
            let folder = settings.notesFolderPath.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? NoteStore.defaultFolder
            let old = store.folder.standardizedFileURL.path
            guard folder.standardizedFileURL.path != old else { return }
            guard saveNow() else {
                // Back to the folder the note belongs to, until it is saved.
                settings.notesFolderPath = old == NoteStore.defaultFolder.standardizedFileURL.path ? nil : old
                return
            }
            currentURL = nil
            deletedNotes = []
            store.setFolder(folder)
            openInitialNote()
        case .showInMenuBar, .showDockIcon, .hotKey, .quickHotKey, .lastNote, .exportFormat:
            break
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleSidebar(_:)):
            menuItem.title = settings.sidebarVisible ? "Hide Sidebar" : "Show Sidebar"
        case #selector(toggleAlwaysOnTop(_:)):
            menuItem.state = settings.alwaysOnTop ? .on : .off
        case #selector(biggerText(_:)):
            return settings.fontSize < AppSettings.fontSizeRange.upperBound
        case #selector(smallerText(_:)):
            return settings.fontSize > AppSettings.fontSizeRange.lowerBound
        case #selector(chooseStatistic(_:)):
            menuItem.state = (menuItem.representedObject as? String) == settings.statKind.rawValue ? .on : .off
        case #selector(deleteNote(_:)):
            return currentURL != nil && window.isVisible
        case #selector(copyAnswer(_:)):
            let line = textView.lineResult(textView.currentLineIndex)
            return line?.kind == .value && !(line?.display.isEmpty ?? true)
        case #selector(surroundWithParentheses(_:)), #selector(copyLineWithAnswer(_:)), #selector(copyAll(_:)), #selector(copyNote(_:)),
             #selector(exportNote(_:)), #selector(printNote(_:)):
            return window.isVisible
        default:
            break
        }
        return true
    }

    // MARK: Window

    func windowWillClose(_ notification: Notification) {
        saveNow()
    }
}

/// “The note isn't saved. Close anyway?” It keeps trying to save while it is open, and closes by itself once that works.
/// After a minute without an answer the text stays, so a logout is called off rather than held up.
@MainActor
final class UnsavedQuestion: NSObject {
    /// Moves the alert's window. For tests.
    var place: (NSWindow) -> Void = { _ in }
    private let alert = NSAlert()
    private let trySaving: () -> Bool
    private var secondsLeft: Int, isSaved = false

    init(title: String, reason: String, limit: Int = 60, trySaving: @escaping () -> Bool) {
        self.trySaving = trySaving
        secondsLeft = limit
        super.init()
        alert.alertStyle = .critical
        alert.messageText = "“\(title)” isn’t saved"
        alert.informativeText = "\(reason) If Abacus closes now, your latest text is lost.\n\nAbacus keeps trying while this is open."
        alert.addButton(withTitle: "Keep Open")
        let lose = alert.addButton(withTitle: "Close Without Saving")
        lose.hasDestructiveAction = true
    }

    /// True if nothing would be lost, or the person doesn't mind.
    func ask() -> Bool {
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate() }
        alert.layout()
        place(alert.window)
        NSApp.activate()
        let answer = alert.runModal()
        return isSaved || answer == .alertSecondButtonReturn
    }

    @objc private func tick() {
        isSaved = trySaving()
        secondsLeft -= 1
        if isSaved || secondsLeft <= 0 { NSApp.abortModal() }
    }
}

/// The format pop-up under the save panel. Changing it changes the file extension.
@MainActor
private final class ExportAccessory: NSObject {
    private(set) var format: ExportFormat
    private weak var panel: NSSavePanel?
    private let popUp = NSPopUpButton(frame: .zero, pullsDown: false)

    init(panel: NSSavePanel, format: ExportFormat) {
        self.panel = panel
        self.format = format
        super.init()

        for candidate in ExportFormat.allCases {
            popUp.addItem(withTitle: candidate.displayName)
            popUp.lastItem?.representedObject = candidate.rawValue
        }
        popUp.selectItem(at: ExportFormat.allCases.firstIndex(of: format) ?? 0)
        popUp.target = self
        popUp.action = #selector(formatChanged)
        popUp.setAccessibilityLabel("Format")
        popUp.sizeToFit()

        let label = NSTextField(labelWithString: "Format:")
        label.alignment = .right
        label.sizeToFit()
        let width = label.frame.width + popUp.frame.width + 48
        let view = NSView(frame: NSRect(x: 0, y: 0, width: max(320, width), height: 44))
        let startX = ((view.frame.width - (label.frame.width + 8 + popUp.frame.width)) / 2).rounded()
        label.setFrameOrigin(NSPoint(x: startX, y: 14))
        popUp.setFrameOrigin(NSPoint(x: label.frame.maxX + 8, y: 9))
        view.addSubview(label)
        view.addSubview(popUp)
        panel.accessoryView = view
        applyFormat()
    }

    @objc private func formatChanged() {
        if let raw = popUp.selectedItem?.representedObject as? String, let chosen = ExportFormat(rawValue: raw) {
            format = chosen
            applyFormat()
        }
    }

    private func applyFormat() {
        guard let panel else { return }
        if let type = UTType(filenameExtension: format.fileExtension) {
            panel.allowedContentTypes = [type]
        }
    }
}
