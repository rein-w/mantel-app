import Foundation

public struct TimeZoneMatch: Sendable {
    public let timeZone: TimeZone
    /// Short label for display, e.g. "PST", "Sydney", "UTC".
    public let label: String

    public init(timeZone: TimeZone, label: String) {
        self.timeZone = timeZone; self.label = label
    }
}

public final class TimeZoneCatalog: Sendable {
    public static let shared = TimeZoneCatalog()

    /// Largest number of words in any phrase.
    public let maxPhraseWords: Int

    private struct Entry {
        let zone: TimeZone
        let label: String
    }

    /// Normalised phrase → zone and label, for abbreviations, cities and aliases.
    private let entries: [String: Entry]
    /// Abbreviations accepted only in capitals ("ACT", "WEST"), exactly as typed.
    private let capitalEntries: [String: Entry]

    public init() {
        var table: [String: Entry] = [:]
        // Offsets may be typed with spaces round the sign: "gmt + 10" is three words.
        var widest = 3

        func add(_ phrase: String, zone: TimeZone?, label: String) {
            let key = TimeZoneCatalog.key(phrase)
            guard let zone, !key.isEmpty, table[key] == nil else { return }
            table[key] = Entry(zone: zone, label: label)
            widest = max(widest, PhraseText.wordCount(key))
        }

        // Earlier entries win: abbreviations, then the curated places, then every zone's city.
        for (abbreviation, minutes) in TimeZoneTables.fixedOffsets {
            add(abbreviation, zone: TimeZone(secondsFromGMT: minutes * 60), label: abbreviation.uppercased())
        }
        for (name, abbreviation) in TimeZoneTables.fixedOffsetNames {
            let label = abbreviation.uppercased()
            guard let minutes = TimeZoneTables.fixedOffsets[abbreviation] ?? TimeZoneTables.capitalsOnlyOffsets[label] else { continue }
            add(name, zone: TimeZone(secondsFromGMT: minutes * 60), label: label)
        }
        for (abbreviation, zone) in TimeZoneTables.abbreviations {
            add(abbreviation, zone: TimeZone(identifier: zone), label: abbreviation.uppercased())
        }
        for alias in TimeZoneTables.aliases {
            add(alias.phrase, zone: TimeZone(identifier: alias.zone), label: alias.label)
        }
        for alias in TimeZoneTables.aliases where alias.phrase.hasPrefix("st ") {
            add("saint " + alias.phrase.dropFirst(3), zone: TimeZone(identifier: alias.zone), label: alias.label)
        }
        for identifier in TimeZone.knownTimeZoneIdentifiers.sorted(by: TimeZoneCatalog.isMoreObvious) {
            guard let component = identifier.split(separator: "/").last, identifier.contains("/") else { continue }
            let city = component.replacingOccurrences(of: "_", with: " ")
            guard !TimeZoneTables.excludedCityWords.contains(PhraseText.normalize(city)) else { continue }
            let zone = TimeZone(identifier: identifier)
            add(city, zone: zone, label: city)
            if city.hasPrefix("St ") { add("saint " + city.dropFirst(3), zone: zone, label: city) }
        }

        var capitals: [String: Entry] = [:]
        for (abbreviation, minutes) in TimeZoneTables.capitalsOnlyOffsets {
            capitals[abbreviation] = TimeZone(secondsFromGMT: minutes * 60).map { Entry(zone: $0, label: abbreviation) }
        }
        for place in TimeZoneTables.capitalsOnlyPlaces {
            capitals[place.typed] = TimeZone(identifier: place.zone).map { Entry(zone: $0, label: place.label) }
        }

        entries = table
        capitalEntries = capitals
        maxPhraseWords = widest
    }

