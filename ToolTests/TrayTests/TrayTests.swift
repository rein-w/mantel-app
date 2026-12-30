import AppKit
import FamilyKit
import MantelCore
import Testing
@testable import Tray

private func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: "tray-tests-\(UUID().uuidString)") }
private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

/// Instead of the Trash.
private func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }

@Suite(.serialized) struct StoreTests {
    private let place = folder()
    /// A copy only the tray has, where it keeps them.
    private func copy(in store: Store) throws -> (item: Item, file: URL) {
        let folder = store.drops.appending(path: UUID().uuidString), file = folder.appending(path: "Image.png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: file)
        return (.file(file, isOurs: true), file)
    }

    @Test func whatIsClosedIsForgottenAfterSevenDays() throws {
        var day = Date(timeIntervalSince1970: 1_800_000_000)
        let store = Store(folder: place, now: { day }, letGo: remove)
        let mine = place.appending(path: "Mine.txt")
        try Data("x".utf8).write(to: mine)
        let copy = try copy(in: store), pointed = Item.file(mine)
        store.add([copy.item, pointed])
        store.remove([copy.item.id, pointed.id])
        day += 6.9 * 24 * 3600
        store.forget()
        #expect(store.closed.count == 1 && exists(copy.file))
        day += 0.2 * 24 * 3600
        store.forget()
        #expect(store.closed.isEmpty && !exists(copy.file))
        #expect(exists(mine), "Only the tray's own copies are let go")
    }

    @Test func aMacThatWasOffForgetsAtTheNextStart() throws {
        let day = Date(timeIntervalSince1970: 1_800_000_000), first = Store(folder: place, now: { day }, letGo: remove), copy = try copy(in: first)
        first.add([copy.item])
        first.remove([copy.item.id])
        #expect(Store(folder: place, now: { day + 3600 }).closed.count == 1)
        #expect(Store(folder: place, now: { day + 30 * 24 * 3600 }, letGo: remove).closed.isEmpty && !exists(copy.file))
    }

    @Test func whatIsStillInTheTrayIsNeverForgotten() throws {
        var day = Date(timeIntervalSince1970: 1_800_000_000)
        let store = Store(folder: place, now: { day }, letGo: remove), copy = try copy(in: store)
        store.add([copy.item])
        store.remove([copy.item.id])
        store.bringBack()
        day += 100 * 24 * 3600
        store.forget()
        #expect(store.items == [copy.item] && exists(copy.file))
    }

    @Test func everyLotWaitsItsSevenDays() throws {
        let store = Store(folder: place), oldest = try copy(in: store)
        store.add([oldest.item])
        store.remove([oldest.item.id])
        for number in 1...15 { let item = Item(thing: .text("\(number)")); store.add([item]); store.remove([item.id]) }
        #expect(store.closed.count == 16 && exists(oldest.file))
        for _ in 1...16 { store.bringBack() }
        #expect(store.items.count == 16 && store.closed.isEmpty)
    }

    @Test func filesThatCameTogetherAreForgottenApart() throws {
        var day = Date.now
        let store = Store(folder: place, now: { day }, letGo: remove), one = try copy(in: store), other = one.file.deletingLastPathComponent().appending(path: "Other.png")
        try Data("y".utf8).write(to: other)
        store.add([one.item, .file(other, isOurs: true)])
        store.remove([one.item.id])
        day += Store.keeps + 1
        store.forget()
        #expect(!exists(one.file) && exists(other) && store.items.count == 1)
    }

    @Test func copiesTheListDoesNotKnowCanBeBroughtBack() throws {
        let first = Store(folder: place), lost = try copy(in: first), known = try copy(in: first)
        first.add([known.item])
        let second = Store(folder: place)
        #expect(second.items.count == 1 && second.closed.count == 1)
        second.bringBack()
        #expect(second.items.compactMap(\.url?.path).contains { $0.hasSuffix(lost.file.path) } && exists(lost.file))
        #expect(Store(folder: place).closed.isEmpty, "Found once, not at every start")
        try Data("broken".utf8).write(to: place.appending(path: "tray.json"))
        #expect(Store(folder: place).closed.first?.items.count == 2, "Nor does a damaged list cost any")
    }

    private func board(_ url: URL) -> NSPasteboard {
        let board = NSPasteboard.withUniqueName()
        board.writeObjects([url as NSURL])
        return board
    }

    @Test func aCopyDraggedBackInFromFinderIsKept() throws {
        var day = Date.now
        let store = Store(folder: place, now: { day }, letGo: remove), copy = try copy(in: store)
        store.add([copy.item])
        store.remove([copy.item.id])
        #expect(store.take(board(copy.file)) && store.items.first?.isOurs == true)
        day += Store.keeps + 1
        store.forget()
        #expect(store.closed.isEmpty && store.items.count == 1 && exists(copy.file))
    }

    @Test func aPassingFileThatCannotBeCopiedIsRefused() throws {
        let store = Store(folder: place), passing = place.appending(path: "TemporaryItems/Screenshot.png")
        try FileManager.default.createDirectory(at: passing.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: passing)
        var said = ""
        store.said = { said = $0 }
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: store.drops.path)
        #expect(!store.take(board(passing)) && store.items.isEmpty && !said.isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: store.drops.path)
        #expect(store.take(board(passing)) && store.items.first?.isOurs == true)
    }

