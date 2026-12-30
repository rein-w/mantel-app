import XCTest
import AbacusData
@testable import AbacusEngine

/// Hostile or silly input must come back quickly and must not overflow the stack, even on a
/// background thread with a small stack (the app may evaluate off the main thread).
final class RobustnessTests: XCTestCase {
    static let nasty: [String] = [
        String(repeating: "(", count: 5000),
        String(repeating: "(", count: 5000) + "1" + String(repeating: ")", count: 5000),
        String(repeating: "(", count: 20) + "1 + 1" + String(repeating: ")", count: 20),
        String(repeating: "sqrt log sin ", count: 400),
        String(repeating: "sqrt ", count: 400) + "65536",
        String(repeating: "max(", count: 2000),
        String(repeating: "$(", count: 2000),
        String(repeating: "1 to (", count: 2000),
        String(repeating: "- ", count: 20000) + "5",
        String(repeating: "a - ", count: 5000) + "5",
        String(repeating: "5 + ", count: 5000) + "5",
        String(repeating: "2^", count: 5000) + "2",
        String(repeating: "2^-", count: 3000) + "2",
        String(repeating: "20% of ", count: 3000) + "100",
        String(repeating: "5 is ", count: 3000),
        String(repeating: "5 in ", count: 3000),
        String(repeating: "5 as a % of (", count: 1000),
        String(repeating: "x = ", count: 3000),
        String(repeating: "word ", count: 20000),
        String(repeating: "#tag ", count: 5000),
        String(repeating: "\"q\" ", count: 5000),
        String(repeating: "1 km ", count: 5000),
        String(repeating: "today ", count: 3000),
        String(repeating: "9", count: 400),
        String(repeating: "9", count: 400) + " in hex",
        "1e308 * 1e308", "0 / 0", "fact 171", "fact 1e300", "2^1e300", "10^400 in sci", "1 << 1e30", "line 99999999999999999999",
        "99999999999999999999th", "5 m^99", "(5 m)^999999", "round(1; 1e30)", "root 1e300 (-8)", "today + 1e300 days",
        "today + 1e300 years", "fromunix(1e300)", "1e300 to 99 dp", "1e300 USD in EUR", "0x" + String(repeating: "F", count: 100),
    ]

    func testNastyInputOnASmallStack() {
        let done = expectation(description: "evaluated")
        let thread = Thread {
            for line in RobustnessTests.nasty {
                let doc = Engine.evaluate(line, settings: Fixture.settings())
                XCTAssertEqual(doc.lines.count, 1)
                _ = doc.stats()
            }
            // And all of them together as one document.
            _ = Engine.evaluate(RobustnessTests.nasty.joined(separator: "\n"), settings: Fixture.settings()).stats()
            done.fulfill()
        }
        thread.stackSize = 512 * 1024
        thread.start()
        wait(for: [done], timeout: 60)
    }

    func testDeepButReasonableNestingStillWorks() {
        check([
            (String(repeating: "(", count: 12) + "1 + 1" + String(repeating: ")", count: 12), "2"),
            ("sqrt sqrt sqrt sqrt 65536", "2"),
            ("abs(round(sqrt(max(4; min(9; 16)))))", "3"),
            ("- - 5", "5"),
            ("--5", "5"),
            ("2^-2^2", "0.0625"),
            ("5 + 5 + 5 + 5 + 5 + 5 + 5 + 5 + 5 + 5", "50"),
        ])
    }

    func testLargeDocumentIsFast() {
        var lines: [String] = []
        let samples = ["Rent for March 1200", "20 inches in cm", "$50 + 20%", "x = 5 kg", "sum", "today + 2 weeks",
                       "Lunch with Bob 12.50 #food", "8 Jan 2027 9am Sydney in New York", "", "# Heading", "100 km / 2 h in mph"]
        for i in 0..<2000 { lines.append(samples[i % samples.count]) }
        let text = lines.joined(separator: "\n")
        let started = Date()
        let doc = Engine.evaluate(text, settings: Fixture.settings())
        XCTAssertEqual(doc.lines.count, 2000)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "2,000 lines should evaluate well within a few seconds")
    }
}
