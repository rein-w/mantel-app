import Foundation
import Testing
@testable import HourglassCore

struct TypedTimeTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Australia/Sydney")!
        calendar.locale = Locale(identifier: "en_AU")
        return calendar
    }()
    private func at(_ hour: Int, _ minute: Int = 0, _ second: Int = 0, day: Int = 10, month: Int = 6) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute, second: second))!
    }
    private func read(_ text: String, _ now: Date? = nil) -> TypedTime? { TypedTime(text, now: now ?? at(14, 13), calendar: calendar) }

    @Test(arguments: [
        ("25", 1500), ("90s", 90), ("25m", 1500), ("1h 30m", 5400), ("1h30m", 5400), ("1.5h", 5400), ("1,5h", 5400), ("5:30", 330), ("1:30:00", 5400),
        ("90:00", 5400), ("0.5", 30), ("1h30", 5400), ("1h 30", 5400), ("5m30", 330), ("2 hours", 7200), ("10 minutes", 600), ("1 HR 5 Mins", 3900),
        ("1", 60), ("1s", 1), ("24h", 86_400), ("1440", 86_400), ("  25  ", 1500), ("1h 1m 1s", 3661),
        ("1 hour and 30 minutes", 5400), ("1 hour, 30 minutes", 5400), ("1h & 5m", 3900), ("1:30 hours", 5400), ("5:30 min", 330), ("1:30h", 5400),
    ]) func readsLengths(text: String, seconds: Int) {
        let time = read(text)
        #expect(time?.length == .seconds(seconds) && time?.name == "" && time?.isClockTime == false)
    }

    @Test(arguments: [
        ("12 laundry", 720, "laundry"), ("12  hang   laundry", 720, "hang laundry"), ("5 muffins", 300, "muffins"), ("3 amigos", 180, "amigos"),
        ("5 stretches", 300, "stretches"), ("1h 30m call Sam", 5400, "call Sam"), ("10m 2 eggs", 600, "2 eggs"), ("25 5k run", 1500, "5k run"),
        ("5:30 tea", 330, "tea"), ("12, tea", 720, "tea"), ("12 - tea", 720, "tea"), ("10 🍝", 600, "🍝"), ("10 and then tea", 600, "and then tea"), ("5 mint tea", 300, "mint tea"), ("20 hourly check", 1200, "hourly check"), ("1h30 roast", 5400, "roast"),
    ]) func readsNames(text: String, seconds: Int, name: String) {
        #expect(read(text)?.length == .seconds(seconds) && read(text)?.name == name)
    }

    @Test(arguments: [
        ("3pm", 47), ("3:15 pm", 62), ("3.15pm", 62), ("at 15:00", 47), ("until 15:00", 47), ("at 3", 47), ("At 3 PM", 47), ("3 p.m.", 47), ("3 p.m", 47),
        ("2pm", 1427), ("2:13pm", 1440), ("12am", 587), ("12pm", 1307), ("at 0:30", 617), ("at 2", 707),
    ]) func readsTimesOfDay(text: String, minutes: Int) {
        #expect(read(text)?.length == .seconds(minutes * 60) && read(text)?.isClockTime == true)
    }

    @Test func aTimeOfDayIsExactAndMayHaveAName() {
        let time = read("3pm call Sam", at(14, 59, 30))
        #expect(time?.length == .seconds(30) && time?.name == "call Sam")
    }

    @Test(arguments: [
        "", " ", "laundry", "0", "0s", "0:00", "-5", "25h", "1441", "24:00:01", "5:3", "5:75", "1:75:00", "10 30", "10m 3h", "1m 2m", "5x", "5.", "1.5.2", "1,000",
        "13pm", "0am", "at 25", "at 24:00", "at 3:75", "at 3:5", "at", "3:75pm", "999999999999999999999", "25%", "٢٥", "h", "1:2:3", "12laundry",
        "1 1/2 hours", "2 and a half hours", "10 and 5 tea", "3pm tomorrow", "at 9 tomorrow", "25 2h walk", "1:30:00 hours", "5:30 2 min",
    ]) func refusesEverythingElse(text: String) {
        #expect(read(text) == nil, "\(text)")
    }

    /// In Sydney the clocks go back an hour on 5 April 2026 and forward on 4 October.
    @Test func staysRightWhenTheClocksChange() {
        #expect(read("3am", at(23, 0, day: 4, month: 4))?.length == .seconds(5 * 3600))
        #expect(read("4am", at(23, 0, day: 3, month: 10))?.length == .seconds(4 * 3600))
        #expect(read("3pm", at(15, 0, 1, day: 4, month: 4)) != nil, "The longest wait is a little over 24 hours")
    }

    @Test func aVeryLongNameIsCut() { #expect(read("5 " + String(repeating: "a", count: 5000))?.name.count == 100) }
}
