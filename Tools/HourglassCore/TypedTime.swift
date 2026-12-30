import Foundation

/// A time as people type it, such as “25”, “1h 30m” or “3pm”, with a name after it if they like.
public struct TypedTime: Sendable, Equatable {
    public let length: Duration
    public let name: String
    /// It was a time of day, so the length depends on when it is read.
    public let isClockTime: Bool

    /// Nil for anything that isn't a time from 1 second to 24 hours.
    public init?(_ text: String, now: Date, calendar: Calendar) {
        let text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if let (hours, rest) = Self.timeOfDay(text) {
            guard let name = Self.name(rest), let length = Self.untilNext(hours, after: now, calendar) else { return nil }
            self.init(length: length, name: name, isClockTime: true)
        } else {
            guard let (seconds, rest) = Self.colons(text) ?? Self.units(text) ?? Self.plainMinutes(text),
                  (1...86_400).contains(seconds.rounded()), let name = Self.name(rest) else { return nil }
            self.init(length: .seconds(Int(seconds.rounded())), name: name, isClockTime: false)
        }
    }

    private init(length: Duration, name: String, isClockTime: Bool) {
        self.length = length
        self.name = name
        self.isClockTime = isClockTime
    }

    // MARK: Forms

    private typealias Found = (seconds: Double, rest: Substring)

    /// “3pm”, “3:15 pm”, “at 15:00”. Gives the moments of the day it could mean, in minutes.
    private static func timeOfDay(_ text: String) -> (minutes: [Int], rest: Substring)? {
        guard let match = text.prefixMatch(of: /(at |until )?([0-9]{1,2})(?:[:.]([0-9]{2}))? ?([ap]\.m\.?(?!\p{L})|(?:am|pm)(?!\p{L}))?/.ignoresCase()),
              match.1 != nil || match.4 != nil else { return nil }
        let rest = text[match.range.upperBound...]
        let minute = match.3.flatMap { Int($0) } ?? 0
        guard let hour = Int(match.2), minute < 60 else { return ([], rest) }
        if let half = match.4 {
            guard (1...12).contains(hour) else { return ([], rest) }
            return ([(hour % 12 + (half.lowercased().hasPrefix("p") ? 12 : 0)) * 60 + minute], rest)
        }
        guard hour < 24 else { return ([], rest) }
        // “at 3” is whichever 3 o'clock comes first.
        return (((1...12).contains(hour) ? [hour % 12, hour % 12 + 12] : [hour]).map { $0 * 60 + minute }, rest)
    }

    /// “5:30” is minutes and seconds, “1:30:00” hours, minutes and seconds.
    private static func colons(_ text: String) -> Found? {
        guard let match = text.prefixMatch(of: /([0-9]{1,4}):([0-9]{2})(?::([0-9]{2}))?/),
              let first = Double(match.1), let second = Double(match.2), second < 60 else { return nil }
        let rest = text[match.range.upperBound...]
        guard let last = match.3 else {
            // “1:30 hours” says itself what it means.
            if let unit = rest.prefixMatch(of: /\ ?(hours|hour|hrs|hr|h|minutes|minute|mins|min|m)(?!\p{L})/.ignoresCase()) {
                let isHours = unit.1.lowercased().hasPrefix("h")
                return ((first * 60 + second) * (isHours ? 60 : 1), rest[unit.range.upperBound...])
            }
            return (first * 60 + second, rest)
        }
        guard let third = Double(last), third < 60 else { return nil }
        return (first * 3600 + second * 60 + third, rest)
    }

    /// “90s”, “1h 30m”, “1.5 hours”, and “1h30”, where the last number is the next smaller unit.
    private static func units(_ text: String) -> Found? {
        let unit = /([0-9]{1,6}(?:[.,][0-9]{1,2})?) ?(hours|hour|hrs|hr|h|minutes|minute|mins|min|m|seconds|second|secs|sec|s)(?!\p{L})/.ignoresCase()
        var rest = text[...], total = 0.0, smallest = Double.infinity
        while let start = Optional(smallest.isFinite ? rest.afterJoiner : rest.trimmedStart), let match = start.prefixMatch(of: unit), let number = number(match.1) {
            let size: Double = switch match.2.lowercased().first { case "h": 3600; case "m": 60; default: 1 }
            // “10m 3h” is more likely a slip than a name.
            guard size < smallest else { return nil }
            total += number * size
            smallest = size
            rest = start[match.range.upperBound...]
        }
        guard smallest.isFinite else { return nil }
        if smallest > 1, let match = rest.trimmedStart.prefixMatch(of: /[0-9]{1,2}(?![0-9:.,])/), let number = Double(match.0), number < 60 {
            let after = rest.trimmedStart[match.range.upperBound...]
            // In “10m 2 eggs” it belongs to the name.
            if rest.first != " " || after.isEmpty { return (total + number * smallest / 60, after) }
        }
        return (total, rest)
    }

    private static func plainMinutes(_ text: String) -> Found? {
        guard let match = text.prefixMatch(of: /[0-9]{1,6}(?:[.,][0-9]{1,2})?/), let number = number(match.0) else { return nil }
        return (number * 60, text[match.range.upperBound...])
    }

    private static func number(_ text: Substring) -> Double? { Double(text.replacing(",", with: ".")) }

    // MARK: Parts

    /// What follows the time. Nil if it can't be a name, because then the time was probably read wrongly.
    private static func name(_ rest: Substring) -> String? {
        guard let first = rest.first else { return "" }
        guard " ,;-–—".contains(first) else { return nil }
        let name = rest.drop { " ,;-–—:".contains($0) }
        if name.isEmpty { return "" }
        // More of a time, in a form that isn't known. “1 1/2 hours” must not become a minute.
        let more = /(?:(?:and|&) (?:a half|[0-9])|[0-9]+ ?\/|(?:[0-9.,]+ ?)?(?:hours|hour|hrs|hr|h|minutes|minute|mins|min|m|seconds|second|secs|sec|s)(?!\p{L})|tomorrow(?!\p{L}))/.ignoresCase()
        if name.prefixMatch(of: more) != nil { return nil }
        return name.allSatisfy { $0.isNumber || $0.isPunctuation } ? nil : String(name.prefix(100))
    }

    private static func untilNext(_ minutes: [Int], after now: Date, _ calendar: Calendar) -> Duration? {
        minutes.compactMap {
            calendar.nextDate(after: now, matching: DateComponents(hour: $0 / 60, minute: $0 % 60, second: 0), matchingPolicy: .nextTime)
        }.min().map { .seconds(max(1, $0.timeIntervalSince(now))) }
    }
}

private extension Substring {
    var trimmedStart: Substring { drop { $0 == " " } }
    /// After the “and” or comma of “1 hour and 30 minutes”.
    var afterJoiner: Substring { prefixMatch(of: /,? ?(?:(?:and|&) )?/.ignoresCase()).map { self[$0.range.upperBound...] } ?? self }
}
