import AppKit
import MantelCore
import Testing
@testable import Abacus
@testable import Mantel

extension RealTools {
/// Text must never be lost because a file couldn't be written. The folder is made read-only, as a full or missing disk would act.
@Suite(.serialized) final class AbacusSavingTests {
    private let base = FileManager.default.temporaryDirectory.appending(path: "mantel-saving-\(UUID().uuidString)")
    private let store: NoteStore, settings: AppSettings, main: MainWindowController

    init() {
        _ = NSApplication.shared
        ShortcutHub.shared = ShortcutHub(registrar: CountingRegistrar())
        store = NoteStore(folder: base.appending(path: "Notes"))
        settings = AppSettings(store: nil)
        settings.notesFolderPath = store.folder.path
        main = MainWindowController(settings: settings, store: store)
        main.window.setFrameOrigin(NSPoint(x: -4000, y: 200))
        main.openInitialNote()
        main.newNote(nil)
        main.window.orderOut(nil)
        type("Rent\n1200")
        #expect(main.saveNow())
    }
    deinit { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: base.appending(path: "Notes").path) }

    private func canWrite(_ yes: Bool) { try! FileManager.default.setAttributes([.posixPermissions: yes ? 0o700 : 0o500], ofItemAtPath: store.folder.path) }
    private func type(_ text: String) { main.textView.insertText(text, replacementRange: main.textView.selectedRange()) }
    private var rent: URL { store.folder.appending(path: "Rent.txt") }
    private var welcome: URL { store.folder.appending(path: "Welcome to Abacus.txt") }

    @Test func aFailedSaveKeepsTheTextAndSaysSo() {
        canWrite(false)
        type("\n300")
        #expect(!main.saveNow())
        main.refreshFromDisk()
        #expect(main.textView.string == "Rent\n1200\n300" && main.currentNoteURL == rent)
        #expect(main.noticeText == "Couldn’t save this note")
        for (suffix, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            main.window.appearance = NSAppearance(named: look)
            photograph(main.window, "abacus-unsaved-\(suffix)")
        }
        type("0")
        #expect(main.noticeText == "Couldn’t save this note", "Typing doesn't hide it")
        canWrite(true)
        #expect(main.saveNow())
        #expect(store.read(rent) == "Rent\n1200\n3000" && main.noticeText == nil)
    }

    @Test func itTriesAgainByItself() async {
        main.retryPause = 0.1
        canWrite(false)
        type("\n300")
        main.saveNow()
        canWrite(true)
        await eventually { self.store.read(self.rent) == "Rent\n1200\n300" }
        #expect(store.read(rent) == "Rent\n1200\n300" && main.noticeText == nil)
    }

    /// Tray empties itself of what was taken, so Abacus may not say it took a file it couldn't use.
    @Test func aDropSaysWhetherEverythingWasTaken() {
        let text = base.appending(path: "plan.txt"), picture = base.appending(path: "photo.png")
        try! Data("Plan".utf8).write(to: text)
        try! Data([0x89, 0x50, 0x4E, 0x47, 0xFF, 0x00]).write(to: picture)
        #expect(main.textView.onDropFiles?([text]) == true)
        #expect(main.textView.onDropFiles?([picture]) == false && main.textView.onDropFiles?([text, picture]) == false)
        main.window.orderOut(nil)
    }

    @Test func nothingReplacesUnsavedText() {
        let other = base.appending(path: "Other"), file = base.appending(path: "plan.txt")
        try! Data("Plan".utf8).write(to: file)
        canWrite(false)
        type("\n300")
        let ways: [(String, () -> Void)] = [
            ("another note", { self.main.open(self.welcome) }), ("a new note", { self.main.newNote(nil) }), ("the guide", { self.main.showSyntaxGuide(nil) }),
            ("an import", { self.main.importFiles([file]) }), ("deleting it", { self.main.deleteNote(nil) }), ("another folder", { self.settings.notesFolderPath = other.path })]
        for (name, way) in ways {
            way()
            main.window.orderOut(nil)
            #expect(main.textView.string == "Rent\n1200\n300" && main.currentNoteURL == rent, "\(name)")
        }
        #expect(store.folder.lastPathComponent == "Notes" && settings.notesFolderPath == store.folder.path, "The setting goes back too")
        canWrite(true)
        let rent = rent
        settings.notesFolderPath = other.path
        #expect(store.read(rent) == "Rent\n1200\n300" && store.folder.lastPathComponent == "Other")
    }

