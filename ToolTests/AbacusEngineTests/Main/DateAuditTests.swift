import XCTest
import AbacusData
@testable import AbacusEngine

/// The date and time audit: every wrong answer it found, by class, and what must stay the same.
/// "Now" is Wednesday 23 December 2026, 12:00 UTC.
final class DateAuditTests: XCTestCase {
    private let dayFirst = Fixture.settings(locale: "en_GB")

    /// The same moment, seen from another time zone.
    private func settings(zone: String) -> EngineSettings {
        var s = Fixture.settings(locale: "en_GB")
        s.timeZone = TimeZone(identifier: zone)!
        return s
    }

    // MARK: T1

    func testCalendarPartsStayCalendarParts() {
        check([
            ("1 Jan 2027 + 1 month 3 days", "Thu, Feb 4, 2027"),
            ("1 Jan 2027 + 1 month + 3 days", "Thu, Feb 4, 2027"),
            ("1 Feb 2027 + 1 month 1 day", "Tue, Mar 2, 2027"),
            ("1 Jan 2028 + 1 year 3 days", "Thu, Jan 4, 2029"),
            ("24 Dec 2026 + 3 months 10 days", "Sat, Apr 3, 2027"),
            ("1 Jan 2027 + 1 month 2 weeks", "Mon, Feb 15, 2027"),
            ("1 Mar 2028 - 1 year 2 months", "Fri, Jan 1, 2027"),
            ("1 Mar 2028 - 1 year, 2 months and 3 days", "Tue, Dec 29, 2026"),
            ("1 Jan 2027 + 3 days 1 month", "Thu, Feb 4, 2027"),
            ("1 Jan 2027 + (1 month 3 days)", "Thu, Feb 4, 2027"),
            ("1 Jan 2027 plus 1 month 3 days", "Thu, Feb 4, 2027"),
            ("1 month 3 days + 1 Jan 2027", "Thu, Feb 4, 2027"),
            ("1 Jan 2027 + 1 month 3 days - 1 week", "Thu, Jan 28, 2027"),
            ("1 Jan 2027 9am + 1 day 2 hours", "Sat, Jan 2, 2027 11:00 AM"),
            ("1 Jan 2027 + 2 weeks * 3", "Fri, Feb 12, 2027"),
            ("1 Jan 2027 + 2 * 3 days", "Thu, Jan 7, 2027"),
            // A run that cannot be read to its end has no answer.
            ("1 Jan 2027 + 1 month 3 days * 2", ""),
            ("1 Jan 2027 + 2 sprints", ""),
            // Without a date, lengths of time are unchanged.
            ("1 month 3 days", "33.4167 days"),
            ("2 hours 30 min", "150 min"),
        ])
        XCTAssertEqual(answers("start = 1 Jan 2027\nstart + 1 month 3 days")[1], "Thu, Feb 4, 2027")
    }

    // MARK: T2

    func testDatesThatDoNotExist() {
        check([
            ("29 Feb 2027", "ERR: 29 Feb 2027 isn't a date"),
            ("31 April 2027", "ERR: 31 Apr 2027 isn't a date"),
            ("2027-02-30", "ERR: 30 Feb 2027 isn't a date"),
            ("29 Feb 2100", "ERR: 29 Feb 2100 isn't a date"),
            ("31 Nov 2027 + 1 day", "ERR: 31 Nov 2027 isn't a date"),
            ("1 day + 31 Nov 2027", "ERR: 31 Nov 2027 isn't a date"),
            ("days until 31 Nov 2027", "ERR: 31 Nov 2027 isn't a date"),
            ("days between 1 Nov 2027 and 31 Nov 2027", "ERR: 31 Nov 2027 isn't a date"),
            ("1 Nov 2027 to 31 Nov 2027", "ERR: 31 Nov 2027 isn't a date"),
            ("2027-13-01", "ERR: 2027-13-01 isn't a date"),
            ("25/12/2026", "ERR: 25/12/2026 isn't a date"),
            ("29 Feb 2028", "Tue, Feb 29, 2028"),
            ("29 Feb 2000", "Tue, Feb 29, 2000"),
        ])
        check([("31/4/2027", "ERR: 31 Apr 2027 isn't a date"), ("30/4/2027", "Fri, 30 Apr 2027")], dayFirst)
    }

    // MARK: T3

