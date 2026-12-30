import Foundation
import HourglassCore
import Observation
import SQLite3
import SwiftData

/// The history of periods. The timer never waits on it or fails because of it.
@MainActor @Observable
final class StatisticsStore: Recording {
    enum Problem: Equatable {
        case cannotOpen, cannotSave, cannotRead, cannotReset

        var message: String {
            switch self {
            case .cannotOpen: "Couldn’t open your saved statistics. The file hasn’t been changed. New periods are kept only until you quit."
            case .cannotSave: "Couldn’t save the latest periods. Hourglass will try again after the next one."
            case .cannotRead: "Couldn’t read your statistics."
            case .cannotReset: "Couldn’t delete your statistics. Nothing was changed."
            }
        }
    }

    /// Shown in the statistics window.
    private(set) var problem: Problem?
    let file: URL?

    /// Changes with the saved history, so that views reading it are refreshed.
    private var revision = 0
    /// Shown with the rest until they are saved, then dropped.
    private var unsaved: [UnsavedPeriod] = []
    @ObservationIgnored private let container: ModelContainer?
    @ObservationIgnored private let writer: StatisticsWriter?
    /// Saves and resets, one after another.
    @ObservationIgnored private var work: Task<Void, Never>?

    /// `file` is nil to keep everything in memory, as in tests.
    init(file: URL?) {
        self.file = file
        let opened = file.flatMap(Self.open)
        container = opened ?? (try? Self.container(ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)))
        writer = container.map(StatisticsWriter.init)
        if file != nil, opened == nil { problem = .cannotOpen }
    }

    /// Shown at once and saved in the background, together with any that could not be saved before.
    func record(_ activity: ActivityRecord) {
        unsaved.append(UnsavedPeriod(activity: activity))
        enqueue { store, writer in
            let periods = store.unsaved
            guard !periods.isEmpty else { return }
            do {
                try await writer.save(periods)
                store.drop(periods)
                store.solved()
            } catch {
                store.problem = .cannotSave
            }
        }
    }

    /// Deletes the whole history. A file that could not be opened is left alone.
    func reset() {
        enqueue { store, writer in
            let periods = store.unsaved
            do {
                try await writer.deleteAll()
                store.drop(periods)
                store.solved()
            } catch {
                store.problem = .cannotReset
            }
        }
    }

    /// Waits for everything asked for so far.
    func finishWork() async { await work?.value }

    /// Before quitting. Saves what is left, but does not wait long for a locked file.
    func saveBeforeQuitting(waitingAtMost limit: DispatchTimeInterval = .seconds(2)) {
        guard let writer, !unsaved.isEmpty else { return }
        let done = DispatchSemaphore(value: 0)
        Task.detached { [unsaved] in
            try? await writer.save(unsaved)
            done.signal()
        }
        _ = done.wait(timeout: .now() + limit)
    }

    private func enqueue(_ step: @escaping @MainActor (StatisticsStore, StatisticsWriter) async -> Void) {
        guard let writer else { return }
        work = Task { [work] in
            await work?.value
            await step(self, writer)
        }
    }

    private func drop(_ periods: [UnsavedPeriod]) {
        let ids = Set(periods.map(\.id))
        unsaved.removeAll { ids.contains($0.id) }
        revision += 1
    }

    private func solved() {
        if problem != .cannotOpen { problem = nil }
    }

    /// Periods that started in the interval, oldest first.
    func entries(in interval: DateInterval) -> [PeriodEntry] {
        let (start, end) = (interval.start, interval.end)
        return fetch(#Predicate { $0.start >= start && $0.start < end }) { $0.start >= start && $0.start < end }
    }

    /// Everything, oldest first.
    func allEntries() -> [PeriodEntry] { fetch(nil) }

    /// Totals for the day or week that contains `date`.
    func report(_ span: StatisticsSpan, containing date: Date, completedOnly: Bool = false, calendar: Calendar = .autoupdatingCurrent) -> StatisticsReport {
        StatisticsReport(
            entries(in: span.interval(containing: date, calendar: calendar)),
            span: span, containing: date, completedOnly: completedOnly, calendar: calendar)
    }

    var count: Int {
        _ = revision
        guard let container else { return unsaved.count }
        let waiting = unsaved.map(\.id)
        let saved = FetchDescriptor<StoredPeriod>(predicate: #Predicate { !waiting.contains($0.id) })
        return waiting.count + ((try? ModelContext(container).fetchCount(saved)) ?? 0)
    }

    var hasHistory: Bool { !unsaved.isEmpty || !fetchSaved(nil, limit: 1).isEmpty }

    func csv(timeZone: TimeZone = .autoupdatingCurrent) -> StatisticsCSV { StatisticsCSV(allEntries(), timeZone: timeZone) }

    private func fetch(_ predicate: Predicate<StoredPeriod>?, unsaved isWanted: (PeriodEntry) -> Bool = { _ in true }) -> [PeriodEntry] {
        // Between a save and hearing about it, a period is in both places.
        let waiting = Set(unsaved.map(\.id))
        let saved = fetchSaved(predicate).filter { !waiting.contains($0.id) }.compactMap(\.entry)
        return (saved + unsaved.map { PeriodEntry($0.activity) }.filter(isWanted)).sorted { $0.start < $1.start }
    }

    private func fetchSaved(_ predicate: Predicate<StoredPeriod>?, limit: Int? = nil) -> [StoredPeriod] {
        _ = revision
        guard let container else { return [] }
        do {
            var request = FetchDescriptor(predicate: predicate, sortBy: [SortDescriptor(\.start)])
            request.fetchLimit = limit
            return try ModelContext(container).fetch(request)
        } catch {
            // Views read while drawing, when state must not change.
            Task { if problem == nil { problem = .cannotRead } }
            return []
        }
    }

    // MARK: Opening

    private static func container(_ configuration: ModelConfiguration) throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: StatisticsSchemaV1.self), migrationPlan: StatisticsMigrationPlan.self,
            configurations: configuration)
    }

    private static func open(_ file: URL) -> ModelContainer? {
        let files = FileManager.default
        if files.fileExists(atPath: file.path) {
            guard files.isWritableFile(atPath: file.path), isSound(file) else { return nil }
        } else {
            let folder = file.deletingLastPathComponent()
            try? files.createDirectory(at: folder, withIntermediateDirectories: true)
            guard files.isWritableFile(atPath: folder.path) else { return nil }
        }
        // A full address and no iCloud, so SwiftData never picks its shared default place.
        return try? container(ModelConfiguration(url: file, cloudKitDatabase: .none))
    }

    /// Checks the file without writing to it. SwiftData opens for writing at once, and can open a file
    /// that is damaged further in.
    private static func isSound(_ file: URL) -> Bool {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return false }
        sqlite3_busy_timeout(database, 1000)
        // Another program's database has tables, but not the one Core Data keeps.
        return firstValue("PRAGMA quick_check(1)", in: database) == "ok"
            && firstValue("SELECT count(*) = 0 OR sum(name = 'Z_METADATA') > 0 FROM sqlite_master", in: database) == "1"
    }

    private static func firstValue(_ query: String, in database: OpaquePointer?) -> String? {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: text)
    }
}