    @Test func whatIsForgottenGoesToTheTrash() throws {
        var day = Date.now
        let store = Store(folder: place, now: { day }), name = "Tray test \(UUID().uuidString).png", folder = store.drops.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name), item: Item
        try Data("x".utf8).write(to: file)
        item = .file(file, isOurs: true)
        store.add([item])
        store.remove([item.id])
        day += Store.keeps + 1
        store.forget()
        let trash = try FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: place, create: false).appending(path: name)
        #expect(!exists(file) && !exists(folder))
        // Only this test's own file, by its own name.
        #expect(throws: Never.self) { try FileManager.default.removeItem(at: trash) }
    }

    @Test func aLateFileIsNotLostWhenTrayIsTurnedOffAndOn() throws {
        var first: Store? = .open(place)
        let waiting = Item(thing: .arriving), late = place.appending(path: "Late.txt")
        first?.add([waiting])
        // What a promise does: it holds the store until the file is there.
        let arrived = { [store = first!] in store.arrived(late, at: waiting.id) }
        first = nil
        let second = Store.open(place)
        second.add([Item(thing: .text("new"))])
        try Data("x".utf8).write(to: late)
        arrived()
        #expect(second.items.count == 2 && second.items[0].url != nil)
        #expect(Store(folder: place).items.count == 2)
    }

    @Test func saysWhenItCannotSave() throws {
        let store = Store(folder: place)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: place.path)
        store.add([Item(thing: .text("x"))])
        #expect(store.problem != nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: place.path)
        store.add([Item(thing: .text("y"))])
        #expect(store.problem == nil)
    }
}

@Suite(.serialized) struct TrayToolTests {
    private let place = folder()
    init() { _ = NSApplication.shared; ShortcutHub.shared = ShortcutHub(registrar: Held()) }
    private final class Held: ShortcutRegistering {
        var onPress: (UInt32) -> Void = { _ in }, onRelease: (UInt32) -> Void = { _ in }
        func register(_ keys: ShortcutKeys, id: UInt32) -> Bool { true }
        func unregister(id: UInt32) {}
    }
    private func tool() -> TrayTool { TrayTool(host: ToolHost(folder: place, isPretend: true)) }