    func testTimeBeforeDate() {
        check([
            ("9am tomorrow", "Thu, Dec 24, 2026 9:00 AM"),
            ("at 9am tomorrow", "Thu, Dec 24, 2026 9:00 AM"),
            ("5pm 25 Dec 2026", "Fri, Dec 25, 2026 5:00 PM"),
            ("5pm on 25 Dec 2026", "Fri, Dec 25, 2026 5:00 PM"),
            ("25 Dec 2026 at 5pm", "Fri, Dec 25, 2026 5:00 PM"),
            ("noon tomorrow", "Thu, Dec 24, 2026 12:00 PM"),
            ("9am Friday", "Fri, Dec 25, 2026 9:00 AM"),
            ("hours until 9am tomorrow", "21 h"),
            ("5pm 25 Dec 2026 - now", "2.2083 days"),
            ("3pm Sydney 1 Jul 2027 in London", "Thu, Jul 1, 2027 6:00 AM London"),
            ("3pm Sydney in London on 1 Jul 2027", "Thu, Jul 1, 2027 6:00 AM London"),
            ("1 Jul 2027 3pm Sydney in London", "Thu, Jul 1, 2027 6:00 AM London"),
        ])
    }

    // MARK: T4

    func testDatesWithoutAYear() {
        check([
            ("3 January", "Sat, Jan 3, 2026"),
            ("days until 1 Jan", "9 days"),
            ("days until 3 January", "11 days"),
            ("weeks until 13 Jan", "3 weeks"),
            ("days until 23 Dec", "0 days"),
            ("days until 29 Feb", "433 days"),
            ("today to 1 Jan", "9 days"),
            ("days since 25 Dec", "363 days"),
            ("days since 1 Dec", "22 days"),
            ("days between 20 Dec and 5 Jan", "16 days"),
            ("20 Dec to 5 Jan", "16 days"),
            ("20 Dec to 5 Jan 2027", "16 days"),
            ("1 Mar to 5 Mar 2030", "4 days"),
            ("days from today until 1 Jan 2027", "9 days"),
            ("days until our trip on 5 Jan", "13 days"),
            // Weekdays
            ("days since Monday", "2 days"),
            ("days since Friday", "5 days"),
            ("days until Friday", "2 days"),
            ("Friday to Monday", "3 days"),
            ("Monday to Friday", "4 days"),
            // A typed year is never moved.
            ("days until 1 Jan 2026", "-356 days"),
            ("1 Mar 2019 to 5 Apr", "ERR: Add a year to the second date"),
        ])
        XCTAssertEqual(answers("start = 20 Dec\nend = 5 Jan\ndays between start and end"),
                       ["Sun, Dec 20, 2026", "Mon, Jan 5, 2026", "-349 days"])
    }

    // MARK: T5

    func testYears() {
        check([
            ("4 July 1776", "Thu, Jul 4, 1776"),
            ("1 Jan 1850", "Tue, Jan 1, 1850"),
            ("3 Mar 1899", "Fri, Mar 3, 1899"),
            ("years between 1 Jan 1800 and 1 Jan 1900", "100 years"),
            ("years since 4 July 1776", "250.4677 years"),
            ("days since 1 Jan 1850", "64,639 days"),
            ("5 Jan 27", "Tue, Jan 5, 2027"),
            ("5 Jan 27 + 1 day", "Wed, Jan 6, 2027"),
            ("days until 5 Jan 27", "13 days"),
            ("5 Jan 85", "Sat, Jan 5, 1985"),
            ("5 Jan 46", "Sat, Jan 5, 1946"),
            ("5 Jan 45", "Thu, Jan 5, 2045"),
            ("Jan 5 2027 9am", "Tue, Jan 5, 2027 9:00 AM"),
            ("5 Jan 10am", "Mon, Jan 5, 2026 10:00 AM"),
            ("5 Jan 10:30", "Mon, Jan 5, 2026 10:30 AM"),
            ("Jan 5, 27", "Tue, Jan 5, 2027"),
            ("years since 2020", "ERR: Write a full date, like 1 Jan 2020"),
            // Not a year, so nothing is dropped or multiplied in.
            ("5 Jan 300", ""),
            ("5 Jan 12.50", ""),
            ("5 March 10 km", ""),
            ("5 Jan 2027 km", ""),
            ("today - 3000 years", "ERR: That date is too far away"),
            ("today + 1e300 years", "ERR: That date is too far away"),
            ("5 Jan, 300", ""),
            // Division is still division.
            ("100/5/20", "1"),
            ("60/12/10", "0.5"),
            ("8 / 1 / 16", "0.5"),
            ("24/7", "3.4286"),
        ])
        check([
            ("5/1/27", "Tue, 5 Jan 2027"),
            ("25/12/85", "Wed, 25 Dec 1985"),
            ("days between 5/1/27 and 8/1/27", "3 days"),
        ], dayFirst)
    }

