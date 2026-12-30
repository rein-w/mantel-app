import Foundation
import Testing
@testable import MantelCore

@Suite struct ImporterTests {
    let home = temporaryFolder(), root = temporaryFolder(), files = FileManager.default

    private func write(_ path: String, _ text: String = "text") throws {
        let url = home.appending(path: path)
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    private func find(_ tool: ToolID, _ saved: [String: Any]? = nil) -> ImportSource? { .find(tool, home: home) { _ in saved } }
    private func inMantel(_ tool: ToolID) -> [String: Int] { Importer.contents(of: root.appending(path: tool.name)) }

    @Test func copiesEverythingAndLeavesTheOriginal() throws {
        try write("Library/Application Support/Abacus/Notes/Groceries.txt", "milk 3")
        try write("Library/Application Support/Abacus/Notes/Älter/Straße.txt", "1 + 1")
        try write("Library/Application Support/Abacus/rates.json", "{}")
        let original = home.appending(path: "Library/Application Support/Abacus"), before = Importer.contents(of: original)
        let date = try files.attributesOfItem(atPath: original.appending(path: "Notes/Groceries.txt").path)[.modificationDate] as? Date
        try Importer(root: root).run(#require(find(.abacus, ["fontSize": 15.0])))
        #expect(Importer.contents(of: original) == before)
        #expect(try files.attributesOfItem(atPath: original.appending(path: "Notes/Groceries.txt").path)[.modificationDate] as? Date == date)
        #expect(try String(contentsOf: root.appending(path: "Abacus/Notes/Groceries.txt"), encoding: .utf8) == "milk 3")
        #expect(inMantel(.abacus).count == before.count + 1)
        #expect(try files.contentsOfDirectory(atPath: root.path) == ["Abacus"])
    }

    @Test func aMissingNotesFolderIsNotPassedOver() throws {
        try write("Library/Application Support/Abacus/rates.json", "{}")
        let source = try #require(find(.abacus, ["notesFolder": "/Volumes/Gone/My Notes"]))
        #expect(throws: ToolProblem("Can’t open your notes folder, “My Notes”. If it’s on another disk, connect it and try again.")) { try Importer(root: root).run(source) }
        #expect(try files.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func anUnreadableFileChangesNothing() throws {
        try write("Library/Application Support/Hourglass/a.json")
        try write("Library/Application Support/Hourglass/b.store")
        let locked = home.appending(path: "Library/Application Support/Hourglass/b.store")
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }
        #expect(throws: (any Error).self) { try Importer(root: root).run(#require(find(.hourglass))) }
        #expect(try files.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func aHalfFinishedImportIsClearedNextTime() throws {
        try write("Library/Application Support/Lantern/settings.json", "{}")
        let left = root.appending(path: ".importing-Lantern")
        try files.createDirectory(at: left, withIntermediateDirectories: true)
        try Data("half".utf8).write(to: left.appending(path: "half.json"))
        try Importer(root: root).run(#require(find(.lantern)))
        #expect(inMantel(.lantern) == ["settings.json": 2])
        #expect(!files.fileExists(atPath: left.path))
    }

    @Test func neverOverwritesExistingData() throws {
        try write("Library/Application Support/Lantern/settings.json", "old")
        try files.createDirectory(at: root.appending(path: "Lantern"), withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: root.appending(path: "Lantern/settings.json"))
        #expect(throws: ToolProblem.self) { try Importer(root: root).run(#require(find(.lantern))) }
        #expect(try String(contentsOf: root.appending(path: "Lantern/settings.json"), encoding: .utf8) == "mine")
    }

    @Test func aLinkedSettingsFileIsCopiedNotLinked() throws {
        try write("dotfiles/oblong.json", "{}")
        try files.createDirectory(at: home.appending(path: "Library/Application Support/Oblong"), withIntermediateDirectories: true)
        try files.createSymbolicLink(at: home.appending(path: "Library/Application Support/Oblong/settings.json"), withDestinationURL: home.appending(path: "dotfiles/oblong.json"))
        try Importer(root: root).run(#require(find(.oblong)))
        // A change in Mantel must not reach the original through a link.
        #expect(try files.attributesOfItem(atPath: root.appending(path: "Oblong/settings.json").path)[.type] as? FileAttributeType == .typeRegular)
    }

    @Test func satchelFilesAreRenamedForItsSession() throws {
        for name in ["copyq.ini", "copyq-commands.ini", "copyq_geometry.ini", "themes/dark.css", ".copyq_s.lock"] { try write(".config/copyq/" + name) }
        for name in ["copyq_tab_JmNsaXBib2FyZA==.dat", "items/ab/cd.dat"] { try write("Library/Application Support/copyq/copyq/" + name) }
        let source = try #require(find(.satchel, ["secret": 1]))
        #expect(source.preferences == nil)
        try Importer(root: root).run(source)
        #expect(Set(inMantel(.satchel).keys) == [
            "copyq-m/copyq-m.ini", "copyq-m/copyq-m-commands.ini",
            "copyq-m/copyq-m_geometry.ini", "copyq-m/themes/dark.css",
            "data/copyq-m_tab_JmNsaXBib2FyZA==.dat", "data/items/ab/cd.dat"])
    }

    @Test func aChosenAbacusFolderIsCopied() throws {
        try write("Library/Application Support/Abacus/Notes/Old.txt")
        try write("Documents/Sums/Chosen.txt", "2 + 2")
        let source = try #require(find(.abacus, ["notesFolder": home.appending(path: "Documents/Sums").path, "theme": "dark"]))
        try Importer(root: root).run(source)
        #expect(inMantel(.abacus)["Notes/Chosen.txt"] == 5 && inMantel(.abacus)["Notes/Old.txt"] == nil)
        let saved = try PropertyListSerialization.propertyList(from: #require(source.preferences), format: nil) as? [String: Any]
        #expect(saved?["theme"] as? String == "dark" && saved?["notesFolder"] == nil)
    }

    @Test func nothingFoundOffersNothing() { for tool in ToolID.allCases { #expect(find(tool) == nil) } }
}
