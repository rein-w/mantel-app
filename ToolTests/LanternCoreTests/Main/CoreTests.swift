import Foundation
import Testing
@testable import LanternCore

private func calendar(_ zone: String) -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: zone)!
    return c
}
private let sydney = calendar("Australia/Sydney")
private let sydneyPlace = Place(name: "Sydney", latitude: -33.867, longitude: 151.217)

private func at(_ c: Calendar, _ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
    c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
}
private func sydneySchedule(_ change: (inout ScheduleSettings) -> Void = { _ in }) -> Schedule {
    var s = ScheduleSettings(place: sydneyPlace)
    s.day = Tone(kelvin: 4000); s.bedtime = Tone(kelvin: 1900)
    change(&s)
    return Schedule(s, calendar: sydney)
}

@Suite struct ToneTests {
    @Test(arguments: [(4000.0, 0.855, 0.685), (3400, 0.802, 0.575), (1900, 0.577, 0.228)])
    func matchesExpectedColours(kelvin: Double, green: Double, blue: Double) {
        let g = Tone(kelvin: kelvin).gains
        #expect(g.red == 1)
        #expect(abs(g.green - green) <= 0.0105)
        #expect(abs(g.blue - blue) <= 0.0105)
    }
    @Test func neutralLeavesTheScreenAlone() {
        let g = Tone.neutral.gains
        #expect(g == (1, 1, 1))
    }
    @Test func warmerAlwaysMeansLessGreenAndBlue() {
        var last = Tone(kelvin: 1000).gains
        for k in stride(from: 1050.0, through: 6500, by: 50) {
            let g = Tone(kelvin: k).gains
            #expect(g.red == 1 && g.green >= last.green && g.blue >= last.blue, "\(k)K")
            last = g
        }
    }
    @Test func badValuesAreCleaned() throws {
        #expect(Tone(kelvin: .nan, brightness: 0) == Tone(kelvin: 6500, brightness: 0.15))
        let read = try JSONDecoder().decode(Tone.self, from: Data(#"{"kelvin":1,"brightness":-4}"#.utf8))
        #expect(read == Tone(kelvin: 1000, brightness: 0.15))
    }
    @Test func strength() {
        #expect(abs(Tone(kelvin: 3400).scaledWarmth(by: 1).kelvin - 3400) < 0.001)
        #expect(Tone(kelvin: 3400).scaledWarmth(by: 1.5).kelvin < 3400)
        #expect(Tone(kelvin: 6500).scaledWarmth(by: 1.5).kelvin == 6500)
    }
}

@Suite struct SunTests {
    struct Known: Sendable { var zone: String, place: Place, day: [Int], rise: Int, set: Int }
    /// Published times, allowed to be three minutes out.
    static let known: [Known] = [
        Known(zone: "Australia/Sydney", place: sydneyPlace, day: [2026, 12, 24], rise: 343, set: 1207),
        Known(zone: "Europe/London", place: Place(name: "London", latitude: 51.507, longitude: -0.128), day: [2026, 6, 21], rise: 283, set: 1281),
        Known(zone: "America/New_York", place: Place(name: "New York", latitude: 40.713, longitude: -74.006), day: [2026, 12, 21], rise: 437, set: 992),
    ]
    @Test(arguments: known)
    func knownCities(_ k: Known) {
        let c = calendar(k.zone), start = at(c, k.day[0], k.day[1], k.day[2])
        guard case .normal(let up, let down) = SunTimes.on(start, at: k.place, calendar: c) else {
            Issue.record("no sunrise"); return
        }
        #expect(abs(up.timeIntervalSince(start) / 60 - Double(k.rise)) < 3)
        #expect(abs(down.timeIntervalSince(start) / 60 - Double(k.set)) < 3)
    }
    @Test func polar() {
        let place = Place(name: "Tromso", latitude: 69.65, longitude: 18.96), c = calendar("Europe/Oslo")
        #expect(SunTimes.on(at(c, 2026, 6, 21), at: place, calendar: c) == .alwaysUp)
        #expect(SunTimes.on(at(c, 2026, 12, 21), at: place, calendar: c) == .alwaysDown)
    }
    @Test func citiesComeFromMacOS() {
        let place = Place.matching(TimeZone(identifier: "Australia/Sydney")!)
        #expect(place.name == "Sydney")
        #expect(abs(place.latitude + 33.867) < 0.01 && abs(place.longitude - 151.217) < 0.01)
        #expect(Place.all.count > 300)
    }
}

@Suite struct ScheduleTests {
    @Test func aNormalDay() {
        let s = sydneySchedule()
        func phase(_ h: Int, _ m: Int = 0) -> Phase { s.moment(at: at(sydney, 2026, 12, 24, h, m)).phase }
        #expect(phase(3) == .bedtime && phase(7, 59) == .bedtime && phase(8) == .day)
        #expect(phase(20) == .day && phase(20, 15) == .sunset && phase(22, 59) == .sunset && phase(23) == .bedtime)
        #expect(s.moment(at: at(sydney, 2026, 12, 24, 15)).tone == Tone(kelvin: 4000))
    }
    @Test func fadeIsGradualAndEndsExactly() {
        let s = sydneySchedule()
        let start = s.moment(at: at(sydney, 2026, 12, 24, 23)), middle = s.moment(at: at(sydney, 2026, 12, 24, 23, 10))
        #expect(start.tone.kelvin == 3400 && start.isFading)
        #expect(middle.tone.kelvin < 3400 && middle.tone.kelvin > 1900)
        let end = s.moment(at: at(sydney, 2026, 12, 24, 23, 20))
        #expect(end.tone == Tone(kelvin: 1900) && !end.isFading)
    }
    @Test func bedtimeAfterMidnight() {
        let s = sydneySchedule { $0.bedtimeStart = 60 }
        #expect(s.moment(at: at(sydney, 2026, 12, 24, 0, 30)).phase == .sunset)
        #expect(s.moment(at: at(sydney, 2026, 12, 24, 1, 30)).phase == .bedtime)
        #expect(s.moment(at: at(sydney, 2026, 12, 24, 9)).phase == .day)
    }
    @Test func weekendWake() {
        let s = sydneySchedule { $0.weekendWakeTime = 10 * 60 }
        #expect(s.moment(at: at(sydney, 2026, 12, 25, 9)).phase == .day)      // Friday
        #expect(s.moment(at: at(sydney, 2026, 12, 26, 9)).phase == .bedtime)  // Saturday
    }
    @Test func fixedAndOffsetSunset() {
        #expect(sydneySchedule { $0.sunsetStart = .clock(18 * 60) }.moment(at: at(sydney, 2026, 12, 24, 18, 30)).phase == .sunset)
        #expect(sydneySchedule { $0.sunsetStart = .sun(offset: -60) }.moment(at: at(sydney, 2026, 12, 24, 19, 15)).phase == .sunset)
    }
    @Test func polarDaysStillHaveABedtime() {
        let c = calendar("Europe/Oslo"), place = Place(name: "Tromso", latitude: 69.65, longitude: 18.96)
        let s = Schedule(ScheduleSettings(place: place), calendar: c)
        #expect(s.moment(at: at(c, 2026, 6, 21, 22)).phase == .day)
        #expect(s.moment(at: at(c, 2026, 6, 21, 23, 30)).phase == .bedtime)
        #expect(s.moment(at: at(c, 2026, 12, 21, 12)).phase == .sunset)
    }
    /// Every minute across both clock changes, for ordinary and awkward settings.
    @Test(arguments: [(2026, 4, 4), (2026, 10, 3)], [23 * 60, 60, 2 * 60 + 30, 8 * 60, 7 * 60 + 59])
    func neverJumpsOrStalls(day: (Int, Int, Int), bed: Int) {
        let s = sydneySchedule { $0.bedtimeStart = bed; $0.fadeSeconds = 3600 }
        let start = at(sydney, day.0, day.1, day.2)
        var last = s.moment(at: start)
        var near = s.starts(around: start)
        for minute in 1..<(3 * 1440) {
            let date = start.addingTimeInterval(Double(minute) * 60)
            if minute % 30 == 0 { near = s.starts(around: date) }
            let now = s.moment(at: date, in: near)
            #expect(now.next.date > date)
            #expect(abs(1e6 / now.tone.kelvin - 1e6 / last.tone.kelvin) < 10)
            last = now
        }
        let starts = s.starts(around: start)
        #expect(zip(starts, starts.dropFirst()).allSatisfy { $0.date < $1.date })
    }
}

@Suite struct RuleTests {
    @Test func whatWins() {
        var c = Conditions()
        let warm = Tone(kelvin: 1900, brightness: 0.6)
        #expect(c.adjust(warm) == warm)
        c.rule = .gentler
        #expect(c.adjust(warm).kelvin > 1900 && c.adjust(warm).kelvin < 6500 && c.adjust(warm).brightness == 0.8)
        c.isFullScreen = true
        #expect(c.adjust(warm) == .neutral)
        c = Conditions(); c.isPaused = true
        #expect(c.adjust(warm) == .neutral)
        c = Conditions(); c.rule = .off
        #expect(c.adjust(warm) == .neutral)
        var d = DisplayPreference(); d.isOn = false
        #expect(d.adjust(warm) == .neutral)
    }
}
