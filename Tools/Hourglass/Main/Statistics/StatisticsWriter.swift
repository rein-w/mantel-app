import Foundation
import HourglassCore
import SwiftData

/// A period not yet known to be on disk. Its id stays the same, so trying again cannot save it twice.
struct UnsavedPeriod: Sendable, Identifiable {
    let id = UUID()
    let activity: ActivityRecord
}

/// Writes away from the main thread, because another program can keep the file locked for as long as it likes.
actor StatisticsWriter {
    private let container: ModelContainer

    init(_ container: ModelContainer) { self.container = container }

    func save(_ periods: [UnsavedPeriod]) throws {
        let context = newContext()
        for period in periods { context.insert(StoredPeriod(period.activity, id: period.id)) }
        try context.save()
    }

    func deleteAll() throws {
        let context = newContext()
        for period in try context.fetch(FetchDescriptor<StoredPeriod>()) { context.delete(period) }
        try context.save()
    }

    /// A new one each time, so nothing is left over from a save that failed.
    private func newContext() -> ModelContext {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }
}
