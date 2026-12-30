import Foundation
import Testing
@testable import GrabCore

@Suite final class ModelKeeperTests {
    let fm = FileManager.default, root: URL, live: URL, backup: URL
    init() throws {
        root = fm.temporaryDirectory.appending(path: "grab-\(UUID().uuidString)"); live = root.appending(path: "live"); backup = root.appending(path: "backup/model")
        try put("a/one.e5", "one"); try put("a/b/two.hash", "two!")
    }
    deinit { try? fm.removeItem(at: root) }
    func put(_ p: String, _ s: String) throws {
        let u = live.appending(path: p); try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try Data(s.utf8).write(to: u)
    }
    func text(_ p: String) -> String? { try? String(contentsOf: live.appending(path: p), encoding: .utf8) }
    func empty() throws { try fm.removeItem(at: live.appending(path: "a/one.e5")); try fm.removeItem(at: live.appending(path: "a/b/two.hash")) }
    func keeper(_ stamp: String = "s1") -> ModelKeeper { ModelKeeper(liveFolder: live, backupFolder: backup, stamp: stamp) }

    @Test func restoresDeletedFiles() async throws {
        let k = keeper(); #expect(await k.backUp()); try empty()
        #expect(await k.restoreIfNeeded() == .restored); #expect(text("a/one.e5") == "one"); #expect(text("a/b/two.hash") == "two!")
    }
    @Test func restoresWholeMissingFolder() async throws {
        let k = keeper(); #expect(await k.backUp()); try fm.removeItem(at: live)
        #expect(await k.restoreIfNeeded() == .restored); #expect(text("a/one.e5") == "one")
    }
    @Test func reportsIntact() async { let k = keeper(); #expect(await k.backUp()); #expect(await k.restoreIfNeeded() == .intact) }
    @Test func ignoresOldStamp() async throws {
        #expect(await keeper().backUp()); try empty(); #expect(await keeper("s2").restoreIfNeeded() == .noBackup); #expect(text("a/one.e5") == nil)
    }
    @Test func emptyLiveFolderKeepsOldBackup() async throws {
        let k = keeper(); #expect(await k.backUp()); try empty(); #expect(await k.backUp() == false); #expect(await k.restoreIfNeeded() == .restored)
    }
    @Test func partlyDeletedModelKeepsOldBackup() async throws {
        let k = keeper(); #expect(await k.backUp()); try fm.removeItem(at: live.appending(path: "a/one.e5"))
        #expect(await k.backUp() == false); #expect(await k.restoreIfNeeded() == .restored); #expect(text("a/one.e5") == "one")
    }
    @Test func filesAddedLaterAreBackedUp() async throws {
        let k = keeper(); #expect(await k.backUp()); try put("a/three.e5", "three"); #expect(await k.backUp())
        try fm.removeItem(at: live); #expect(await k.restoreIfNeeded() == .restored); #expect(text("a/three.e5") == "three")
    }
    @Test func unchangedModelIsNotCopiedAgain() async throws {
        let k = keeper(); #expect(await k.backUp()); let marker = backup.appending(path: "marker"); try Data().write(to: marker)
        #expect(await k.backUp()); #expect(fm.fileExists(atPath: marker.path))
    }
    @Test func restoresOnlyMissingFiles() async throws {
        let k = keeper(); #expect(await k.backUp()); let old = Date(timeIntervalSince1970: 1_000_000)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: live.appending(path: "a/one.e5").path); try fm.removeItem(at: live.appending(path: "a/b/two.hash"))
        #expect(await k.restoreIfNeeded() == .restored)
        #expect(try fm.attributesOfItem(atPath: live.appending(path: "a/one.e5").path)[.modificationDate] as? Date == old)
    }
    @Test func unreadableBackupFails() async throws {
        let k = keeper(); #expect(await k.backUp()); try empty(); try fm.removeItem(at: backup.appending(path: "files/a/one.e5"))
        #expect(await k.restoreIfNeeded() == .failed); #expect(text("a/b/two.hash") == nil)
    }
}