    // MARK: T6

    func testUnknownPlaces() {
        let unknown = "ERR: Don't know the place 'Atlantis'"
        check([
            ("time in Atlantis", unknown),
            ("now in Atlantis", unknown),
            ("date in Atlantis", unknown),
            ("time in atlantis", "ERR: Don't know the place 'atlantis'"),
            ("3pm Sydney in Atlantis", unknown),
            ("3pm Sydney to Atlantis", unknown),
            ("3pm in Atlantis", unknown),
            ("1 Jan 2027 3pm in Atlantis", unknown),
            ("3pm Atlantis in Sydney", unknown),
            ("3pm New Atlantis in Sydney", "ERR: Don't know the place 'New Atlantis'"),
            ("1 Jan 2027 3pm Atlantis in Sydney", unknown),
            ("3pm meeting in Sydney", ""),
            ("time in London", "12:00 PM London"),
            ("time in Port-au-Prince", "7:00 AM Port-au-Prince"),
            ("time in Port au Prince", "7:00 AM Port-au-Prince"),
            ("time in New-York", "7:00 AM New York"),
            // Prose stays prose.
            ("3pm in the boardroom", "3:00 PM"),
            ("Time in meetings 3 hours", "3 h"),
            ("time in 3 hours", "3:00 PM"),
        ])
    }

    // MARK: T7

    func testTimesAcrossMidnight() {
        check([
            ("10pm to 2am", "4 h"),
            ("5pm to 9am", "16 h"),
            ("9am to 5pm", "8 h"),
            ("9pm to midnight", "3 h"),
            ("9am to 9am", "0 min"),
            ("hours between 22:00 and 02:00", "4 h"),
            ("hours between 9am and 9am", "0 h"),
            ("hours until midnight", "12 h"),
            ("hours until 9am", "21 h"),
            ("hours until 5pm", "5 h"),
            ("hours since 9am", "3 h"),
            ("hours since 5pm", "19 h"),
            ("hours between 9 and 5pm", "ERR: Write dates or times, like 9am and 5pm"),
            // Days typed on either end settle the other.
            ("1 Jan 2027 9am to 5pm", "8 h"),
            ("1 Jan 2027 10pm to 2am", "4 h"),
            ("9am to 5pm 1 Jan 2027", "8 h"),
            ("1 Jan 2027 5pm to 1 Jan 2027 9am", "-8 h"),
            // A minus sign with spaces is still a minus.
            ("5pm - 9am", "8 h"),
        ])
    }

    // MARK: T8

    func testWeekdayWithDateAndRelativeDays() {
        check([
            ("Friday, 1 Jan 2027", "Fri, Jan 1, 2027"),
            ("Fri 1 Jan 2027", "Fri, Jan 1, 2027"),
            ("Friday January 1, 2027", "Fri, Jan 1, 2027"),
            ("Friday 1 January", "Fri, Jan 1, 2027"),
            ("Monday 11 Jan 2027 9am", "Mon, Jan 11, 2027 9:00 AM"),
            ("Monday, 1 Jan 2027", "ERR: 1 Jan 2027 is a Friday"),
            ("day after tomorrow", "Fri, Dec 25, 2026"),
            ("the day after tomorrow", "Fri, Dec 25, 2026"),
            ("day before yesterday", "Mon, Dec 21, 2026"),
            ("the day after tomorrow at 9am", "Fri, Dec 25, 2026 9:00 AM"),
            ("days until the day after tomorrow", "2 days"),
        ])
    }

    // MARK: T9

