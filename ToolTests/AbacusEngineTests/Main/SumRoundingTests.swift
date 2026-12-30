import XCTest
@testable import AbacusEngine

/// Sums and differences keep the cent right, whatever binary rounding does underneath.
final class SumRoundingTests: XCTestCase {
    func testDifferencesOnHalfACent() {
        check([
            ("$652.69 - $711.125", "-$58.44"),
            ("$711.125 - $652.69", "$58.44"),
            ("0.1 + 0.2 - 0.3", "0"),
            ("1000000.1 - 1000000 - 0.1", "0"),
        ])
    }

    /// Every sum is worked out in whole thousandths, where it is exact, and compared.
    func testManySumsAndDifferencesAgainstExactOnes() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<50_000 {
            let a = Int.random(in: 1...99_999_999, using: &random), b = Int.random(in: 1...99_999_999, using: &random)
            let x = Double(a) / 1000, y = Double(b) / 1000
            XCTAssertEqual(Calc.settled(x - y, x, y), Double(a - b) / 1000, "\(x) - \(y)")
            XCTAssertEqual(Calc.settled(x + y, x, y), Double(a + b) / 1000, "\(x) + \(y)")
        }
    }

    func testLongColumnsAddUpExactly() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let thousandths = (0..<500).map { _ in Int.random(in: -9_999_999...9_999_999, using: &random) }
            XCTAssertEqual(Calc.sum(thousandths.map { Double($0) / 1000 }), Double(thousandths.reduce(0, +)) / 1000)
        }
        XCTAssertEqual(Calc.sum([]), 0)
        XCTAssertEqual(Calc.sum([.infinity, 1]), .infinity)
    }

    func testNumbersWithoutAShortFormKeepTheirDigits() {
        XCTAssertEqual(Calc.settled(1.0 / 3 + 1.0 / 3, 1.0 / 3, 1.0 / 3), 2.0 / 3)
        XCTAssertEqual(Calc.settled(9_007_199_254_740_991 - 1, 9_007_199_254_740_991, 1), 9_007_199_254_740_990)
    }

    func testTemperaturesOnTwoScalesAreNotSubtracted() {
        check([
            ("68 F - 20 C", "ERR: Write both temperatures in the same unit"),
            ("20 C + 9 F", "25 °C"),
            ("30 C - 5 C", "25 °C"),
        ])
    }
}
