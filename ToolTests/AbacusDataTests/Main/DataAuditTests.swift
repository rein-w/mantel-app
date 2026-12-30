import XCTest
@testable import AbacusData

/// Cases from the money and dates audits that the data module answers for.
final class DataAuditTests: XCTestCase {
    private let zones = TimeZoneCatalog.shared

    /// 15 January and 15 July 2027, 12:00 UTC.
    private let january = Date(timeIntervalSince1970: 1_800_014_400)
    private let july = Date(timeIntervalSince1970: 1_815_652_800)

    private func zone(_ phrase: String) -> String? { zones.lookup(phrase: phrase)?.timeZone.identifier }
    private func label(_ phrase: String) -> String? { zones.lookup(phrase: phrase)?.label }
    /// Hours from UTC in January and July.
    private func hours(_ phrase: String) -> [Double]? {
        zones.lookup(phrase: phrase).map { match in
            [january, july].map { Double(match.timeZone.secondsFromGMT(for: $0)) / 3600 }
        }
    }

    // MARK: Abbreviations are one offset (dates item 6)

    func testEveryAbbreviationIsOneOffsetAllYear() {
        let expected: [String: Double] = [
            "UTC": 0, "GMT": 0,
            "PST": -8, "PDT": -7, "MST": -7, "MDT": -6, "CST": -6, "CDT": -5, "EST": -5, "EDT": -4,
            "AKST": -9, "AKDT": -8, "HST": -10, "AST": -4, "ADT": -3, "NST": -3.5, "NDT": -2.5,
            "BST": 1, "WET": 0, "WEST": 1, "CET": 1, "CEST": 2, "EET": 2, "EEST": 3, "MSK": 3, "SAST": 2,
            "IST": 5.5, "PKT": 5, "GST": 4, "ICT": 7, "WIB": 7, "WITA": 8, "SGT": 8, "HKT": 8, "PHT": 8,
            "MYT": 8, "JST": 9, "KST": 9,
            "AWST": 8, "ACST": 9.5, "ACDT": 10.5, "AEST": 10, "AEDT": 11, "NZST": 12, "NZDT": 13,
            "BRT": -3, "ART": -3,
        ]
        for (abbreviation, offset) in expected {
            XCTAssertEqual(hours(abbreviation), [offset, offset], abbreviation)
            XCTAssertEqual(label(abbreviation), abbreviation)
        }
        let listed = Set(TimeZoneTables.fixedOffsets.keys.map { $0.uppercased() })
            .union(TimeZoneTables.capitalsOnlyOffsets.keys)
        XCTAssertEqual(listed, Set(expected.keys), "every fixed abbreviation is checked here")
    }

    func testSeasonlessNamesFollowDaylightSaving() {
        for name in ["ET", "et", "Eastern", "eastern time", "US Eastern Time"] { XCTAssertEqual(hours(name), [-5, -4], name) }
        for name in ["CT", "Central time", "US Central"] { XCTAssertEqual(hours(name), [-6, -5], name) }
        for name in ["MT", "Mountain Time"] { XCTAssertEqual(hours(name), [-7, -6], name) }
        for name in ["PT", "pacific time"] { XCTAssertEqual(hours(name), [-8, -7], name) }
        XCTAssertEqual(hours("AET"), [11, 10])
        XCTAssertEqual(hours("Australian Eastern Time"), [11, 10])
        XCTAssertEqual(hours("NZT"), [13, 12])
        XCTAssertEqual(label("Eastern"), "US Eastern")
        XCTAssertEqual(label("ET"), "ET")
    }

    func testFullNamesOfAbbreviations() {
        XCTAssertEqual(hours("Eastern Standard Time"), [-5, -5])
        XCTAssertEqual(label("Eastern Standard Time"), "EST")
        XCTAssertEqual(hours("pacific daylight time"), [-7, -7])
        XCTAssertEqual(hours("Australian Eastern Standard Time"), [10, 10])
        XCTAssertEqual(hours("Western European Summer Time"), [1, 1])
        XCTAssertEqual(hours("Greenwich Mean Time"), [0, 0])
        for (name, abbreviation) in TimeZoneTables.fixedOffsetNames {
            XCTAssertEqual(hours(name), hours(abbreviation.uppercased()), name)
            XCTAssertNotNil(hours(name), name)
        }
    }

