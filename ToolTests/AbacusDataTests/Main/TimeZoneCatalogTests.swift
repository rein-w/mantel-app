import XCTest
@testable import AbacusData

final class TimeZoneCatalogTests: XCTestCase {
    private let catalog = TimeZoneCatalog.shared

    private func zone(_ phrase: String) -> String? { catalog.lookup(phrase: phrase)?.timeZone.identifier }
    private func label(_ phrase: String) -> String? { catalog.lookup(phrase: phrase)?.label }
    private func offset(_ phrase: String) -> Int? { catalog.lookup(phrase: phrase)?.timeZone.secondsFromGMT() }

    // MARK: Abbreviations

    func testAbbreviations() {
        // Hours from UTC, the same in January and July: an abbreviation names one offset.
        let expected: [String: Double] = [
            "pst": -8, "pdt": -7, "mst": -7, "mdt": -6, "cst": -6, "cdt": -5, "est": -5, "edt": -4,
            "akst": -9, "hst": -10, "ast": -4, "nst": -3.5, "bst": 1, "wet": 0,
            "cet": 1, "cest": 2, "eet": 2, "eest": 3, "msk": 3, "ist": 5.5, "pkt": 5, "gst": 4,
            "ict": 7, "wib": 7, "sgt": 8, "hkt": 8, "jst": 9, "kst": 9, "awst": 8,
            "acst": 9.5, "acdt": 10.5, "aest": 10, "aedt": 11, "nzst": 12, "nzdt": 13,
            "brt": -3, "art": -3,
        ]
        let january = Date(timeIntervalSince1970: 1_799_000_000)
        let july = january.addingTimeInterval(182 * 86_400)
        for (abbreviation, hours) in expected {
            for typed in [abbreviation, abbreviation.uppercased()] {
                let zone = catalog.lookup(phrase: typed)?.timeZone
                XCTAssertEqual(zone?.secondsFromGMT(for: january), Int(hours * 3600), typed)
                XCTAssertEqual(zone?.secondsFromGMT(for: july), Int(hours * 3600), typed)
            }
            XCTAssertEqual(label(abbreviation), abbreviation.uppercased(), abbreviation)
        }
        // Seasonless names follow the clocks of the place.
        for (abbreviation, identifier) in ["pt": "America/Los_Angeles", "ct": "America/Chicago", "et": "America/New_York"] {
            XCTAssertEqual(zone(abbreviation), identifier, abbreviation)
            XCTAssertEqual(zone(abbreviation.uppercased()), identifier, abbreviation)
            XCTAssertEqual(label(abbreviation), abbreviation.uppercased(), abbreviation)
        }
    }

    func testUTCAndGMT() {
        XCTAssertEqual(offset("utc"), 0)
        XCTAssertEqual(offset("GMT"), 0)
        XCTAssertEqual(label("utc"), "UTC")
        XCTAssertEqual(label("Gmt"), "GMT")
    }

    func testAbbreviationsAreCaseInsensitiveAndTrimmed() {
        XCTAssertEqual(offset("PsT"), -8 * 3600)
        XCTAssertEqual(offset("  aest "), 10 * 3600)
        XCTAssertEqual(label("Aest"), "AEST")
    }

    // MARK: Offsets

    func testFixedOffsets() {
        XCTAssertEqual(offset("gmt+2"), 2 * 3600)
        XCTAssertEqual(offset("utc-5"), -5 * 3600)
        XCTAssertEqual(offset("utc+5:30"), 5 * 3600 + 30 * 60)
        XCTAssertEqual(offset("gmt +10"), 10 * 3600)
        XCTAssertEqual(offset("UTC + 10"), 10 * 3600)
        XCTAssertEqual(offset("utc+05:45"), 5 * 3600 + 45 * 60)
        XCTAssertEqual(offset("utc+0530"), 5 * 3600 + 30 * 60)
        XCTAssertEqual(offset("utc-03:30"), -(3 * 3600 + 30 * 60))
        XCTAssertEqual(offset("utc\u{2212}8"), -8 * 3600)
        XCTAssertEqual(offset("utc+14"), 14 * 3600)
        XCTAssertEqual(offset("utc-12"), -12 * 3600)
        XCTAssertEqual(offset("utc+0"), 0)
    }

