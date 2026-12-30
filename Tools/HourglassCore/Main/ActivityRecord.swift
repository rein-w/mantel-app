import Foundation

/// One period the person spent time on, for statistics.
public struct ActivityRecord: Sendable, Equatable {
    public let period: Period
    public let plannedLength: Duration
    /// Time spent, without pauses, including any time past zero.
    public let elapsed: Duration
    public let startedAt: Date
    public let endedAt: Date
    public let wasSkipped: Bool

    public init(period: Period, plannedLength: Duration, elapsed: Duration, startedAt: Date, endedAt: Date, wasSkipped: Bool) {
        self.period = period
        self.plannedLength = plannedLength
        self.elapsed = elapsed
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.wasSkipped = wasSkipped
    }
}