    /// Abbreviations ("pst", "aest", "utc"), cities, states and countries ("new york", "hawaii",
    /// "nepal") and offsets ("gmt+2"), in any case, with or without hyphens and apostrophes.
    /// Pass the text as it was typed: a few abbreviations that are also words ("ACT", "WEST",
    /// "MT") count only in capitals.
    ///
    /// An abbreviation is one fixed offset all year ("AEST" is always UTC+10); a place follows
    /// its own daylight saving. Nil means the phrase is not a place or zone this app knows.
    public func lookup(phrase: String) -> TimeZoneMatch? {
        if let entry = entries[TimeZoneCatalog.key(phrase)] ?? capitalEntries[PhraseText.collapseSpaces(phrase)] {
            return TimeZoneMatch(timeZone: entry.zone, label: entry.label)
        }
        return TimeZoneCatalog.fixedOffset(PhraseText.normalize(phrase))
    }

    // MARK: - Helpers

    /// How a place name is compared: normalised, with a space for each hyphen inside a name and
    /// "and" for "&". "Port-au-Prince" → "port au prince"; "utc-5" and "utc-" are left alone.
    static func key(_ phrase: String) -> String {
        let text = Array(PhraseText.normalize(phrase))
        let hyphens: Set<Character> = ["-", "\u{2010}", "\u{2011}", "\u{2013}"]
        var result = ""
        for (i, ch) in text.enumerated() {
            if hyphens.contains(ch), i > 0, i + 1 < text.count, text[i - 1].isLetter, text[i + 1].isLetter {
                result.append(" ")
            } else if ch == "&" {
                result += " and "
            } else {
                result.append(ch)
            }
        }
        return PhraseText.collapseSpaces(result)
    }

    /// Orders zone names so that, should two share a city name, the better-known one is seen
    /// first: a plain "Region/City" name before a three-part one, then alphabetically.
    private static func isMoreObvious(_ a: String, _ b: String) -> Bool {
        let depthA = a.split(separator: "/").count, depthB = b.split(separator: "/").count
        return depthA != depthB ? depthA < depthB : a < b
    }

    /// "utc+5:30", "gmt-5", "gmt +10", "utc+0530" → a fixed-offset zone labelled "UTC+5:30".
    /// The input is already lower case.
    static func fixedOffset(_ text: String) -> TimeZoneMatch? {
        let prefix: String
        if text.hasPrefix("utc") { prefix = "UTC" } else if text.hasPrefix("gmt") { prefix = "GMT" } else { return nil }
        // Spaces are allowed round the sign only: "gmt + 10", never "utc+1 0".
        var rest = text.dropFirst(3).drop(while: { $0 == " " })
        guard let signCharacter = rest.first else { return nil }
        let sign: Int
        switch signCharacter {
        case "+": sign = 1
        case "-", "\u{2212}", "\u{2013}": sign = -1
        default: return nil
        }
        rest = rest.dropFirst().drop(while: { $0 == " " })

        let hours: Int, minutes: Int
        let parts = rest.split(separator: ":", omittingEmptySubsequences: false)
        func number(_ digits: Substring, maxLength: Int) -> Int? {
            guard !digits.isEmpty, digits.count <= maxLength, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            return Int(digits)
        }
        if parts.count == 2 {
            guard let h = number(parts[0], maxLength: 2), parts[1].count == 2, let m = number(parts[1], maxLength: 2) else { return nil }
            hours = h; minutes = m
        } else if parts.count == 1, rest.count == 4 {
            guard let h = number(rest.prefix(2), maxLength: 2), let m = number(rest.suffix(2), maxLength: 2) else { return nil }
            hours = h; minutes = m
        } else if parts.count == 1 {
            guard let h = number(rest, maxLength: 2) else { return nil }
            hours = h; minutes = 0
        } else {
            return nil
        }

        // Real offsets run from UTC-12 to UTC+14.
        let seconds = hours * 3600 + minutes * 60
        guard minutes < 60, seconds <= (sign > 0 ? 14 : 12) * 3600,
              let zone = TimeZone(secondsFromGMT: sign * seconds) else { return nil }
        var label = prefix + (sign > 0 ? "+" : "-") + String(hours)
        if minutes != 0 { label += ":" + (minutes < 10 ? "0" : "") + String(minutes) }
        return TimeZoneMatch(timeZone: zone, label: label)
    }
}