    func testSpansInYearsAndMonths() {
        check([
            ("23 Dec 2026 - 25 Dec 1990 in years", "35.9944 years"),
            ("years between 25 Dec 1990 and 23 Dec 2026", "35.9944 years"),
            ("25 Dec 1990 to today in years", "35.9944 years"),
            ("(today - 25 Dec 1990) in years", "35.9944 years"),
            ("25 Dec 1990 to 25 Dec 2026 in years", "36 years"),
            ("1 Feb 2027 to 1 Mar 2027 in months", "1 month"),
            ("1 Mar 2027 to 1 Feb 2027 in months", "-1 month"),
            ("1 Jan 2027 9am to 1 Feb 2027 9am in months", "1 month"),
            ("21 Dec 2026 to 25 Dec 2026 in workdays", "4 workdays"),
            ("1 Feb 2027 to 1 Mar 2027 in weeks", "4 weeks"),
            ("1 Feb 2027 to 1 Mar 2027", "28 days"),
            // Any sum on the span makes it a plain length of time again.
            ("(1 Mar 2027 - 1 Feb 2027) * 2 in days", "56 days"),
            ("365 days in years", "1 year"),
        ])
        XCTAssertEqual(answers("age = today - 25 Dec 1990\nage in years")[1], "35.9944 years")
    }

    // MARK: T10

    func testCounting() {
        check([
            ("how many days in 6 weeks", "42 days"),
            ("How many days are in 6 weeks?", "42 days"),
            ("how many days are there in a week", "7 days"),
            ("miles in 10 km", "6.2137 mi"),
            ("how many cm in 2 inches", "5.08 cm"),
            ("hours in 3 days", "72 h"),
            ("days in February 2028", "29 days"),
            ("days in Feb", "28 days"),
            ("days in 2028", "366 days"),
            ("days in 2027", "365 days"),
            ("days in the year 2028", "366 days"),
            ("days in this month", "31 days"),
            ("days in next month", "31 days"),
            ("days in last year", "365 days"),
            ("months in 2027", "12 months"),
            ("weeks in 2027", "52.1429 weeks"),
            ("days left in 2026", "8 days"),
            ("days left this year", "8 days"),
            ("days left in this month", "8 days"),
            ("how many days left in 2026", "8 days"),
            ("days left until 1 Jan", "9 days"),
            ("days left in 2030", "ERR: That isn't the current month or year"),
            ("workdays in January 2027", "21 workdays"),
            ("how many workdays in 2 weeks", "10 workdays"),
            ("how many cm in 2 kg", "ERR: Can't convert kg to cm"),
            ("days in 28", ""),
            ("how many days in 28", ""),
            // Prose stays prose.
            ("Minutes in meeting 45", "45"),
            ("Hands in 5 minutes", "5 min"),
        ])
    }

    // MARK: T11

    func testDottedTimes() {
        check([
            ("5.30pm", "5:30 PM"),
            ("5.30 pm", "5:30 PM"),
            ("9.30am + 1 hour", "10:30 AM"),
            ("5.30pm - 9.00am", "8.5 h"),
            ("1 Jul 2027 9.30am", "Thu, Jul 1, 2027 9:30 AM"),
            ("5 p.m.", "5:00 PM"),
            ("9.30", "9.3"),
            ("5.75pm", "ERR: 5.75pm isn't a time"),
        ])
    }

    // MARK: T12

    func testTimesWithPlacesShareADay() {
        check([
            ("3pm Perth - 3pm Sydney", "3 h"),
            ("3pm Tokyo - 3pm Sydney", "2 h"),
            ("9am Sydney to 5pm London", "19 h"),
            ("9am Sydney to 5pm Sydney", "8 h"),
            ("9am to 5pm Sydney", "ERR: Say which place each time is in"),
        ])
        // At noon UTC it is already Thursday in Auckland: the answers must not change.
        for zone in ["Pacific/Auckland", "America/Los_Angeles", "Australia/Sydney"] {
            check([
                ("3pm Perth - 3pm Sydney", "3 h"),
                ("3pm Honolulu - 3pm Sydney", "21 h"),
                ("9am Sydney to 5pm London", "19 h"),
            ], settings(zone: zone))
        }
        // "until" is the next time that clock shows it, even across the date line.
        check([("hours until 5pm Honolulu", "15 h"), ("hours until 9am Sydney", "10 h")])
    }

    // MARK: T13