    func testAbbreviationsThatAreWordsNeedCapitals() {
        XCTAssertEqual(zone("ACT"), "Australia/Sydney")
        XCTAssertEqual(zone("DC"), "America/New_York")
        for word in ["act", "Act", "west", "West", "mt", "Mt", "dc"] { XCTAssertNil(zones.lookup(phrase: word), word) }
    }

    // MARK: Places (dates item 7)

    func testPlacesNamedInTheAudit() {
        let expected: [String: String] = [
            "Hawaii": "Pacific/Honolulu", "Alaska": "America/Anchorage",
            "Alice Springs": "Australia/Darwin", "Darwin": "Australia/Darwin",
            "Nepal": "Asia/Kathmandu", "Kathmandu": "Asia/Kathmandu",
            "Samoa": "Pacific/Apia", "American Samoa": "Pacific/Pago_Pago", "Fiji": "Pacific/Fiji",
            "Tonga": "Pacific/Tongatapu", "Tahiti": "Pacific/Tahiti", "Guam": "Pacific/Guam", "Bali": "Asia/Makassar",
            "NSW": "Australia/Sydney", "New South Wales": "Australia/Sydney", "Victoria": "Australia/Melbourne",
            "Queensland": "Australia/Brisbane", "Tasmania": "Australia/Hobart",
            "South Australia": "Australia/Adelaide", "Western Australia": "Australia/Perth",
            "Northern Territory": "Australia/Darwin", "Canberra": "Australia/Sydney", "Hobart": "Australia/Hobart",
            "Adelaide": "Australia/Adelaide", "Perth": "Australia/Perth", "Brisbane": "Australia/Brisbane",
            "Gold Coast": "Australia/Brisbane", "Newcastle": "Australia/Sydney", "Wollongong": "Australia/Sydney",
            "Cairns": "Australia/Brisbane", "Townsville": "Australia/Brisbane",
            "UK": "Europe/London", "England": "Europe/London", "Scotland": "Europe/London", "Britain": "Europe/London",
            "California": "America/Los_Angeles", "Arizona": "America/Phoenix", "Colorado": "America/Denver",
            "Illinois": "America/Chicago", "Massachusetts": "America/New_York", "Alberta": "America/Edmonton",
            "Saskatchewan": "America/Regina", "Nova Scotia": "America/Halifax", "El Paso": "America/Denver",
        ]
        for (place, identifier) in expected {
            for typed in [place, place.lowercased(), place.uppercased()] { XCTAssertEqual(zone(typed), identifier, typed) }
        }
    }

    func testHyphensAndApostrophesAreOptional() {
        for typed in ["Port-au-Prince", "Port au Prince", "port-au-prince", "PORT AU PRINCE", "Port\u{2011}au\u{2011}Prince"] {
            XCTAssertEqual(zone(typed), "America/Port-au-Prince", typed)
        }
        for typed in ["Porto-Novo", "Porto Novo", "porto-novo"] { XCTAssertEqual(zone(typed), "Africa/Porto-Novo", typed) }
        XCTAssertEqual(zone("Porto"), "Europe/Lisbon")
        for typed in ["Cote d'Ivoire", "Côte d\u{2019}Ivoire", "cote divoire"] { XCTAssertEqual(zone(typed), "Africa/Abidjan", typed) }
        for typed in ["St John's", "St. John's", "Saint Johns"] { XCTAssertEqual(zone(typed), "America/St_Johns", typed) }
        for typed in ["Guinea-Bissau", "guinea bissau"] { XCTAssertEqual(zone(typed), "Africa/Bissau", typed) }
        XCTAssertEqual(zone("Timor-Leste"), "Asia/Dili")
        XCTAssertEqual(zone("N'Djamena"), "Africa/Ndjamena")
        XCTAssertEqual(zone("Trinidad & Tobago"), "America/Port_of_Spain")
        for bad in ["-", "sydney-", "-sydney", "gmt-", "utc-", "pst-2"] { XCTAssertNil(zones.lookup(phrase: bad), bad) }
    }

