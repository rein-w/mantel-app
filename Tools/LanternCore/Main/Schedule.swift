import Foundation

public enum Phase: String, Codable, CaseIterable, Sendable, Identifiable {
    case day, sunset, bedtime
    public var id: Self { self }
    public var title: String {
        switch self {
        case .day: "Daytime"
        case .sunset: "Sunset"
        case .bedtime: "Bedtime"
        }
    }
}

/// Everything that decides how the screen looks at a given time. Clock times are minutes after midnight.
public struct ScheduleSettings: Codable, Equatable, Sendable {
    public enum SunsetStart: Codable, Hashable, Sendable {
        /// Minutes before (negative) or after the sun sets.
        case sun(offset: Int)
        case clock(Int)
    }

    public var day = Tone(kelvin: 6500)
    public var sunset = Tone(kelvin: 3400)
    public var bedtime = Tone(kelvin: 1900, brightness: 0.8)
    public var wakeTime = 8 * 60
    /// Used on Saturday and Sunday when set.
    public var weekendWakeTime: Int?
    public var sunsetStart = SunsetStart.sun(offset: 0)
    public var bedtimeStart = 23 * 60
    public var fadeSeconds = 1200.0
    public var place: Place

    public init(place: Place) { self.place = place }

    public subscript(phase: Phase) -> Tone {
        get {
            switch phase {
            case .day: day
            case .sunset: sunset
            case .bedtime: bedtime
            }
        }
        set {
            switch phase {
            case .day: day = newValue
            case .sunset: sunset = newValue
            case .bedtime: bedtime = newValue
            }
        }
    }
}

public struct PhaseStart: Equatable, Sendable {
    public var date: Date
    public var phase: Phase
}

/// What the schedule says about one moment.
public struct Moment: Equatable, Sendable {
    public var phase: Phase
    public var tone: Tone
    public var isFading: Bool
    public var next: PhaseStart
}

public struct Schedule: Sendable {
    public var settings: ScheduleSettings
    public var calendar: Calendar

    public init(_ settings: ScheduleSettings, calendar: Calendar = .current) {
        self.settings = settings
        self.calendar = calendar
    }

    /// Phase starts from the day before `date` to two days after, in order.
    public func starts(around date: Date) -> [PhaseStart] {
        let today = calendar.startOfDay(for: date)
        let days = (-2...3).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        var result: [PhaseStart] = []
        for (day, following) in zip(days, days.dropFirst()) {
            let wake = wakeTime(on: day), nextWake = wakeTime(on: following)
            let bed = time(settings.bedtimeStart, on: day, after: wake)
            var evening: Date?
            switch settings.sunsetStart {
            case .clock(let minutes):
                evening = time(minutes, on: day, after: wake)
            case .sun(let offset):
                switch SunTimes.on(day, at: settings.place, calendar: calendar) {
                // A sunset that has already passed means waking up in the dark.
                case .normal(_, let set): evening = max(wake, set.addingTimeInterval(Double(offset) * 60))
                case .alwaysUp: evening = nil
                case .alwaysDown: evening = wake
                }
            }
            if evening != wake { result.append(PhaseStart(date: wake, phase: .day)) }
            // Bedtime wins when the sun is still up, and a phase never runs past the next wake time.
            if let evening, evening < min(bed, nextWake) { result.append(PhaseStart(date: evening, phase: .sunset)) }
            if bed < nextWake { result.append(PhaseStart(date: bed, phase: .bedtime)) }
        }
        return result
    }

    public func moment(at date: Date) -> Moment { moment(at: date, in: starts(around: date)) }

    /// For many moments close together: `starts` comes from `starts(around:)` for a nearby date.
    public func moment(at date: Date, in starts: [PhaseStart]) -> Moment {
        let index = starts.lastIndex { $0.date <= date } ?? 0
        // Walk forward so a phase shorter than the fade still changes smoothly.
        var from = settings[starts[0].phase], current = starts[0]
        for start in starts[1...index] {
            from = tone(from: from, start: current, at: start.date)
            current = start
        }
        let next = starts.indices.contains(index + 1) ? starts[index + 1]
            : PhaseStart(date: date.addingTimeInterval(3600), phase: current.phase)
        let fading = date.timeIntervalSince(current.date) < settings.fadeSeconds && from != settings[current.phase]
        return Moment(phase: current.phase, tone: tone(from: from, start: current, at: date), isFading: fading, next: next)
    }

    private func tone(from: Tone, start: PhaseStart, at date: Date) -> Tone {
        let progress = settings.fadeSeconds > 0 ? date.timeIntervalSince(start.date) / settings.fadeSeconds : 1
        return from.mixed(with: settings[start.phase], amount: progress)
    }

    private func wakeTime(on day: Date) -> Date {
        let weekend = calendar.isDateInWeekend(day) ? settings.weekendWakeTime : nil
        return time(weekend ?? settings.wakeTime, on: day)
    }

    /// The clock time on `day`, or on the following day when it has to come after `earliest`.
    private func time(_ minutes: Int, on day: Date, after earliest: Date? = nil) -> Date {
        func at(_ day: Date) -> Date {
            calendar.date(bySettingHour: minutes / 60 % 24, minute: minutes % 60, second: 0, of: day) ?? day
        }
        let date = at(day)
        guard let earliest, date <= earliest, let tomorrow = calendar.date(byAdding: .day, value: 1, to: day) else { return date }
        return at(tomorrow)
    }
}