    func testOffsets() {
        check([
            ("3pm UTC+5:30 in UTC", "9:30 AM UTC"),
            ("3pm UTC+05:30 in UTC", "9:30 AM UTC"),
            ("3pm UTC+0530 in UTC", "9:30 AM UTC"),
            ("3pm UTC+5.5 in UTC", "9:30 AM UTC"),
            ("3pm UTC +10 in UTC", "5:00 AM UTC"),
            ("3pm Sydney in GMT-3:30", "12:30 AM GMT-3:30"),
            ("3pm UTC in UTC+5:30", "8:30 PM UTC+5:30"),
            ("time in UTC+5:30", "5:30 PM UTC+5:30"),
            ("9am +10:00 in UTC", "Tue 11:00 PM UTC"),
            ("15:00 +10:00 in UTC", "5:00 AM UTC"),
            ("3pm UTC in +10:00", "Thu 1:00 AM UTC+10"),
            ("3pm UTC+25 in UTC", "ERR: UTC+25 isn't a time zone"),
            // Amounts of time are still added.
            ("now in UTC + 2 hours", "2:00 PM UTC"),
            ("now in UTC +2 hours", "2:00 PM UTC"),
            ("1:30 + 0:45", "2:15"),
            ("1:30+0:45", "2:15"),
        ])
    }

    // MARK: T14

    func testDatesAreNotShiftedBetweenPlaces() {
        let message = "ERR: Add a time to convert a date between places"
        check([
            ("1 Jan 2027 in London", message),
            ("tomorrow in Tokyo", message),
            ("today in Tokyo", "Wed, Dec 23, 2026"),
            ("date in Tokyo", "Wed, Dec 23, 2026"),
            ("today in Auckland", "Thu, Dec 24, 2026"),
            ("date in Auckland", "Thu, Dec 24, 2026"),
            ("today in Auckland - today", "1 day"),
            ("1 Jan 2027 9am in Tokyo", "Fri, Jan 1, 2027 6:00 PM Tokyo"),
        ])
    }

    // MARK: T15

    func testPartYearsAndMonths() {
        let message = "ERR: Use whole months, or days, with a date"
        check([
            ("24 Dec 2026 + 1.5 years", "Sat, Jun 24, 2028"),
            ("24 Dec 2026 + 18 months", "Sat, Jun 24, 2028"),
            ("1 Jan 2027 + 0.5 years", "Thu, Jul 1, 2027"),
            ("1 Jan 2027 + 0.25 years", "Thu, Apr 1, 2027"),
            ("1 Jan 2027 + 0.3 years", message),
            ("1 Jan 2027 + 1.5 months", message),
            ("1 Jan 2027 + 1.5 days", "Sat, Jan 2, 2027 12:00 PM"),
            ("1 Jan 2027 + 0.5 weeks", "Mon, Jan 4, 2027 12:00 PM"),
            ("9am + 1.5 hours", "10:30 AM"),
            ("4 Jan 2027 + 1.5 workdays", "ERR: Use whole workdays"),
            ("4 Jan 2027 + 2 workdays", "Wed, Jan 6, 2027"),
            ("9am + 8", "ERR: Say hours or minutes, like 9am + 2 hours"),
        ])
    }

    // MARK: T16

    func testMoreDateForms() {
        check([
            ("2027-03-04T14:30", "Thu, Mar 4, 2027 2:30 PM"),
            ("2027-03-04T14:30:00Z", "Thu, Mar 4, 2027 2:30 PM UTC"),
            ("2027-03-04T14:30:00.000Z", "Thu, Mar 4, 2027 2:30 PM UTC"),
            ("2027-03-04T14:30+10:00 in UTC", "Thu, Mar 4, 2027 4:30 AM UTC"),
            ("2027-03-04T14:30-05:00 in UTC", "Thu, Mar 4, 2027 7:30 PM UTC"),
            ("2027-03-04 14:30", "Thu, Mar 4, 2027 2:30 PM"),
            ("15:00Z in Sydney", "Thu 2:00 AM Sydney"),
            ("3-Mar-2027", "Wed, Mar 3, 2027"),
            ("3-Mar-27", "Wed, Mar 3, 2027"),
            ("March 2027", "Mon, Mar 1, 2027"),
            ("Mar 2027 + 1 month", "Thu, Apr 1, 2027"),
            ("days until March 2027", "68 days"),
            // After other words the number may be an amount.
            ("Rent for March 1200", "1,200"),
            ("Rent for March 2000", ""),
        ])
    }

    // MARK: T17

