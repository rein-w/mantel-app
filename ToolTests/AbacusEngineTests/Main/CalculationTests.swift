import XCTest
import AbacusData
@testable import AbacusEngine

final class CalculationTests: XCTestCase {
    func testNumbers() {
        check([
            ("1 + 2 * 3", "7"),
            ("1,234.56", "1,234.56"),
            ("1,234.56 + 1", "1,235.56"),
            ("5 300", "5,300"),
            ("12 345 678", "12,345,678"),
            (".5", "0.5"),
            ("1e6", "1,000,000"),
            ("1.5e3 + 1", "1,501"),
            ("0xFF", "255"),
            ("0b1010", "10"),
            ("0o17", "15"),
            ("$2k", "$2,000.00"),
            ("2M eur", "€2,000,000.00"),
            ("3 million", "3,000,000"),
            ("2 thousand", "2,000"),
            ("1.5 billion", "1,500,000,000"),
            ("2 bn", "2,000,000,000"),
            ("5 m", "5 m"),
            ("5 K", "5 K"),
            ("12th", "12"),
            ("1st + 2nd", "3"),
            ("1/3", "0.3333"),
            ("0.1 + 0.2", "0.3"),
            ("0.00001234", "0.0000123"),
            ("1.5e15", "1,500,000,000,000,000"),
            ("1000000 * 1000000 * 1000", "1,000,000,000,000,000"),
        ])
    }

    func testPrecisionSetting() {
        check([("1/3", "0.33"), ("2/3", "0.67"), ("10", "10"), ("$1/3", "$0.33")], Fixture.settings(precision: 2))
        check([("1/3", "0.33333333")], Fixture.settings(precision: 8))
    }

    func testOperators() {
        check([
            ("7 + 3", "10"), ("7 plus 3", "10"), ("7 and 3", ""), ("7 with 3", ""),
            ("7 - 3", "4"), ("7 minus 3", "4"), ("7 subtract 3", "4"), ("7 without 3", ""),
            ("6 * 7", "42"), ("6 × 7", "42"), ("6 times 7", "42"), ("6 multiplied by 7", "42"), ("6 mul 7", "42"),
            ("20 / 4", "5"), ("20 ÷ 4", "5"), ("20 divide 4", "5"), ("20 divide by 4", "5"),
            ("20 divided by 4", "5"), ("20 per 4", "5"),
            ("7 mod 3", "1"),
            ("-5 + 2", "-3"),
            ("-2^2", "-4"),
            ("2^3^2", "512"),
            ("2^10", "1,024"),
            ("2^-1", "0.5"),
            ("(1 + 2) * 3", "9"),
            ("3 * (2 + 4", "18"),
            ("5 | 2", "7"), ("6 & 3", "2"), ("6 xor 3", "5"), ("1 << 4", "16"), ("256 >> 2", "64"),
            ("1 | 2 xor 3 & 1", "3"),
            ("1 + 1 << 2", "8"),
            ("10 / 0", "ERR: Can't divide by zero"),
        ])
    }

    func testImplicitOperators() {
        check([
            ("6 (3)", "18"),
            ("(2)(3)", "6"),
            ("1 meter 20 cm", "120 cm"),
            ("1 h 30 min", "90 min"),
            ("5 ft 3 inches", "63 in"),
            ("3 nights $120", ""),
            ("2 tickets at $15", "$30.00"),
            ("3 kg at $5/kg", "$15.00"),
            ("5 apples 3 pears", ""),
            ("2 pi", "6.2832"),
        ])
    }

    func testPercentages() {
        check([
            ("100 + 20%", "120"),
            ("100 - 20%", "80"),
            ("100 * 20%", "20"),
            ("100 / 20%", "500"),
            ("$100 + 10%", "$110.00"),
            ("20% of 50", "10"),
            ("20% on 50", "60"),
            ("20% off 50", "40"),
            ("50% of $80", "$40.00"),
            ("20 percent of 50", "10"),
            ("10 + 20% of 50", "20"),
            ("50 as a % of 200", "25%"),
            ("50 as a percent of 200", "25%"),
            ("250 as a % on 200", "25%"),
            ("150 as a % off 200", "25%"),
            ("$50 as a % of $200", "25%"),
            ("20% of what is 30", "150"),
            ("20% on what is 60", "50"),
            ("20% off what is 40", "50"),
            ("50 to 75 is what %", "50%"),
            ("$80 to $60 is what %", "-25%"),
            ("30 is what % of 150", "20%"),
            ("30 is 20% of what", "150"),
            ("10% + 5%", "15%"),
            ("20%", "20%"),
            ("0.25 as %", "25%"),
            ("0.5 in percent", "50%"),
        ])
    }