    @Test func theWarningGoesWithTheNote() throws {
        var warns = false
        main.onSaveProblem = { warns = $0 }
        store.moveToBin = { [self] in
            canWrite(true)
            let binned = base.appending(path: "Binned.txt")
            try FileManager.default.moveItem(at: $0, to: binned)
            return binned
        }
        canWrite(false)
        type("\n300")
        #expect(!main.saveNow() && warns)
        // Back to what the file says, which still can't be saved. But it can go to the Bin.
        main.textView.insertText("Rent\n1200", replacementRange: NSRange(location: 0, length: main.textView.string.utf16.count))
        main.deleteNote(nil)
        #expect(!store.contains(rent) && main.currentNoteURL != rent)
        #expect(!warns, "Nothing is unsaved any more")
    }

    /// By another Mac that shares the folder, or another app.
    @Test func aFileChangedElsewhereIsNeverOverwritten() throws {
        type("\n300")
        try Data("Rent\n1500".utf8).write(to: rent)
        #expect(main.saveNow())
        #expect(store.read(rent) == "Rent\n1500")
        let mine = try #require(main.currentNoteURL)
        #expect(mine.lastPathComponent == "Rent 2.txt" && store.read(mine) == "Rent\n1200\n300")
        #expect(main.noticeText == "“Rent” was also changed elsewhere")
        type("0")
        #expect(main.saveNow() && main.currentNoteURL == mine && store.read(mine) == "Rent\n1200\n3000", "Only once")
        #expect(main.noticeText == "“Rent” was also changed elsewhere", "Typing doesn't hide it")
        #expect(store.read(rent) == "Rent\n1500")
    }

    @Test func aFileChangedElsewhereWhileSavingFailsIsKeptToo() throws {
        canWrite(false)
        type("\n300")
        #expect(!main.saveNow())
        canWrite(true)
        try Data("Rent\n1500".utf8).write(to: rent)
        #expect(main.saveNow() && store.read(rent) == "Rent\n1500")
        #expect(try store.read(#require(main.currentNoteURL)) == "Rent\n1200\n300")
    }