    func testRelativeForms() {
        check([
            ("3 days ago", "Sun, Dec 20, 2026"),
            ("2 weeks ago", "Wed, Dec 9, 2026"),
            ("a month ago", "Mon, Nov 23, 2026"),
            ("2 hours ago", "10:00 AM"),
            ("in 3 days", "Sat, Dec 26, 2026"),
            ("in 2 weeks", "Wed, Jan 6, 2027"),
            ("3 days from now", "Sat, Dec 26, 2026"),
            ("30 minutes from now", "12:30 PM"),
            ("1 week from today", "Wed, Dec 30, 2026"),
            ("a week from today", "Wed, Dec 30, 2026"),
            ("two weeks from tomorrow", "Thu, Jan 7, 2027"),
            ("3 days before 1 Jan 2027", "Tue, Dec 29, 2026"),
            ("2 weeks after 3 March 2027", "Wed, Mar 17, 2027"),
            ("1 month 3 days after 1 Jan 2027", "Thu, Feb 4, 2027"),
            ("today + a week", "Wed, Dec 30, 2026"),
            ("today + two weeks", "Wed, Jan 6, 2027"),
            ("today + half a year", "Wed, Jun 23, 2027"),
            ("now + half an hour", "12:30 PM"),
            ("days between 3 Apr 2027 and 12 Jun 2027 inclusive", "71 days"),
            ("3 Apr 2027 to 12 Jun 2027 inclusive", "71 days"),
            ("workdays between 21 Dec 2026 and 25 Dec 2026 inclusive", "5 workdays"),
            ("today in unix", "1,797,984,000"),
            ("now in unix", "1,798,027,200"),
            ("1700000000 as date", "Tue, Nov 14, 2023 10:13:20 PM"),
            ("1700000000 in date", "Tue, Nov 14, 2023 10:13:20 PM"),
            ("500 to date", "500"),
            ("12 noon", "12:00 PM"),
            ("12 midnight", "12:00 AM"),
            ("13pm", "ERR: 13pm isn't a time"),
            ("0am", "ERR: 0am isn't a time"),
            ("13:30pm", "ERR: 13:30pm isn't a time"),
            ("9am–5pm", "8 h"),
            ("9am – 5pm", "8 h"),
            ("9am-5pm", "8 h"),
            ("10pm-2am", "4 h"),
            ("9:00-17:00", "8 h"),
            ("17:00-9:00", ""),
            ("3 Apr 2027 – 12 Jun 2027", "70 days"),
            // The words of an ordinary sentence do not make a date.
            ("Cooked in 20 min", "20 min"),
            ("3 days before launch", "3 days"),
            ("a quarter of 200", "50"),
        ])
        XCTAssertEqual(answers("due = 1 Jan 2027\n3 days before due")[1], "Tue, Dec 29, 2026")
    }

    /// A name such as "days" doesn't take over a question about days.
    func testCountsBesideNamesOfTheSameWord() {
        let lines = answers("""
        days = 3
        hours = 38
        days until 1 Jan 2028
        days between 1 Jan 2027 and 5 Jan 2027
        days in 2028
        days in February 2028
        hours between 9am and 5pm
        days * 2
        hours + days
        """)
        XCTAssertEqual(Array(lines[3...]), ["4 days", "366 days", "29 days", "8 h", "6", "41"])
        XCTAssertTrue(lines[2].hasSuffix(" days"))
    }

    func testSpansOfNewForms() {
        func kinds(_ line: String) -> [TokenKind] { Engine.evaluate(line, settings: Fixture.settings()).lines[0].spans.map(\.kind) }
        XCTAssertEqual(kinds("today + 1 month 3 days"), [.date, .op, .number, .unit, .number, .unit])
        XCTAssertEqual(kinds("9am tomorrow"), [.date, .date, .date])
        XCTAssertEqual(kinds("3 days ago"), [.number, .unit, .keyword])
        XCTAssertEqual(kinds("days in February 2028"), [.unit, .keyword, .date, .date])
    }

    func testMixedLengthsKeepTheirMonths() {
        XCTAssertEqual(answers("x = 1 month 3 days\n1 Jan 2027 + x\n1 Mar 2027 - x")[1...], ["Thu, Feb 4, 2027", "Fri, Jan 29, 2027"])
        XCTAssertEqual(answers("x = 1 year 2 months 3 days\n1 Jan 2027 + x").last, "Sat, Mar 4, 2028")
    }

    func testHyphensBetweenDatesAndTimes() {
        check([
            ("5 Jan-8 Jan", ""),
            ("5pm - 9am", "8 h"),
            ("9am - 5pm", "ERR: Write \"to\" for the time between, like 9am to 5pm"),
        ])
    }
}