    func testFunctionsAndConstants() {
        check([
            ("sqrt 16", "4"),
            ("sqrt(16)", "4"),
            ("sqrt 16 + 9", "13"),
            ("square root 81", "9"),
            ("square root of 81", "9"),
            ("√16", "4"),
            ("cbrt 27", "3"),
            ("cube root 27", "3"),
            ("root 3 (8)", "2"),
            ("abs(-5)", "5"),
            ("abs -5", "5"),
            ("log 100", "2"),
            ("log(1000)", "3"),
            ("log 2 (8)", "3"),
            ("ln e", "1"),
            ("ln(e^2)", "2"),
            ("fact 5", "120"),
            ("fact(0)", "1"),
            ("round 3.7", "4"),
            ("round(3.14159; 2)", "3.14"),
            ("round($12.3456)", "$12.00"),
            ("ceil 3.2", "4"),
            ("floor 3.8", "3"),
            ("floor(5.9 kg)", "5 kg"),
            ("sin 0", "0"),
            ("sin(pi)", "0"),
            ("cos(pi)", "-1"),
            ("cos 0", "1"),
            ("tan 0", "0"),
            ("sin 30°", "0.5"),
            ("sin 45°", "0.7071"),
            ("cos(60 degrees)", "0.5"),
            ("arcsin 1", "1.5708 rad"),
            ("arccos 1", "0 rad"),
            ("arctan 1 in degrees", "45°"),
            ("sinh 0", "0"),
            ("cosh 0", "1"),
            ("tanh 0", "0"),
            ("max(3; 7; 5)", "7"),
            ("min(3; 7; 5)", "3"),
            ("max(1 km; 500 m)", "1 km"),
            ("pi", "3.1416"),
            ("π", "3.1416"),
            ("tau", "6.2832"),
            ("e^1", "2.7183"),
            ("2 * e", "5.4366"),
            ("sqrt(16 m²)", "4 m"),
            ("sqrt(-1)", "ERR: Can't take the square root of a negative number"),
        ])
    }

    func testNumberFormats() {
        check([
            ("255 in hex", "0xFF"),
            ("255 as hex", "0xFF"),
            ("10 as binary", "0b1010"),
            ("10 in bin", "0b1010"),
            ("15 in octal", "0o17"),
            ("15 to oct", "0o17"),
            ("0xFF in decimal", "255"),
            ("0xFF in dec", "255"),
            ("5300 in sci", "5.3e3"),
            ("5300 as scientific", "5.3e3"),
            ("1/3 to 2 dp", "0.33"),
            ("10 to 2 dp", "10.00"),
            ("3.14159 to 3 decimals", "3.142"),
            ("3.14159 to 1 decimal places", "3.1"),
        ])
    }

    func testProse() {
        check([
            ("Rent for March 1200", "1,200"),
            ("hello world", ""),
            ("\"just 5 words\"", ""),
            ("\"quoted 100\" 5 + 5", "10"),
            ("20 apples + 30 apples", "50"),
            ("I have 2 cats and 3 dogs", ""),
            ("Dinner (with Bob) 50", "50"),
            ("e-bike 500", "500"),
            ("- Milk 3.50", "3.5"),
            ("Total cost 500", "500"),
            ("Friday dinner $40", "$40.00"),
            ("Coffee 4.50 x 2", "9"),
            ("5 a", "5"),
            ("Plan B 500", "500"),
            ("5 km in a bag", "5 km"),
            ("I walked 5 km in 2 h", ""),
            ("bought 3 in march", "3"),
            ("kb", ""),
            ("m", ""),
            ("5 + 5 =", "10"),
            ("5 + 5 = ten", "10"),
            ("Lunch, 12.50", "12.5"),
            ("[x] 5 kg", "5 kg"),
            ("12 🍕 + 3", "15"),
            ("what is 5 + 5?", "10"),
            ("5-star hotel 200", ""),
            ("2 x $4.50", "$9.00"),
            ("20 lunch with Bob", "20"),
            ("Salt and pepper 5", "5"),
            ("Balance -20", "-20"),
        ])
    }

    func testLineForms() {
        let doc = Engine.evaluate("# Heading\n// comment\n\n   \nLabel: 10 * 2\nMeeting at 2:30 pm\nNotes:\n5 kg // weight",
                                  settings: Fixture.settings())
        XCTAssertEqual(doc.lines.map(\.kind), [.header, .comment, .empty, .empty, .value, .value, .text, .value])
        XCTAssertEqual(doc.lines[4].display, "20")
        XCTAssertEqual(normalized(doc.lines[5].display), "2:30 PM")
        XCTAssertEqual(doc.lines[7].display, "5 kg")
        XCTAssertEqual(doc.lines.map(\.lineIndex), Array(0..<8))
        XCTAssertEqual(doc.lines[4].source, "Label: 10 * 2")
        for line in doc.lines where line.kind != .value {
            XCTAssertEqual(line.display, "")
            XCTAssertEqual(line.plain, "")
        }
    }

    func testPlainStrings() {
        let s = Fixture.settings()
        func plain(_ line: String) -> String { Engine.evaluate(line, settings: s).lines[0].plain }
        XCTAssertEqual(plain("1,259.30 + 0"), "1259.3")
        XCTAssertEqual(plain("$1,259.3"), "1259.3")
        XCTAssertEqual(plain("20 inches in cm"), "50.8")
        XCTAssertEqual(plain("1/3"), "0.3333333333333333")
        XCTAssertEqual(plain("25%"), "25")
        XCTAssertEqual(plain("255 in hex"), "255")
        XCTAssertEqual(plain("today"), "")
        XCTAssertEqual(plain("hello"), "")
    }

    func testCompletionWords() {
        let words = Engine.completionWords
        for expected in ["sqrt", "round", "sum", "total", "average", "prev", "in", "today", "tomorrow", "km", "cm", "inches", "USD", "EUR"] {
            XCTAssertTrue(words.contains(expected), "missing \(expected)")
        }
        XCTAssertEqual(Set(words).count, words.count, "completion words must be unique")
    }
}
