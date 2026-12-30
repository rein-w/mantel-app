import XCTest
import AbacusData
@testable import AbacusEngine

/// "Now" is Wednesday 23 December 2026, 12:00 UTC.
final class DateTests: XCTestCase {
    func testDateWords() {
        check([
            ("today", "Wed, Dec 23, 2026"),
            ("tomorrow", "Thu, Dec 24, 2026"),
            ("yesterday", "Tue, Dec 22, 2026"),
            ("now", "12:00 PM"),
            ("time", "12:00 PM"),
            ("friday", "Fri, Dec 25, 2026"),
            ("wednesday", "Wed, Dec 23, 2026"),
            ("this friday", "Fri, Dec 25, 2026"),
            ("next friday", "Fri, Dec 25, 2026"),
            ("next wednesday", "Wed, Dec 30, 2026"),
            ("last friday", "Fri, Dec 18, 2026"),
            ("last wednesday", "Wed, Dec 16, 2026"),
            ("next week", "Wed, Dec 30, 2026"),
            ("last month", "Mon, Nov 23, 2026"),
            ("next year", "Thu, Dec 23, 2027"),
        ])
    }

    func testDatePhrasesAndLiterals() {
        check([
            ("8 Jan 2027", "Fri, Jan 8, 2027"),
            ("8 January", "Thu, Jan 8, 2026"),
            ("January 8, 2027", "Fri, Jan 8, 2027"),
            ("Jan 8 2027", "Fri, Jan 8, 2027"),
            ("8th of March", "Sun, Mar 8, 2026"),
            ("2027-01-08", "Fri, Jan 8, 2027"),
            ("8/1/2027", "Sun, Aug 1, 2027"),
            ("8.1.2027", "Sun, Aug 1, 2027"),
            ("8/1/27", "Sun, Aug 1, 2027"),
            ("March 1200", "1,200"),
        ])
        check([
            ("8/1/2027", "Fri, 8 Jan 2027"),
            ("8.1.2027", "Fri, 8 Jan 2027"),
            ("2027-01-08", "Fri, 8 Jan 2027"),
        ], Fixture.settings(locale: "en_GB"))
    }

    func testTimes() {
        check([
            ("2:30 pm", "2:30 PM"),
            ("14:30", "2:30 PM"),
            ("5pm", "5:00 PM"),
            ("9 am", "9:00 AM"),
            ("12am", "12:00 AM"),
            ("8 Jan 2027 9am", "Fri, Jan 8, 2027 9:00 AM"),
            ("2027-01-08 14:05", "Fri, Jan 8, 2027 2:05 PM"),
            ("tomorrow at 5pm", "Thu, Dec 24, 2026 5:00 PM"),
            ("fromunix(1446587186)", "Tue, Nov 3, 2015 9:46:26 PM"),
        ])
    }

    func testDateArithmetic() {
        check([
            ("today + 2 weeks", "Wed, Jan 6, 2027"),
            ("today + 10 days", "Sat, Jan 2, 2027"),
            ("today - 1 year", "Tue, Dec 23, 2025"),
            ("next friday + 2 weeks", "Fri, Jan 8, 2027"),
            ("8 Jan 2027 - 3 months", "Thu, Oct 8, 2026"),
            ("31 Jan 2027 + 1 month", "Sun, Feb 28, 2027"),
            ("8 Jan 2027 - today", "16 days"),
            ("today - 8 Jan 2027", "-16 days"),
            ("tomorrow - today", "1 day"),
            ("8 Jan 2027 - today in weeks", "2.2857 weeks"),
            ("5pm - 9am", "8 h"),
            ("9:30 - 9:00", "30 min"),
            ("5pm - 9am in minutes", "480 min"),
            ("today + 36 hours", "Thu, Dec 24, 2026 12:00 PM"),
            ("now + 3 hours", "3:00 PM"),
            ("now + 3 days", "Sat, Dec 26, 2026 12:00 PM"),
            ("8 Jan 2027 * 2", "ERR: Can't multiply a date and a number"),
        ])
    }

    func testTimeZones() {
        check([
            ("PST time", "4:00 AM PST"),
            ("New York time", "7:00 AM New York"),
            ("time in Sydney", "11:00 PM Sydney"),
            ("now in UTC", "12:00 PM UTC"),
            ("now in new york", "7:00 AM New York"),
            ("2:30 pm PST", "2:30 PM PST"),
            ("2:30 pm PST in Sydney", "Thu 9:30 AM Sydney"),
            ("9am Sydney in UTC", "Tue 10:00 PM UTC"),
            ("8 Jan 2027 9am Sydney in New York", "Thu, Jan 7, 2027 5:00 PM New York"),
            // Zones are only looked up next to dates and times.
            ("Flight to New York 350", "350"),
            ("5 km in Sydney", "5 km"),
        ])
    }
}
