import Foundation
import HourglassCore
import Testing
@testable import Hourglass

private func calendar(_ zone: String = "Australia/Sydney", firstWeekday: Int = 2, locale: String = "en_AU") -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = Locale(identifier: locale)
    calendar.timeZone = TimeZone(identifier: zone)!
    calendar.firstWeekday = firstWeekday
    return calendar
}

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

private func entry(_ start: String, minutes: Double = 20, _ kind: Period = .session, skipped: Bool = false) -> PeriodEntry {
    PeriodEntry(
        kind: kind, planned: .seconds(1200), elapsed: .seconds(minutes * 60),
        start: date(start), end: date(start).addingTimeInterval(minutes * 60), wasSkipped: skipped)
}

private func report(
    _ entries: [PeriodEntry], _ span: StatisticsSpan, _ day: String, completedOnly: Bool = false, _ calendar: Calendar = calendar()
) -> StatisticsReport {
    StatisticsReport(entries, span: span, containing: date(day), completedOnly: completedOnly, calendar: calendar)
}

@Suite struct StatisticsReportTests {
    @Test func addsUpADayByHour() {
        let day = report([
            entry("2026-12-24T09:05:00+11:00"),
            entry("2026-12-24T09:30:00+11:00", minutes: 5, .shortBreak),
            entry("2026-12-24T09:40:00+11:00", minutes: 10, skipped: true),
            entry("2026-12-24T14:00:00+11:00", minutes: 15, .longBreak),
        ], .day, "2026-12-24T12:00:00+11:00")
        #expect(day.bars.count == 24)
        #expect(day.bars[9].totals == .init(focus: .seconds(1800), breaks: .seconds(300), sessionsCompleted: 1))
        #expect(day.bars[14].totals == .init(breaks: .seconds(900)))
        #expect(day.totals == .init(focus: .seconds(1800), breaks: .seconds(1200), sessionsCompleted: 1))
    }

    @Test func completedOnlyLeavesOutSkippedPeriods() {
        let entries = [
            entry("2026-12-24T09:00:00+11:00"),
            entry("2026-12-24T10:00:00+11:00", skipped: true),
            entry("2026-12-24T11:00:00+11:00", minutes: 3, .shortBreak, skipped: true),
        ]
        let shown = report(entries, .day, "2026-12-24T12:00:00+11:00", completedOnly: true)
        #expect(shown.totals == .init(focus: .seconds(1200), sessionsCompleted: 1))
        #expect(shown.hiddenCount == 2)
        #expect(report(Array(entries.dropFirst()), .day, "2026-12-24T12:00:00+11:00", completedOnly: true).isEmpty)
    }

    @Test func aPeriodPastMidnightBelongsToTheDayItStarted() {
        let entries = [entry("2026-12-24T23:50:00+11:00", minutes: 30), entry("2026-12-25T00:00:00+11:00", minutes: 7)]
        let before = report(entries, .day, "2026-12-24T12:00:00+11:00")
        #expect(before.totals.focus == .seconds(1800))
        #expect(before.bars[23].totals.focus == .seconds(1800))
        #expect(report(entries, .day, "2026-12-25T12:00:00+11:00").totals.focus == .seconds(420))
    }

    /// 20 December 2026 is a Sunday.
    @Test(arguments: [(1, "2026-12-20T00:00:00+11:00", 0), (2, "2026-12-14T00:00:00+11:00", 6)])
    func weeksStartOnThePersonsFirstDay(firstWeekday: Int, start: String, sundayBar: Int) {
        let week = report([entry("2026-12-20T09:00:00+11:00")], .week, "2026-12-20T12:00:00+11:00", calendar(firstWeekday: firstWeekday))
        #expect(week.interval.start == date(start))
        #expect(week.bars.count == 7)
        #expect(week.bars.firstIndex { $0.totals.focus > .zero } == sundayBar)
    }

    @Test func theDayDependsOnTheTimeZone() {
        let late = [entry("2026-12-24T22:00:00Z")]
        #expect(report(late, .day, "2026-12-24T22:00:00Z", calendar("Australia/Sydney")).bars[9].totals.focus == .seconds(1200))
        #expect(report(late, .day, "2026-12-24T22:00:00Z", calendar("America/New_York")).bars[17].totals.focus == .seconds(1200))
    }

    /// Sydney clocks go forward on 4 October 2026 and back on 5 April 2026.
    @Test func daysWithAClockChangeKeepEveryHour() {
        let short = report([entry("2026-10-04T03:10:00+11:00"), entry("2026-10-04T23:50:00+11:00")], .day, "2026-10-04T12:00:00+11:00")
        #expect(short.bars.count == 23)
        #expect(short.bars[2].totals.focus == .seconds(1200))
        #expect(short.totals.sessionsCompleted == 2)

        let long = report([entry("2026-04-05T02:10:00+11:00"), entry("2026-04-05T02:10:00+10:00")], .day, "2026-04-05T12:00:00+10:00")
        #expect(long.bars.count == 25)
        #expect(long.bars.filter { $0.totals.focus > .zero }.map(\.id) == [2, 3])

        let week = report([entry("2026-04-05T23:30:00+10:00")], .week, "2026-04-05T12:00:00+10:00")
        #expect(week.bars.count == 7)
        #expect(week.bars[6].interval.duration == 25 * 3600)
        #expect(week.bars[6].totals.focus == .seconds(1200))
    }

