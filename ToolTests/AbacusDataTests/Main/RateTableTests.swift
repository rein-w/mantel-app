import XCTest
@testable import AbacusData

final class RateTableTests: XCTestCase {
    private let table = RateTable(date: Date(timeIntervalSince1970: 1_800_000_000),
                                  rates: ["USD": 1, "AUD": 1.6, "EUR": 0.8, "JPY": 160, "BTC": 0.00002],
                                  isBundled: false)

    func testRateIsCaseInsensitive() {
        XCTAssertEqual(table.rate("AUD"), 1.6)
        XCTAssertEqual(table.rate("aud"), 1.6)
        XCTAssertEqual(table.rate("Usd"), 1)
        XCTAssertNil(table.rate("XXX"))
        XCTAssertEqual(table.base, "USD")
    }

    func testConvert() throws {
        XCTAssertEqual(try XCTUnwrap(table.convert(10, from: "USD", to: "AUD")), 16, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(table.convert(16, from: "AUD", to: "USD")), 10, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(table.convert(16, from: "aud", to: "eur")), 8, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(table.convert(1, from: "BTC", to: "USD")), 50_000, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(table.convert(100, from: "EUR", to: "JPY")), 20_000, accuracy: 1e-6)
        XCTAssertEqual(table.convert(0, from: "USD", to: "JPY"), 0)
        XCTAssertEqual(try XCTUnwrap(table.convert(-5, from: "USD", to: "EUR")), -4, accuracy: 1e-9)
    }

    func testConvertToTheSameCurrencyIsExact() {
        XCTAssertEqual(table.convert(0.1 + 0.2, from: "JPY", to: "jpy"), 0.1 + 0.2)
    }

    func testConvertWithUnknownCurrencyIsNil() {
        XCTAssertNil(table.convert(1, from: "USD", to: "XXX"))
        XCTAssertNil(table.convert(1, from: "XXX", to: "USD"))
        XCTAssertNil(table.convert(1, from: "XXX", to: "XXX"))
    }