    @Test func itsRowSaysWhatItHolds() async throws {
        let tool = tool()
        try await tool.start()
        let store = try #require(tool.store)
        #expect(tool.status == "Shake a file to open" && tool.extra == nil && tool.tray == nil, "Nothing is made until it's needed")
        let items = [Item(thing: .text("a")), Item(thing: .text("b"))]
        store.add([items[0]])
        #expect(tool.status == "1 item")
        store.add([items[1]])
        #expect(tool.status == "2 items" && tool.extra == nil)
        let gone = Item(thing: .text("c"))
        store.add([gone])
        store.remove([gone.id])
        #expect(tool.status == "2 items" && tool.extra?.title == "Bring Back 1", "Older ones stay within reach")
        store.remove(Set(items.map(\.id)))
        #expect(tool.status == "Empty" && tool.extra?.title == "Bring Back 2")
        await tool.stop()
    }

    @Test func turnedOffItKeepsWhatItHeld() async throws {
        let tool = tool()
        try await tool.start()
        tool.store?.add([Item(thing: .text("a"))])
        await tool.stop()
        await tool.stop()
        #expect(tool.store == nil && tool.pages.isEmpty && tool.shortcut == nil)
        try await tool.start()
        #expect(tool.status == "1 item")
        await tool.stop()
    }

    @Test func itsShortcutIsKept() async throws {
        let tool = tool(), keys = ShortcutKeys(keyCode: 17, modifierFlags: NSEvent.ModifierFlags([.control, .option, .shift]).rawValue)
        try await tool.start()
        #expect(tool.shortcut == nil)
        tool.choose(keys)
        #expect(ShortcutHub.shared.otherUser(of: keys, than: .mantel) == "Tray")
        await tool.stop()
        #expect(ShortcutHub.shared.otherUser(of: keys, than: .mantel) == nil)
        try await tool.start()
        #expect(tool.shortcut == keys)
        tool.choose(nil)
        await tool.stop()
        try await tool.start()
        #expect(tool.shortcut == nil)
        await tool.stop()
    }

    @Test func whatCannotBeSavedIsNeverDroppedWithoutAsking() async throws {
        let tool = tool()
        var asked = 0
        tool.ask = { asked += 1; return false }
        try await tool.start()
        #expect(tool.mayClose() && asked == 0)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: place.path)
        tool.store?.add([Item(thing: .text("a"))])
        #expect(!tool.save() && !tool.mayClose() && asked == 1 && tool.warning != nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: place.path)
        #expect(tool.mayClose() && asked == 1 && tool.warning == nil)
        await tool.stop()
    }

    @Test func oddSavedShortcutsAreNone() {
        for odd: Any? in [nil, "x", [Int](), [1], [-1, 5], [1, -5]] { #expect(TrayTool.shortcut(from: odd) == nil) }
    }
}

@Suite(.serialized) struct WatcherTests {
    /// A drag that starts in one of Mantel's own windows, of which macOS says nothing.
    @Test func shakingSomethingOutOfMantelsOwnWindowsOpensIt() async throws {
        _ = NSApplication.shared
        var made = 0, isDown = true, count = 1, step = 0
        let store = Store(folder: folder())
        lazy var tray: Tray = {
            made += 1
            let tray = Tray(store: store)
            // Where nobody sees it.
            tray.screens = { [NSRect(x: -9000, y: 0, width: 1200, height: 800)] }
            return tray
        }()
        let watcher = Watcher { tray }
        watcher.isDown = { isDown }
        watcher.count = { count }
        watcher.pointer = { step += 1; return NSPoint(x: step / 4 % 2 == 0 ? -8500 : -8300, y: 400) }
        watcher.follow()
        try await Task.sleep(for: .milliseconds(400))
        #expect(made == 0, "Selecting text isn't a drag of anything")
        count = 2
        for _ in 0..<100 where made == 0 || !tray.isOpen { try await Task.sleep(for: .milliseconds(20)) }
        #expect(tray.isOpen)
        isDown = false
        for _ in 0..<150 where tray.isOpen { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!tray.isOpen, "Unused, it leaves once the button is let go")
        watcher.stop()
        tray.putAway()
    }
}
