import Foundation
import HourglassCore

/// What is said about the simple timer, in one place.
struct CountdownWords {
    let state: Countdown
    /// Now.
    let date: Date
    var calendar = Calendar.current, locale = Locale.current

    init(_ state: Countdown, date: Date) {
        self.state = state
        self.date = date
    }

    /// In the middle of a sentence.
    var name: String { state.name.isEmpty ? "timer" : state.name }
    var title: String { name.capitalizedFirst }
    var done: String { "\(title) is done" }

    /// “Laundry, ends at 3:05 pm”, with the part that must always be seen apart.
    func under(_ end: Date?) -> (name: String, end: String) {
        if state.isPaused { return (state.name.isEmpty ? "Paused" : "Paused, \(state.name)", "") }
        guard let end else { return (title, "") }
        return state.name.isEmpty ? ("", "Ends \(at(end))") : (title, ", ends \(at(end))")
    }

    /// “12 min, ended at 3:05 pm”.
    func ended(_ end: Date?) -> String { ([state.length.lengthText] + [end.map { "ended \(at($0))" }].compactMap(\.self)).joined(separator: ", ") }

    func endedAgo(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        let ago = minutes < 60 ? "\(minutes) min" : minutes < 48 * 60 ? Duration.seconds(minutes * 60).lengthText : "\(minutes / 1440) days"
        return "\(state.length.lengthText), ended \(ago) ago"
    }

    /// How a typed time was understood.
    func understood(_ entry: TypedTime) -> String {
        // The seconds of a wait until 3 pm would only flicker.
        let length = entry.isClockTime && entry.length >= .seconds(60) ? .seconds((entry.length / .seconds(60)).rounded(.up) * 60) : entry.length
        return "\(length.lengthText), ends \(at(date + entry.length / .seconds(1)))"
    }

    /// “at 3:05 pm”, with the day if it isn't today.
    private func at(_ moment: Date) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar)
        style.timeZone = calendar.timeZone
        let time = "at \(moment.formatted(style))"
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: moment)).day ?? 0
        switch days {
        case 0: return time
        case 1: return "tomorrow \(time)"
        case -1: return "yesterday \(time)"
        default:
            var day = Date.FormatStyle(locale: locale, calendar: calendar).day().month()
            day.timeZone = calendar.timeZone
            return "on \(moment.formatted(day)) \(time)"
        }
    }
}

extension CountdownModel {
    var words: CountdownWords { CountdownWords(state, date: date) }
}