    func testFixedOffsetLabels() {
        XCTAssertEqual(label("utc+5:30"), "UTC+5:30")
        XCTAssertEqual(label("UTC-5"), "UTC-5")
        XCTAssertEqual(label("utc+05:00"), "UTC+5")
        XCTAssertEqual(label("utc+9:05"), "UTC+9:05")
        XCTAssertEqual(label("gmt+2"), "GMT+2")
        XCTAssertEqual(label("gmt +10"), "GMT+10")
    }

    func testFixedOffsetsDoNotFollowDaylightSaving() throws {
        let zone = try XCTUnwrap(catalog.lookup(phrase: "utc+1")).timeZone
        let january = Date(timeIntervalSince1970: 1_799_000_000)
        let july = january.addingTimeInterval(182 * 86_400)
        XCTAssertEqual(zone.secondsFromGMT(for: january), 3600)
        XCTAssertEqual(zone.secondsFromGMT(for: july), 3600)
    }

    func testMalformedOffsetsAreRejected() {
        for bad in ["utc+", "utc+15", "utc-13", "utc+5:3", "utc+5:60", "utc+5:300", "utc+abc", "utc5", "gmt+1:", "utc++2",
                    "utc+123", "utc+12345", "pst+2", "+5", "utc+1 2 3 4"] {
            XCTAssertNil(catalog.lookup(phrase: bad), bad)
        }
    }

    // MARK: Cities

    func testCitiesThatAreZoneNames() {
        let expected: [String: (zone: String, label: String)] = [
            "sydney": ("Australia/Sydney", "Sydney"),
            "new york": ("America/New_York", "New York"),
            "los angeles": ("America/Los_Angeles", "Los Angeles"),
            "ho chi minh": ("Asia/Ho_Chi_Minh", "Ho Chi Minh"),
            "hong kong": ("Asia/Hong_Kong", "Hong Kong"),
            "kuala lumpur": ("Asia/Kuala_Lumpur", "Kuala Lumpur"),
            "buenos aires": ("America/Argentina/Buenos_Aires", "Buenos Aires"),
            "sao paulo": ("America/Sao_Paulo", "Sao Paulo"),
            "mexico city": ("America/Mexico_City", "Mexico City"),
            "dar es salaam": ("Africa/Dar_es_Salaam", "Dar es Salaam"),
            "port-au-prince": ("America/Port-au-Prince", "Port-au-Prince"),
            "port au prince": ("America/Port-au-Prince", "Port-au-Prince"),
            "london": ("Europe/London", "London"),
            "tokyo": ("Asia/Tokyo", "Tokyo"),
            "singapore": ("Asia/Singapore", "Singapore"),
            "auckland": ("Pacific/Auckland", "Auckland"),
            "melbourne": ("Australia/Melbourne", "Melbourne"),
            "perth": ("Australia/Perth", "Perth"),
            "st johns": ("America/St_Johns", "St Johns"),
        ]
        for (phrase, match) in expected {
            XCTAssertEqual(zone(phrase), match.zone, phrase)
            XCTAssertEqual(label(phrase), match.label, phrase)
            XCTAssertEqual(zone(phrase.uppercased()), match.zone, phrase)
            XCTAssertEqual(zone(phrase.capitalized), match.zone, phrase)
        }
        XCTAssertEqual(zone("São Paulo"), "America/Sao_Paulo")
        XCTAssertEqual(zone("New   York"), "America/New_York")
        XCTAssertEqual(zone("St. Johns"), "America/St_Johns")
    }

    func testEveryKnownZoneIsReachableByItsCity() {
        for identifier in TimeZone.knownTimeZoneIdentifiers where identifier.contains("/") {
            let city = identifier.split(separator: "/").last!.replacingOccurrences(of: "_", with: " ")
            if TimeZoneTables.excludedCityWords.contains(city.lowercased()) {
                XCTAssertNil(catalog.lookup(phrase: city), city)
            } else {
                XCTAssertNotNil(catalog.lookup(phrase: city), city)
            }
        }
    }