    /// A name shared by two places is refused, or its label says which one was meant.
    func testAmbiguousPlaces() {
        for phrase in ["georgia", "birmingham", "congo", "cambridge", "hamilton", "richmond",
                       // More than one time in one country, state or province.
                       "usa", "america", "united states", "canada", "australia", "russia", "brazil", "mexico", "indonesia",
                       "mongolia", "chile", "texas", "florida", "tennessee", "kentucky", "indiana", "nebraska", "ontario"] {
            XCTAssertNil(zones.lookup(phrase: phrase), phrase)
        }
        XCTAssertEqual(label("washington"), "Washington DC")
        XCTAssertEqual(zone("washington state"), "America/Los_Angeles")
        XCTAssertEqual(label("san jose"), "San Jose, California")
        XCTAssertEqual(zone("san jose costa rica"), "America/Costa_Rica")
        XCTAssertEqual(label("portland"), "Portland, Oregon")
        XCTAssertEqual(zone("portland maine"), "America/New_York")
        XCTAssertEqual(label("valencia"), "Valencia, Spain")
        XCTAssertEqual(label("newcastle"), "Newcastle, NSW")
        XCTAssertEqual(zone("newcastle upon tyne"), "Europe/London")
        XCTAssertEqual(zone("san juan"), "America/Puerto_Rico")
        XCTAssertEqual(label("san juan"), "San Juan, Puerto Rico")
        XCTAssertEqual(label("norfolk"), "Norfolk Island")
        XCTAssertEqual(label("cordoba"), "Cordoba, Argentina")
        XCTAssertEqual(zone("republic of georgia"), "Asia/Tbilisi")
        XCTAssertEqual(zone("georgia usa"), "America/New_York")
    }

    /// Each system city name finds a zone with that zone's own clock (a few cities share a name).
    func testEverySystemCityFindsItsOwnZone() {
        for identifier in TimeZone.knownTimeZoneIdentifiers where identifier.contains("/") {
            let city = identifier.split(separator: "/").last!.replacingOccurrences(of: "_", with: " ")
            guard !TimeZoneTables.excludedCityWords.contains(city.lowercased()), city != "San Juan" else { continue }
            let real = TimeZone(identifier: identifier)!
            let expected = [january, july].map { Double(real.secondsFromGMT(for: $0)) / 3600 }
            for typed in [city, city.lowercased(), city.replacingOccurrences(of: "-", with: " ")] {
                XCTAssertEqual(hours(typed), expected, typed)
            }
        }
        // The names left out as everyday words can still be reached.
        for (phrase, identifier) in ["center north dakota": "America/North_Dakota/Center", "oral kazakhstan": "Asia/Oral",
                                     "wake island": "Pacific/Wake", "troll station": "Antarctica/Troll",
                                     "resolute bay": "America/Resolute", "easter island": "Pacific/Easter",
                                     "christmas island": "Indian/Christmas", "reunion island": "Indian/Reunion",
                                     "midway island": "Pacific/Midway", "san juan argentina": "America/Argentina/San_Juan"] {
            XCTAssertEqual(zone(phrase), identifier, phrase)
        }
    }

    func testMaxPhraseWordsCoversEveryPhrase() {
        let phrases = TimeZoneTables.aliases.map(\.phrase) + TimeZoneTables.fixedOffsetNames.keys
        for phrase in phrases {
            XCTAssertLessThanOrEqual(PhraseText.wordCount(phrase), zones.maxPhraseWords, phrase)
        }
        XCTAssertEqual(zones.maxPhraseWords, 5)
        XCTAssertEqual(zone("St. Vincent and the Grenadines"), "America/St_Vincent")
    }

    // MARK: Currency decimals (money item 15)

    private let currencies = CurrencyCatalog.shared

    /// Minor units from ISO 4217 list one: every code not named here has two.
    func testDecimalsFollowISO4217() {
        let zero: Set<String> = ["BIF", "CLP", "DJF", "GNF", "ISK", "JPY", "KMF", "KRW", "PYG", "RWF", "UGX", "VND",
                                 "VUV", "XAF", "XOF", "XPF"]
        let three: Set<String> = ["BHD", "IQD", "JOD", "KWD", "LYD", "OMR", "TND"]
        for info in currencies.all where !info.isCrypto {
            XCTAssertEqual(info.decimals, zero.contains(info.code) ? 0 : three.contains(info.code) ? 3 : 2, info.code)
        }
        for code in zero.union(three) { XCTAssertNotNil(currencies.info(code: code), code) }
    }

    // MARK: Codes in lower case, metals (money item 4)