    func testCodableRoundTrip() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(RateTable.self, from: encoder.encode(table)), table)
    }

    // MARK: Bundled snapshot

    func testBundledSnapshotCoversTheCatalogue() {
        let bundled = RateTable.bundled
        XCTAssertTrue(bundled.isBundled)
        XCTAssertEqual(bundled.base, "USD")
        XCTAssertEqual(bundled.rate("USD"), 1)
        XCTAssertEqual(bundled.date, RateFeed.day("2026-12-22"))

        for info in CurrencyCatalog.shared.all where !info.isCrypto {
            XCTAssertNotNil(bundled.rate(info.code), "no bundled rate for \(info.code)")
        }
        // The feed carries every coin in the catalogue except Toncoin.
        let missing = CurrencyCatalog.shared.all.filter { $0.isCrypto && bundled.rate($0.code) == nil }.map(\.code)
        XCTAssertEqual(missing, ["TON"])

        for (code, rate) in bundled.rates {
            XCTAssertEqual(code, code.uppercased())
            XCTAssertTrue(rate.isFinite && rate > 0, code)
        }
    }

    func testBundledSnapshotIsPlausible() throws {
        let bundled = RateTable.bundled
        XCTAssertTrue((1.2...2.0).contains(try XCTUnwrap(bundled.rate("AUD"))))
        XCTAssertTrue((0.7...1.1).contains(try XCTUnwrap(bundled.rate("EUR"))))
        XCTAssertTrue((100...220).contains(try XCTUnwrap(bundled.rate("JPY"))))
        XCTAssertLessThan(try XCTUnwrap(bundled.rate("BTC")), 0.001)
        XCTAssertEqual(try XCTUnwrap(bundled.rate("USDT")), 1, accuracy: 0.05)
    }

    // MARK: Payload parsing

    private let currencyAPI = Data("""
    {
        "date": "2026-12-22",
        "usd": {
            "aud": 1.54232276, "eur": 0.93545, "gbp": 0.78212, "jpy": 161.5728387,
            "btc": 0.000022352198, "eth": 0.00031, "usd": 1,
            "xau": 0.00023, "frf": 6.1,
            "zero": 0, "neg": -3.5, "text": "1.2", "nothing": null, "flag": true, "nested": {"a": 1}
        }
    }
    """.utf8)

    private let frankfurter = Data("""
    {"amount":1.0,"base":"USD","date":"2026-12-22","rates":{"AUD":1.5396,"BRL":5.6769,"CAD":1.4355,
     "CHF":0.86501,"CNY":6.7065,"EUR":0.93545,"GBP":0.78212,"JPY":161.68,"ZAR":17.8659}}
    """.utf8)

    func testParseCurrencyAPIShape() throws {
        let payload = try RateFeed.parse(currencyAPI)
        XCTAssertEqual(payload.published, RateFeed.day("2026-12-22"))
        XCTAssertEqual(payload.rates["AUD"], 1.54232276)
        XCTAssertEqual(payload.rates["EUR"], 0.93545)
        XCTAssertEqual(payload.rates["BTC"], 0.000022352198)
        XCTAssertEqual(payload.rates["USD"], 1)
        // Unknown codes are kept when no catalogue is given; unusable values never are.
        XCTAssertEqual(payload.rates["XAU"], 0.00023)
        for dropped in ["ZERO", "NEG", "TEXT", "NOTHING", "FLAG", "NESTED", "aud"] {
            XCTAssertNil(payload.rates[dropped], dropped)
        }
        XCTAssertEqual(payload.rates.count, 9)
    }

    func testParseKeepsOnlyKnownCodesWhenAsked() throws {
        let known = Set(CurrencyCatalog.shared.all.map(\.code))
        let payload = try RateFeed.parse(currencyAPI, keeping: known)
        XCTAssertEqual(Set(payload.rates.keys), ["USD", "AUD", "EUR", "GBP", "JPY", "BTC", "ETH"])
    }

    func testParseFrankfurterShape() throws {
        let payload = try RateFeed.parse(frankfurter)
        XCTAssertEqual(payload.published, RateFeed.day("2026-12-22"))
        XCTAssertEqual(payload.rates["AUD"], 1.5396)
        XCTAssertEqual(payload.rates["ZAR"], 17.8659)
        XCTAssertEqual(payload.rates["USD"], 1)
        XCTAssertNil(payload.rates["AMOUNT"])
        XCTAssertEqual(payload.rates.count, 10)
    }

    func testParseRebasesWhenTheBaseIsNotUSD() throws {
        let euroBased = Data("""
        {"base":"EUR","date":"2026-12-22","rates":{"USD":1.25,"AUD":2.0,"GBP":0.85,"JPY":200,"CHF":0.95,"CAD":1.5}}
        """.utf8)
        let payload = try RateFeed.parse(euroBased)
        XCTAssertEqual(payload.rates["USD"], 1)
        XCTAssertEqual(try XCTUnwrap(payload.rates["EUR"]), 0.8, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(payload.rates["AUD"]), 1.6, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(payload.rates["JPY"]), 160, accuracy: 1e-9)
    }

    func testParseRejectsBadPayloads() {
        XCTAssertThrowsError(try RateFeed.parse(Data("<html>Not found</html>".utf8))) {
            XCTAssertEqual($0 as? RateFeed.Failure, .notJSON)
        }
        XCTAssertThrowsError(try RateFeed.parse(Data())) {
            XCTAssertEqual($0 as? RateFeed.Failure, .notJSON)
        }
        XCTAssertThrowsError(try RateFeed.parse(Data("[1, 2, 3]".utf8))) {
            XCTAssertEqual($0 as? RateFeed.Failure, .unknownShape)
        }
        XCTAssertThrowsError(try RateFeed.parse(Data(#"{"message": "rate limited"}"#.utf8))) {
            XCTAssertEqual($0 as? RateFeed.Failure, .unknownShape)
        }
        XCTAssertThrowsError(try RateFeed.parse(Data(#"{"date":"2026-12-22","usd":{"aud":1.5,"eur":0.9}}"#.utf8))) {
            XCTAssertEqual($0 as? RateFeed.Failure, .tooFewRates(2))
        }
        XCTAssertThrowsError(try RateFeed.parse(Data(#"{"base":"EUR","rates":{"AUD":2,"GBP":0.8,"JPY":200,"CHF":1,"CAD":1.5,"NZD":2.1}}"#.utf8))) {
            XCTAssertEqual($0 as? RateFeed.Failure, .unknownShape, "no way to re-base without a USD rate")
        }
    }

    func testDayParsing() {
        XCTAssertEqual(RateFeed.day("1970-01-02"), Date(timeIntervalSince1970: 86_400))
        XCTAssertEqual(RateFeed.day("2026-12-22T10:00:00Z"), RateFeed.day("2026-12-22"))
        XCTAssertNil(RateFeed.day("yesterday"))
        XCTAssertNil(RateFeed.day("2026-13-40"))
    }

    func testSourcesAreTheThreeFreeFeedsInOrder() {
        XCTAssertEqual(RateFeed.sources.map(\.url.absoluteString), [
            "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.json",
            "https://latest.currency-api.pages.dev/v1/currencies/usd.json",
            "https://api.frankfurter.dev/v1/latest?base=USD",
        ])
    }
}