    func testCityAliases() {
        let expected: [String: String] = [
            "san francisco": "America/Los_Angeles", "seattle": "America/Los_Angeles",
            "las vegas": "America/Los_Angeles", "san diego": "America/Los_Angeles",
            "boston": "America/New_York", "washington": "America/New_York",
            "washington dc": "America/New_York", "miami": "America/New_York",
            "atlanta": "America/New_York", "philadelphia": "America/New_York",
            "dallas": "America/Chicago", "houston": "America/Chicago", "austin": "America/Chicago",
            "mumbai": "Asia/Kolkata", "delhi": "Asia/Kolkata", "new delhi": "Asia/Kolkata",
            "bangalore": "Asia/Kolkata", "bengaluru": "Asia/Kolkata", "chennai": "Asia/Kolkata",
            "hyderabad": "Asia/Kolkata",
            "beijing": "Asia/Shanghai", "shenzhen": "Asia/Shanghai", "guangzhou": "Asia/Shanghai",
            "canberra": "Australia/Sydney", "wollongong": "Australia/Sydney",
            "gold coast": "Australia/Brisbane",
            "osaka": "Asia/Tokyo", "kyoto": "Asia/Tokyo",
            "munich": "Europe/Berlin", "frankfurt": "Europe/Berlin", "hamburg": "Europe/Berlin",
            "barcelona": "Europe/Madrid", "milan": "Europe/Rome", "geneva": "Europe/Zurich",
            "edinburgh": "Europe/London", "manchester": "Europe/London",
            "wellington": "Pacific/Auckland",
            "uk": "Europe/London", "england": "Europe/London", "japan": "Asia/Tokyo",
            "india": "Asia/Kolkata", "germany": "Europe/Berlin", "france": "Europe/Paris",
            "spain": "Europe/Madrid", "italy": "Europe/Rome", "new zealand": "Pacific/Auckland",
        ]
        for (phrase, identifier) in expected {
            XCTAssertEqual(zone(phrase), identifier, phrase)
            XCTAssertEqual(zone(phrase.capitalized), identifier, phrase)
        }
        XCTAssertEqual(label("san francisco"), "San Francisco")
        XCTAssertEqual(label("SAN FRANCISCO"), "San Francisco")
        XCTAssertEqual(label("uk"), "UK")
        XCTAssertEqual(label("washington dc"), "Washington DC")
        XCTAssertEqual(label("Washington D.C."), "Washington DC")
        XCTAssertEqual(label("new zealand"), "New Zealand")
        XCTAssertEqual(label("düsseldorf"), "Düsseldorf")
    }

    func testEveryCuratedEntryResolves() {
        for (abbreviation, identifier) in TimeZoneTables.abbreviations {
            XCTAssertNotNil(TimeZone(identifier: identifier), "\(abbreviation) → \(identifier)")
            XCTAssertNotNil(catalog.lookup(phrase: abbreviation), abbreviation)
        }
        for alias in TimeZoneTables.aliases {
            XCTAssertNotNil(TimeZone(identifier: alias.zone), "\(alias.phrase) → \(alias.zone)")
            XCTAssertEqual(alias.phrase, PhraseText.normalize(alias.phrase), "aliases are stored normalised")
            XCTAssertEqual(zone(alias.phrase), alias.zone, alias.phrase)
            XCTAssertEqual(label(alias.phrase), alias.label, alias.phrase)
        }
        XCTAssertEqual(Set(TimeZoneTables.aliases.map(\.phrase)).count, TimeZoneTables.aliases.count, "no alias twice")
    }

    func testUnknownPhrases() {
        for unknown in ["", "   ", "atlantis", "nowhere city", "xyz", "time", "in", "tomorrow", "pm",
                        "christmas", "easter", "center", "wake", "midway", "oral", "new", "york new"] {
            XCTAssertNil(catalog.lookup(phrase: unknown), unknown)
        }
        XCTAssertEqual(zone("christmas island"), "Indian/Christmas")
        XCTAssertEqual(zone("easter island"), "Pacific/Easter")
    }

    func testMaxPhraseWordsIsTheTrueMaximum() {
        var widest = 3  // "gmt + 10"
        for alias in TimeZoneTables.aliases { widest = max(widest, alias.phrase.split(separator: " ").count) }
        for identifier in TimeZone.knownTimeZoneIdentifiers {
            let city = identifier.split(separator: "/").last!
            widest = max(widest, city.split(whereSeparator: { $0 == "_" || $0 == "-" }).count)
        }
        XCTAssertEqual(catalog.maxPhraseWords, widest)
        XCTAssertNotNil(catalog.lookup(phrase: "ho chi minh city"))
        XCTAssertGreaterThanOrEqual(catalog.maxPhraseWords, 4)
    }
}
