import Foundation

/// Where live rates come from, and how each source's JSON is read. All three sources are free,
/// need no key, and are asked with a plain GET that carries nothing about the user.
enum RateFeed {
    struct Source: Equatable {
        let name: String
        let url: URL
    }

    /// Tried in this order; the first one that answers with usable rates wins.
    static let sources: [Source] = [
        Source(name: "jsDelivr currency-api",
               url: URL(string: "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.json")!),
        Source(name: "currency-api mirror",
               url: URL(string: "https://latest.currency-api.pages.dev/v1/currencies/usd.json")!),
        Source(name: "Frankfurter",
               url: URL(string: "https://api.frankfurter.dev/v1/latest?base=USD")!),
    ]

    /// A payload with fewer usable currencies than this (besides USD) is treated as broken.
    static let minimumRateCount = 5

    struct Payload: Equatable {
        /// The feed's own publication day (00:00 UTC), when it states one.
        let published: Date?
        /// Units per 1 USD, upper-case keys, including "USD": 1.
        let rates: [String: Double]
    }

    enum Failure: Error, LocalizedError, Equatable {
        case notJSON
        case unknownShape
        case tooFewRates(Int)
        case badStatus(Int)
        case noSources

        var errorDescription: String? {
            switch self {
            case .notJSON: return "The rate service sent something that is not JSON."
            case .unknownShape: return "The rate service sent data in an unexpected format."
            case .tooFewRates(let count): return "The rate service sent only \(count) usable rates."
            case .badStatus(let code): return "The rate service answered with HTTP \(code)."
            case .noSources: return "No rate service is configured."
            }
        }
    }

    /// Reads either payload shape:
    ///
    ///     {"date": "2026-12-22", "usd": {"aud": 1.54, "btc": 0.0000223}}          currency-api
    ///     {"date": "2026-12-22", "base": "USD", "rates": {"AUD": 1.54}}           Frankfurter
    ///
    /// Keeps only finite, positive numbers, upper-cases the codes, and re-bases on USD when the
    /// payload uses another base. When `known` is given, other codes are dropped.
    static func parse(_ data: Data, keeping known: Set<String>? = nil) throws -> Payload {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { throw Failure.notJSON }
        guard let object = root as? [String: Any] else { throw Failure.unknownShape }

        let raw: [String: Any]
        var base = "USD"
        if let usd = object["usd"] as? [String: Any] {
            raw = usd
        } else if let rates = object["rates"] as? [String: Any] {
            raw = rates
            if let stated = object["base"] as? String, !stated.isEmpty { base = stated.uppercased() }
        } else {
            throw Failure.unknownShape
        }

        var rates: [String: Double] = [:]
        for (key, value) in raw {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { continue }
            let rate = number.doubleValue
            guard rate.isFinite, rate > 0 else { continue }
            rates[key.uppercased()] = rate
        }

        if base != "USD" {
            // The numbers are per unit of `base`; turn them into per-dollar numbers.
            guard let dollarsPerBase = rates["USD"] else { throw Failure.unknownShape }
            rates[base] = 1
            rates = rates.mapValues { $0 / dollarsPerBase }
        }
        rates["USD"] = 1

        if let known { rates = rates.filter { known.contains($0.key) || $0.key == "USD" } }
        guard rates.count - 1 >= minimumRateCount else { throw Failure.tooFewRates(rates.count - 1) }
        return Payload(published: (object["date"] as? String).flatMap(day), rates: rates)
    }

    /// "2026-12-22" → that day at 00:00 UTC.
    static func day(_ text: String) -> Date? {
        let parts = text.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        guard components.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: components)
    }
}