    /// These read back differently from how they were typed.
    @Test(arguments: ["\u{2028}", "\r", "\0", "\u{FEFF}"]) func oddCharactersMakeNoSecondNote(_ odd: String) throws {
        main.textView.insertText("\(odd)Rent\(odd)1", replacementRange: NSRange(location: 0, length: main.textView.string.utf16.count))
        for _ in 0..<3 {
            #expect(main.saveNow())
            type("2")
        }
        #expect(main.saveNow())
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.folder.path).count == 2 && main.noticeText == nil)
    }

    @Test func deletingNeverTakesTheOtherVersion() throws {
        store.moveToBin = { _ in Issue.record("Nothing may go to the Bin"); return nil }
        type("\n300")
        try Data("Rent\n1500".utf8).write(to: rent)
        main.deleteNote(nil)
        #expect(store.read(rent) == "Rent\n1500" && main.textView.string == "Rent\n1200\n300")
        #expect(main.noticeText == "“Rent” was also changed elsewhere")
        main.open(welcome)
        #expect(main.noticeText == "“Rent” was also changed elsewhere", "It stays until it is closed")
    }

    @Test func deletingAnotherNoteAndUndoingItKeepTheNotice() throws {
        store.moveToBin = { [self] in
            let binned = base.appending(path: "Binned.txt")
            try FileManager.default.moveItem(at: $0, to: binned)
            return binned
        }
        type("\n300")
        try Data("Rent\n1500".utf8).write(to: rent)
        main.delete(welcome)
        #expect(!store.contains(welcome) && store.read(rent) == "Rent\n1500", "The open page was the one in two versions")
        #expect(main.noticeText == "“Rent” was also changed elsewhere")
        main.restoreLastDeleted()
        #expect(store.contains(welcome) && main.noticeText == "“Rent” was also changed elsewhere")
    }

    @Test func undoingADeleteDoesNotHideWhatItFinds() throws {
        store.moveToBin = { [self] in
            let binned = base.appending(path: "Binned.txt")
            try FileManager.default.moveItem(at: $0, to: binned)
            return binned
        }
        main.open(welcome)
        main.deleteNote(nil)
        #expect(!store.contains(welcome) && main.currentNoteURL?.lastPathComponent == "Rent.txt")
        type("\n300")
        try Data("Rent\n1500".utf8).write(to: rent)
        // This saves the page first, which finds the other version.
        main.restoreLastDeleted()
        #expect(store.contains(welcome) && store.read(rent) == "Rent\n1500")
        #expect(main.noticeText == "“Rent” was also changed elsewhere")
    }

    @Test func typingWithoutAPauseIsSavedToo() async throws {
        main.longestWait = 0.3
        for _ in 0..<20 where store.read(rent) == "Rent\n1200" {
            type("1")
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(store.read(rent)?.hasPrefix("Rent\n12001") == true)
    }

    @Test func aNoteWithNoFileYetIsKeptToo() {
        canWrite(false)
        main.showDetached(text: "")
        type("Loose")
        #expect(!main.saveNow())
        main.refreshFromDisk()
        #expect(main.textView.string == "Loose" && main.currentNoteURL == nil)
        canWrite(true)
        #expect(main.saveNow() && main.currentNoteURL?.lastPathComponent == "Loose.txt")
    }

    @Test func aFailedRenameIsStillASave() {
        // Sixty characters, but too many bytes for a file name.
        let long = String(repeating: "e\u{323}\u{331}\u{324}\u{325}\u{32D}", count: 60)
        main.textView.setSelectedRange(NSRange(location: 0, length: 4))
        type(long)
        #expect(main.saveNow() && main.noticeText == nil)
        #expect(main.currentNoteURL == rent && store.read(rent) == long + "\n1200")
    }

    @Test func closingAsksOnlyWhenTextWouldBeLost() {
        var asked = 0, answer = false
        main.askToLose = { _ in asked += 1; return answer }
        type("\n1")
        #expect(main.mayClose() && asked == 0)
        canWrite(false)
        type("\n2")
        #expect(!main.mayClose() && asked == 1)
        answer = true
        #expect(main.mayClose() && asked == 2)
        main.askToLose = { trySaving in self.canWrite(true); return trySaving() }
        #expect(main.mayClose() && store.read(rent) == "Rent\n1200\n1\n2", "It saves while the question is open")
    }

    /// The next two run in a process of their own. Once an alert has been open, AppKit stops the main loop at every event, and the
    /// whole test run waits in that loop: it would end there without a word, and count as passed. So success has a code of its own.
    @Test func theQuestionGivesUpAndKeepsTheText() async {
        await #expect(processExitsWith: .exitCode(42)) { @MainActor in
            _ = NSApplication.shared
            let question = UnsavedQuestion(title: "Rent", reason: "The disk is full.", limit: 1) { false }
            question.place = {
                photograph($0, "abacus-question")
                $0.setFrameOrigin(NSPoint(x: -4000, y: 200))
            }
            let start = Date.now
            guard !question.ask(), Date.now.timeIntervalSince(start) < 5 else { exit(1) }
            let saved = UnsavedQuestion(title: "Rent", reason: "The disk is full.", limit: 30) { true }
            saved.place = question.place
            // It closes once the text is saved.
            exit(saved.ask() && Date.now.timeIntervalSince(start) < 8 ? 42 : 2)
        }
    }

    /// Mantel is rarely the app in front, and macOS may not let it come forward by itself.
    @Test func theQuestionIsAboveOtherApps() async {
        await #expect(processExitsWith: .exitCode(42)) { @MainActor in
            NSApplication.shared.setActivationPolicy(.accessory)
            var order: [(mine: Bool, layer: Int)] = [], window: NSWindow?
            let question = UnsavedQuestion(title: "Rent", reason: "The disk is full.", limit: 1) {
                let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
                order = list.map { ($0[kCGWindowNumber as String] as? Int == window?.windowNumber, $0[kCGWindowLayer as String] as? Int ?? 0) }
                return false
            }
            question.place = { $0.setFrameOrigin(NSPoint(x: -4000, y: 200)); window = $0 }
            _ = question.ask()
            guard let mine = order.firstIndex(where: { $0.mine }) else { exit(1) }
            // Ordinary and floating windows.
            let others = order.firstIndex { !$0.mine && $0.layer <= 3 } ?? order.count
            exit(mine < others && order[mine].layer > 3 ? 42 : 2)
        }
    }

    private func runningTool() async throws -> (AbacusTool, MainWindowController, URL) {
        let tool = AbacusTool(host: ToolHost(folder: base.appending(path: "Tool"), isPretend: true))
        try await tool.start()
        let main = try #require(tool.main), url = try #require(main.currentNoteURL)
        main.window.setFrameOrigin(NSPoint(x: -4000, y: 200))
        main.showWindow()
        main.retryPause = 0.1
        return (tool, main, url)
    }
    private func allow(_ yes: Bool, _ note: URL) { try! FileManager.default.setAttributes([.posixPermissions: yes ? 0o700 : 0o500], ofItemAtPath: note.deletingLastPathComponent().path) }

    @Test func textGivenUpOnNeverComesBack() async throws {
        let (tool, main, note) = try await runningTool()
        allow(false, note)
        main.textView.insertText("Given up", replacementRange: NSRange(location: 0, length: main.textView.string.utf16.count))
        main.askToLose = { _ in true }
        #expect(tool.mayClose())
        await tool.stop()
        allow(true, note)
        try Data("Newer".utf8).write(to: note)
        try await Task.sleep(for: .milliseconds(400))
        #expect(try FileManager.default.contentsOfDirectory(atPath: note.deletingLastPathComponent().path) == [note.lastPathComponent])
        #expect(try String(contentsOf: note, encoding: .utf8) == "Newer")
    }

    @Test func theWarningOutlivesTheWindow() async throws {
        let (tool, main, note) = try await runningTool()
        #expect(tool.warning == nil)
        allow(false, note)
        main.textView.insertText("Not saved", replacementRange: NSRange(location: 0, length: main.textView.string.utf16.count))
        main.window.close()
        #expect(tool.warning == "A note couldn’t be saved")
        allow(true, note)
        await eventually { tool.warning == nil }
        #expect(tool.warning == nil && main.noticeText == nil)
        await tool.stop()
    }

    @Test func theFolderIsOnlyReadWhileTheNotesAreOpen() async throws {
        let tool = AbacusTool(host: ToolHost(folder: base.appending(path: "Tool"), isPretend: true))
        try await tool.start()
        let main = try #require(tool.main), url = try #require(main.currentNoteURL)
        try Data("Changed elsewhere".utf8).write(to: url)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        #expect(main.textView.string != "Changed elsewhere", "Closed, so nothing is read")
        main.window.setFrameOrigin(NSPoint(x: -4000, y: 200))
        main.showWindow()
        #expect(main.textView.string == "Changed elsewhere")
        try Data("Changed again".utf8).write(to: url)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        #expect(main.textView.string == "Changed again")
        await tool.stop()
    }
}
}