    /// Lord Howe Island moves its clocks by half an hour; Santiago skips midnight itself.
    @Test(arguments: [("Australia/Lord_Howe", "2026-04-05T03:00:00Z", 24.5), ("America/Santiago", "2026-09-06T15:00:00Z", 23)])
    func unusualClockChangesLeaveNoGaps(zone: String, day: String, hours: Double) {
        let bars = report([], .day, day, calendar(zone)).bars
        #expect(bars.reduce(0) { $0 + $1.interval.duration } == hours * 3600)
        #expect(zip(bars, bars.dropFirst()).allSatisfy { $0.interval.end == $1.interval.start })
    }
}

@Suite struct StatisticsPositionTests {
    private let sydney = calendar()

    @Test func movesByDayAndStopsAtToday() {
        var position = StatisticsPosition(now: date("2026-10-05T00:30:00+11:00"))
        position.goForward(sydney)
        #expect(position.isCurrent(sydney))
        position.goBack(sydney)
        #expect(position.interval(sydney).start == date("2026-10-04T00:00:00+10:00"))
        position.goBack(sydney)
        #expect(position.interval(sydney).start == date("2026-10-03T00:00:00+10:00"))
        position.goForward(sydney)
        #expect(!position.isCurrent(sydney))
        position.goForward(sydney)
        #expect(position.isCurrent(sydney))
        position.goForward(sydney)
        #expect(position.interval(sydney).start == date("2026-10-05T00:00:00+11:00"))
    }

    @Test func movesByWeek() {
        var position = StatisticsPosition(span: .week, now: date("2026-12-24T12:00:00+11:00"))
        position.goBack(sydney)
        #expect(position.interval(sydney).start == date("2026-12-14T00:00:00+11:00"))
        position.goForward(sydney)
        #expect(position.interval(sydney).start == date("2026-12-21T00:00:00+11:00"))
        #expect(position.isCurrent(sydney))
    }

    @Test func todayFollowsMidnightButAChosenDayStays() {
        let nextDay = date("2026-12-25T00:00:00+11:00")
        var today = StatisticsPosition(now: date("2026-12-24T23:59:00+11:00"))
        var earlier = today
        earlier.goBack(sydney)
        var returned = earlier
        returned.goForward(sydney)
        today.now = nextDay; earlier.now = nextDay; returned.now = nextDay
        #expect(today.interval(sydney).start == nextDay)
        #expect(returned.interval(sydney).start == nextDay)
        #expect(earlier.interval(sydney).start == date("2026-12-23T00:00:00+11:00"))
        earlier.goToToday()
        #expect(earlier.interval(sydney).start == nextDay)
    }
}

@Suite struct StatisticsTextTests {
    @Test(arguments: [
        (0.0, "0 min"), (20, "Under 1 min"), (30, "1 min"), (1500, "25 min"), (3599, "1 hr"), (3600, "1 hr"),
        (5100, "1 hr 25 min"), (90_000, "25 hr"),
    ])
    func durations(seconds: Double, text: String) {
        #expect(StatisticsText.duration(.seconds(seconds)) == text)
    }

    @Test(arguments: [(0, 5), (18, 20), (20, 20), (61, 90), (240, 240), (600, 720), (3000, 3240)])
    func axisReachesTheLongestBar(longest: Int, top: Int) {
        let steps = StatisticsText.axisMinutes(upTo: .seconds(longest * 60))
        #expect(steps.first == 0)
        #expect(steps.last == top)
        #expect(steps.count <= 5 && steps.count >= 2)
    }

    @Test func aWeekTitleEndsOnItsLastDay() {
        let sydney = calendar()
        let week = StatisticsSpan.week.interval(containing: date("2026-12-24T12:00:00+11:00"), calendar: sydney)
        let title = StatisticsText.title(week, span: .week, calendar: sydney)
        #expect(title.contains("21") && title.contains("27") && !title.contains("28"))
    }
}

@Suite struct StatisticsCSVTests {
    @Test func writesOneRowPerPeriod() {
        let text = StatisticsCSV.text([
            entry("2026-12-24T09:05:00+11:00"),
            entry("2026-07-01T09:00:00+10:00", minutes: 1.25, .shortBreak, skipped: true),
        ], timeZone: TimeZone(identifier: "Australia/Sydney")!)
        #expect(text == """
            Start,End,Kind,Planned minutes,Elapsed minutes,Skipped\r
            2026-12-24T09:05:00+11:00,2026-12-24T09:25:00+11:00,Session,20,20,no\r
            2026-07-01T09:00:00+10:00,2026-07-01T09:01:15+10:00,Short Break,20,1.25,yes\r\n
            """)
    }

    @Test(arguments: [
        ("plain", "plain"), ("a,b", "\"a,b\""), ("say \"hi\"", "\"say \"\"hi\"\"\""), ("two\nlines", "\"two\nlines\""),
        ("two\r\nlines", "\"two\r\nlines\""),
    ])
    func quotesOnlyWhatNeedsIt(value: String, field: String) {
        #expect(StatisticsCSV.field(value) == field)
    }
}
