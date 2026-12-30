import Foundation
import HourglassCore

/// Wording of times and dates in the statistics window.
enum StatisticsText {
    /// `1 hr 25 min`, to the nearest minute.
    static func duration(_ duration: Duration) -> String {
        let minutes = wholeMinutes(duration)
        if minutes == 0 { return duration > .zero ? "Under 1 min" : "0 min" }
        let (hours, rest) = minutes.quotientAndRemainder(dividingBy: 60)
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
    }

    /// The same in full words, for VoiceOver.
    static func spokenDuration(_ duration: Duration, locale: Locale) -> String {
        Duration.seconds(60 * wholeMinutes(duration))
            .formatted(.units(allowed: [.hours, .minutes], width: .wide, zeroValueUnits: .hide).locale(locale))
    }

    static func sessions(_ count: Int) -> String { count == 1 ? "1 session" : "\(count) sessions" }

    static func resetWarning(count: Int, fileIsUnreadable: Bool) -> String {
        let what = count == 1 ? "the 1 session or break" : "all \(count) sessions and breaks"
        let warning = "This deletes \(what) Hourglass has recorded, on every day. You can’t undo this."
        return fileIsUnreadable ? warning + " The file that couldn’t be opened isn’t affected." : warning
    }

    /// Shown when a day or week has nothing in it.
    static func emptyMessage(span: StatisticsSpan, isCurrent: Bool, allSkipped: Bool) -> String {
        let place = switch (span, isCurrent) {
        case (.day, true): "today"
        case (.day, false): "on this day"
        case (.week, true): "this week"
        case (.week, false): "in this week"
        }
        return allSkipped ? "Everything \(place) was skipped." : "There are no sessions or breaks \(place)."
    }

    static func title(_ interval: DateInterval, span: StatisticsSpan, calendar: Calendar) -> String {
        if span == .day { return dateStyle(calendar).weekday(.wide).day().month(.wide).year().format(interval.start) }
        // The last moment of the week, so the title does not name the day after it.
        return range(interval.start..<interval.end.addingTimeInterval(-1), .interval.day().month(.wide).year(), calendar)
    }

    static func barTitle(_ interval: DateInterval, span: StatisticsSpan, calendar: Calendar) -> String {
        if span == .week { return dateStyle(calendar).weekday(.wide).day().month(.abbreviated).format(interval.start) }
        return "Started " + range(interval.start..<interval.end, .interval.hour(), calendar)
    }

    static func axisLabel(_ interval: DateInterval, span: StatisticsSpan, calendar: Calendar) -> String {
        span == .day
            ? dateStyle(calendar).hour().format(interval.start)
            : dateStyle(calendar).weekday(.abbreviated).day().format(interval.start)
    }

    /// Steps for the time axis that fall on familiar lengths, from zero to at least `longest`.
    static func axisMinutes(upTo longest: Duration) -> [Int] {
        let needed = max(1, Int((longest / .seconds(60)).rounded(.up)))
        let step = [5, 10, 15, 30, 60, 120, 180, 240, 360].first { $0 * 4 >= needed }
            ?? (needed + 1439) / 1440 * 360
        return Array(stride(from: 0, through: (needed + step - 1) / step * step, by: step))
    }

    private static func wholeMinutes(_ duration: Duration) -> Int { Int((duration / .seconds(60)).rounded()) }

    private static func dateStyle(_ calendar: Calendar) -> Date.FormatStyle {
        Date.FormatStyle(locale: calendar.locale ?? .autoupdatingCurrent, calendar: calendar, timeZone: calendar.timeZone)
    }

    private static func range(_ dates: Range<Date>, _ style: Date.IntervalFormatStyle, _ calendar: Calendar) -> String {
        var style = style
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        style.locale = calendar.locale ?? .autoupdatingCurrent
        return style.format(dates)
    }
}