    func testLookupCodeInAConversion() {
        for info in currencies.all {
            for typed in [info.code, info.code.lowercased(), info.code.capitalized] {
                XCTAssertEqual(currencies.lookupCode(typed, allowingAmbiguous: true)?.code, info.code, typed)
            }
        }
        for code in ["try", "rub", "pen", "cop", "ron", "mad", "sol", "dot", "link", "all", "top"] {
            XCTAssertNil(currencies.lookupCode(code), code)
            XCTAssertNil(currencies.lookupCode(code.capitalized), code)
            XCTAssertNil(currencies.lookup(phrase: code), "prose stays prose: \(code)")
            XCTAssertEqual(currencies.lookupCode(code.uppercased())?.code, code.uppercased())
        }
        XCTAssertEqual(currencies.lookupCode("usd")?.code, "USD")
        XCTAssertEqual(currencies.lookupCode("matic", allowingAmbiguous: true)?.code, "POL")
        XCTAssertEqual(currencies.lookupCode("xbt", allowingAmbiguous: true)?.code, "BTC")
        for unknown in ["", "kr", "dollar", "euro", "uds", "one", "won", "us dollar", "$"] {
            XCTAssertNil(currencies.lookupCode(unknown, allowingAmbiguous: true), unknown)
        }
    }

    func testMetalsAreKnownButHaveNoRate() {
        for code in ["XAU", "XAG", "XPT", "XPD"] {
            for typed in [code, code.lowercased()] {
                XCTAssertEqual(currencies.lookup(phrase: typed)?.code, code)
                XCTAssertEqual(currencies.lookupCode(typed)?.code, code)
                XCTAssertTrue(currencies.isMetal(typed))
            }
            XCTAssertEqual(currencies.info(code: code)?.isCrypto, false)
            XCTAssertNil(RateTable.bundled.rate(code), code)
            XCTAssertNil(RateTable.bundled.convert(1, from: code, to: "USD"), code)
            XCTAssertFalse(currencies.all.contains { $0.code == code })
        }
        for word in ["gold", "silver", "platinum", "palladium", "gold ounce", "silver ounce"] {
            XCTAssertNil(currencies.lookup(phrase: word), word)
        }
        XCTAssertFalse(currencies.isMetal("USD"))
    }

    // MARK: Everyday words and symbols (money items 14, 16, 22)

    func testEverydayCurrencyWords() {
        for word in ["won", "Won", "real", "rand", "pound", "Pounds", "mark", "crown", "franc", "peso", "pesos", "dollar",
                     "dollars", "bucks", "quid", "sol", "dong"] {
            XCTAssertTrue(currencies.isEverydayWord(word), word)
        }
        for word in ["yen", "euro", "euros", "yuan", "rupees", "baht", "bitcoin", "us dollars", "korean won", "british pounds",
                     "usd", "GBP", ""] {
            XCTAssertFalse(currencies.isEverydayWord(word), word)
        }
        // They still name their currency; asking for money context is the engine's job.
        XCTAssertEqual(currencies.lookup(phrase: "won")?.code, "KRW")
        XCTAssertEqual(currencies.lookup(phrase: "pounds")?.code, "GBP")
        XCTAssertEqual(currencies.lookup(phrase: "real")?.code, "BRL")
    }

    func testSymbolsLongestFirst() {
        let symbols = currencies.symbolsLongestFirst
        XCTAssertEqual(Set(symbols).count, symbols.count)
        XCTAssertEqual(symbols.map(\.count), symbols.map(\.count).sorted(by: >))
        for symbol in ["CN¥", "元", "円", "zł", "Ξ", "US$", "NZ$", "€", "¥", "$"] { XCTAssertTrue(symbols.contains(symbol), symbol) }
        for symbol in ["kr", "¢", "Rs"] {
            XCTAssertFalse(symbols.contains(symbol), symbol)
            XCTAssertNil(currencies.currency(forSymbol: symbol), symbol)
        }
        for symbol in symbols where symbol != "$" { XCTAssertNotNil(currencies.currency(forSymbol: symbol), symbol) }
        XCTAssertEqual(symbols.count, CurrencyTables.unambiguousSymbols.count + 1)
        for info in currencies.all { if let symbol = info.symbol { XCTAssertTrue(symbols.contains(symbol), info.code) } }

        let expected = ["CN¥": "CNY", "元": "CNY", "円": "JPY", "zł": "PLN", "Zł": "PLN", "Ξ": "ETH", "FJ$": "FJD",
                        "EC$": "XCD", "TT$": "TTD", "J$": "JMD", "BZ$": "BZD"]
        for (symbol, code) in expected { XCTAssertEqual(currencies.currency(forSymbol: symbol)?.code, code, symbol) }
    }
}
