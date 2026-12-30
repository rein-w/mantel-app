import Foundation
import HourglassCore
import SwiftData

/// The saved format. To change it, add a V2 with its own model and a stage in the plan; never edit V1.
enum StatisticsSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [StoredPeriod.self] }

    @Model
    final class StoredPeriod {
        #Index<StoredPeriod>([\.start])

        @Attribute(.unique) var id: UUID
        /// `Period.storedName`
        var kind: String
        var plannedSeconds: Double
        var elapsedSeconds: Double
        var start: Date
        var end: Date
        var wasSkipped: Bool

        init(id: UUID = UUID(), kind: String, plannedSeconds: Double, elapsedSeconds: Double, start: Date, end: Date, wasSkipped: Bool) {
            self.id = id
            self.kind = kind
            self.plannedSeconds = plannedSeconds
            self.elapsedSeconds = elapsedSeconds
            self.start = start
            self.end = end
            self.wasSkipped = wasSkipped
        }
    }
}

enum StatisticsMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [StatisticsSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

typealias StoredPeriod = StatisticsSchemaV1.StoredPeriod

extension Period {
    /// Written to disk, so these must never change, unlike `title`.
    var storedName: String {
        switch self {
        case .session: "session"
        case .shortBreak: "shortBreak"
        case .longBreak: "longBreak"
        }
    }

    init?(storedName: String) {
        guard let period = Self.allCases.first(where: { $0.storedName == storedName }) else { return nil }
        self = period
    }
}

extension StoredPeriod {
    convenience init(_ activity: ActivityRecord, id: UUID) {
        self.init(
            id: id, kind: activity.period.storedName, plannedSeconds: activity.plannedLength / .seconds(1),
            elapsedSeconds: activity.elapsed / .seconds(1), start: activity.startedAt, end: activity.endedAt,
            wasSkipped: activity.wasSkipped)
    }

    var entry: PeriodEntry? {
        guard let period = Period(storedName: kind) else { return nil }
        return PeriodEntry(
            kind: period, planned: .seconds(plannedSeconds), elapsed: .seconds(elapsedSeconds),
            start: start, end: end, wasSkipped: wasSkipped)
    }
}
