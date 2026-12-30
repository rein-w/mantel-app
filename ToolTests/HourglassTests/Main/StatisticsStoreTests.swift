import Foundation
import HourglassCore
import Observation
import SQLite3
import Synchronization
import Testing
@testable import Hourglass

@MainActor @Suite(.timeLimit(.minutes(1)))
final class StatisticsStoreTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "hourglass-\(UUID())", directoryHint: .isDirectory)
    private var file: URL { folder.appending(path: "statistics.store") }
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func activity(_ period: Period = .session, after seconds: Double = 0, skipped: Bool = false) -> ActivityRecord {
        ActivityRecord(
            period: period, plannedLength: .seconds(1200), elapsed: .seconds(1230), startedAt: start.addingTimeInterval(seconds),
            endedAt: start.addingTimeInterval(seconds + 1300), wasSkipped: skipped)
    }

    @Test func savesAtOnceAndReadsBackEveryField() async {
        let store = StatisticsStore(file: file)
        store.record(activity(.longBreak, after: 60, skipped: true))
        store.record(activity(.session))
        await store.finishWork()
        // The first store is still open, so nothing depends on it closing.
        let entries = StatisticsStore(file: file).allEntries()
        #expect(entries.map(\.kind) == [.session, .longBreak])
        #expect(entries.last == PeriodEntry(
            kind: .longBreak, planned: .seconds(1200), elapsed: .seconds(1230), start: start.addingTimeInterval(60),
            end: start.addingTimeInterval(1360), wasSkipped: true))
        #expect(store.problem == nil)
        withExtendedLifetime(store) {}
    }

    @Test func usesOnlyTheGivenFile() async throws {
        let shared = URL.applicationSupportDirectory.appending(path: "default.store")
        let before = try? FileManager.default.attributesOfItem(atPath: shared.path)[.modificationDate] as? Date
        let store = StatisticsStore(file: file)
        store.record(activity())
        await store.finishWork()
        #expect(FileManager.default.fileExists(atPath: file.path))
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names.allSatisfy { $0.hasPrefix("statistics.store") })
        let after = try? FileManager.default.attributesOfItem(atPath: shared.path)[.modificationDate] as? Date
        #expect(before == after)
        withExtendedLifetime(store) {}
    }

    @Test func inMemoryStoresAreSeparate() {
        let one = StatisticsStore(file: nil), other = StatisticsStore(file: nil)
        one.record(activity())
        #expect(one.count == 1 && one.hasHistory)
        #expect(other.count == 0)
        #expect(one.problem == nil)
    }

    @Test func readsAnIntervalWithoutItsEnd() {
        let store = StatisticsStore(file: nil)
        for seconds in [-1.0, 0, 99, 100] { store.record(activity(after: seconds)) }
        let found = store.entries(in: DateInterval(start: start, duration: 100))
        #expect(found.map(\.start) == [start, start.addingTimeInterval(99)])
    }

    @Test func resetDeletesEverythingForGood() async {
        let store = StatisticsStore(file: file)
        store.record(activity()); store.record(activity(after: 5))
        store.reset()
        await store.finishWork()
        #expect(store.count == 0 && !store.hasHistory)
        #expect(StatisticsStore(file: file).count == 0)
        store.record(activity())
        await store.finishWork()
        #expect(StatisticsStore(file: file).count == 1)
    }

    @Test func viewsHearAboutANewPeriod() {
        let store = StatisticsStore(file: nil)
        let changes = Mutex(0)
        withObservationTracking { _ = store.report(.day, containing: start) } onChange: { changes.withLock { $0 += 1 } }
        store.record(activity())
        #expect(changes.withLock { $0 } == 1)
        #expect(store.report(.day, containing: start).totals.sessionsCompleted == 1)
        #expect(store.report(.week, containing: start).totals.sessionsCompleted == 1)
    }

    // MARK: Files that cannot be used

    private func expectUntouched(_ damaged: Data) async throws {
        let store = StatisticsStore(file: file)
        #expect(store.problem == .cannotOpen)
        store.record(activity())
        await store.finishWork()
        #expect(store.count == 1)
        #expect(store.problem == .cannotOpen)
        store.reset()
        await store.finishWork()
        #expect(store.count == 0)
        #expect(try Data(contentsOf: file) == damaged)
    }

    @Test func leavesAFileThatIsNotADatabase() async throws {
        let damaged = Data("not a database, but maybe worth rescuing".utf8)
        try damaged.write(to: file)
        try await expectUntouched(damaged)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["statistics.store"])
    }

    /// The start of the file is good, so it opens, but the pages after it are not.
    @Test func leavesADatabaseDamagedFurtherIn() async throws {
        do {
            let store = StatisticsStore(file: file)
            for index in 0..<200 { store.record(activity(after: Double(index))) }
            await store.finishWork()
        }
        // Copy through SQLite, so that everything is in the one file.
        let whole = folder.appending(path: "whole")
        try run("VACUUM INTO '\(whole.path)'", on: file)
        var bytes = try Data(contentsOf: whole)
        bytes.replaceSubrange(4096..<(bytes.count - 4096), with: Data(repeating: 0xAB, count: bytes.count - 8192))
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder.appending(path: name))
        }
        try bytes.write(to: file)
        try await expectUntouched(bytes)
    }

    @Test func leavesAnotherProgramsDatabase() async throws {
        try run("CREATE TABLE theirs (value); INSERT INTO theirs VALUES (1)", on: file)
        try await expectUntouched(Data(contentsOf: file))
    }

    @Test(arguments: [0o000, 0o444]) func worksWithoutPermission(mode: Int) async throws {
        do {
            let store = StatisticsStore(file: file)
            store.record(activity())
            await store.finishWork()
        }
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
        let store = StatisticsStore(file: file)
        #expect(store.problem == .cannotOpen)
        store.record(activity(after: 9)); store.record(activity(after: 10))
        #expect(store.count == 2)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(StatisticsStore(file: file).count == 1)
    }

    @Test func worksWhenTheFolderCannotBeWritten() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        let store = StatisticsStore(file: file)
        #expect(store.problem == .cannotOpen)
        store.record(activity())
        #expect(store.count == 1)
    }

    /// A trigger that always fails stands in for a full disk.
    private func breakSaving(_ operation: String = "INSERT") throws {
        try run("CREATE TRIGGER full\(operation) BEFORE \(operation) ON ZSTOREDPERIOD BEGIN INSERT INTO missing VALUES (1); END", on: file)
    }

    @Test func aFailedSaveIsTriedAgainWithTheNextPeriod() async throws {
        let store = StatisticsStore(file: file)
        store.record(activity())
        await store.finishWork()
        try breakSaving()
        store.record(activity(after: 1))
        await store.finishWork()
        #expect(store.problem == .cannotSave)
        #expect(store.count == 2)
        #expect(store.allEntries().count == 2)
        try run("DROP TRIGGER fullINSERT", on: file)
        store.record(activity(after: 2))
        await store.finishWork()
        #expect(store.problem == nil)
        #expect(store.count == 3)
        #expect(StatisticsStore(file: file).count == 3)
    }

    @Test func aFailedResetDeletesNothing() async throws {
        let store = StatisticsStore(file: file)
        store.record(activity())
        await store.finishWork()
        try breakSaving(); try breakSaving("DELETE")
        store.record(activity(after: 1)); store.record(activity(after: 2))
        store.reset()
        await store.finishWork()
        #expect(store.problem == .cannotReset)
        #expect(store.count == 3)
    }

    @Test func aLockedFileHoldsNothingUp() async throws {
        let store = StatisticsStore(file: file)
        store.record(activity())
        await store.finishWork()
        var other: OpaquePointer?
        defer { sqlite3_close(other) }
        try #require(sqlite3_open(file.path, &other) == SQLITE_OK)
        try #require(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)

        let clock = ContinuousClock()
        store.record(activity(after: 1))
        // Long enough for the save to have reached the lock.
        try await Task.sleep(for: .milliseconds(300))
        let taken = clock.measure {
            store.record(activity(after: 2))
            #expect(store.allEntries().count == 3 && store.count == 3)
            store.saveBeforeQuitting(waitingAtMost: .milliseconds(200))
        }
        #expect(taken < .seconds(1))

        try #require(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        await store.finishWork()
        #expect(store.allEntries().count == 3)
        #expect(StatisticsStore(file: file).count == 3)
    }

    @Test func quittingSavesTheLastPeriod() {
        let store = StatisticsStore(file: file)
        store.record(activity())
        store.saveBeforeQuitting()
        #expect(StatisticsStore(file: file).count == 1)
    }

    private func run(_ sql: String, on file: URL) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(file.path, &database) == SQLITE_OK)
        sqlite3_busy_timeout(database, 1000)
        try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK, "\(String(cString: sqlite3_errmsg(database)))")
    }
}
