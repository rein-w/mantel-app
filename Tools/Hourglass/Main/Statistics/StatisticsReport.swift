import Foundation
import HourglassCore

/// A recorded period as the statistics window uses it.
struct PeriodEntry: Sendable, Equatable {
    var kind: Period
    var planned: Duration
    var elapsed: Duration
    var start: Date
    var end: Date
    var wasSkipped: Bool
}

extension PeriodEntry {
    init(_ activity: ActivityRecord) {
        self.init(
            kind: activity.period, planned: activity.plannedLength, elapsed: activity.elapsed,
            start: activity.startedAt, end: activity.endedAt, wasSkipped: activity.wasSkipped)
    }
}

/// What the window shows at once.
enum StatisticsSpan: String, CaseIterable, Sendable {
    case day, week

    func interval(containing date: Date, calendar: Calendar) -> DateInterval {
        calendar.dateInterval(of: self == .day ? .day : .weekOfYear, for: date) ?? DateInterval(start: date, duration: 86_400)
    }
}

/// Totals and bars for one day or week. Time counts where the period started, even if it ran past midnight.
struct StatisticsReport: Sendable, Equatable {
    struct Totals: Sendable, Equatable {
        var focus = Duration.zero
        var breaks = Duration.zero
        var sessionsCompleted = 0

        var all: Duration { focus + breaks }

        mutating func add(_ entry: PeriodEntry) {
            if entry.kind == .session {
                focus += entry.elapsed
                if !entry.wasSkipped { sessionsCompleted += 1 }
            } else {
                breaks += entry.elapsed
            }
        }
    }

    /// One bar: an hour of a day, or a day of a week.
    struct Bar: Sendable, Equatable, Identifiable {
        let id: Int
        let interval: DateInterval
        var totals = Totals()
    }

    let span: StatisticsSpan
    let interval: DateInterval
    private(set) var bars: [Bar]
    private(set) var totals = Totals()
    private(set) var isEmpty = true
    /// Periods left out by `completedOnly`.
    private(set) var hiddenCount = 0

    init(_ entries: [PeriodEntry], span: StatisticsSpan, containing date: Date, completedOnly: Bool, calendar: Calendar) {
        self.span = span
        interval = span.interval(containing: date, calendar: calendar)
        bars = Self.split(interval, by: span == .day ? .hour : .day, calendar: calendar)
            .enumerated().map { Bar(id: $0.offset, interval: $0.element) }
        for entry in entries {
            // The end of a DateInterval counts as inside it, but belongs to the next one here.
            guard let index = bars.firstIndex(where: { $0.interval.start <= entry.start && entry.start < $0.interval.end }) else { continue }
            if completedOnly, entry.wasSkipped { hiddenCount += 1; continue }
            bars[index].totals.add(entry)
            totals.add(entry)
            isEmpty = false
        }
    }

    /// Follows the calendar rather than counting to 24, because days with a clock change have 23 or 25 hours.
    private static func split(_ whole: DateInterval, by unit: Calendar.Component, calendar: Calendar) -> [DateInterval] {
        var parts: [DateInterval] = []
        var start = whole.start
        while start < whole.end {
            var end = calendar.dateInterval(of: unit, for: start)?.end ?? whole.end
            if end <= start { end = start.addingTimeInterval(3600) }
            end = min(end, whole.end)
            parts.append(DateInterval(start: start, end: end))
            start = end
        }
        return parts
    }
}

/// Which day or week is showing. Follows today until the person moves away from it.
struct StatisticsPosition: Equatable, Sendable {
    var span = StatisticsSpan.day
    var now: Date
    /// Nil while following today.
    private var chosen: Date?

    init(span: StatisticsSpan = .day, now: Date) {
        self.span = span
        self.now = now
    }

    /// Never later than now, even if the clock was set back.
    var date: Date { min(chosen ?? now, now) }

    func isCurrent(_ calendar: Calendar) -> Bool { interval(calendar).end > now }

    func interval(_ calendar: Calendar) -> DateInterval { span.interval(containing: date, calendar: calendar) }

    mutating func goBack(_ calendar: Calendar) {
        chosen = interval(calendar).start.addingTimeInterval(-1)
    }

    mutating func goForward(_ calendar: Calendar) {
        guard !isCurrent(calendar) else { return }
        chosen = interval(calendar).end
        if isCurrent(calendar) { chosen = nil }
    }

    mutating func goToToday() { chosen = nil }
}
