import Foundation

public struct RateTable: Sendable, Codable, Equatable {
    /// Always "USD".
    public var base: String
    /// When these rates were fetched; for the bundled snapshot, when they were published.
    public var date: Date
    /// Units of each currency per 1 USD. Keys are upper-case; includes "USD": 1.
    public var rates: [String: Double]
    /// True when this is the snapshot shipped with the app, not live data.
    public var isBundled: Bool
    /// The day the provider says it published these rates; nil when it gave none.
    public var published: Date?
    /// Currencies whose rate is not part of the latest fetch but was kept from an earlier table,
    /// with the date of that rate. Upper-case codes; nil when every rate belongs to this table.
    public var olderDates: [String: Date]?

    public init(base: String = "USD", date: Date, rates: [String: Double], isBundled: Bool,
                published: Date? = nil, olderDates: [String: Date]? = nil) {
        self.base = base; self.date = date; self.rates = rates; self.isBundled = isBundled
        self.published = published; self.olderDates = olderDates
    }

    /// The date to show for these rates: the provider's own, or the fetch time if it gave none.
    public var publishedOrFetched: Date { published ?? date }

    /// The date of one currency's rate, which is older than the table's when that currency was
    /// missing from the latest fetch. Nil when the currency has no rate.
    public func rateDate(_ code: String) -> Date? {
        guard rate(code) != nil else { return nil }
        return olderDates?[code.uppercased()] ?? publishedOrFetched
    }

    public func rate(_ code: String) -> Double? { rates[code.uppercased()] }

    /// Converts an amount between two currencies, or nil when either one has no rate.
    public func convert(_ amount: Double, from: String, to: String) -> Double? {
        guard let f = rate(from), let t = rate(to), f != 0 else { return nil }
        // Same currency: hand the amount back untouched rather than through a divide and multiply.
        if from.uppercased() == to.uppercased() { return amount }
        return amount / f * t
    }
}

extension RateTable {
    /// The snapshot compiled into the app, used until live rates have been loaded or fetched.
    static let bundled: RateTable = {
        var rates = BundledRates.fiat.merging(BundledRates.crypto) { fiat, _ in fiat }
        rates["USD"] = 1
        return RateTable(date: BundledRates.date, rates: rates, isBundled: true, published: BundledRates.date)
    }()

    /// This table with every currency it lacks taken from `other`, so that no currency disappears
    /// when a source carries fewer of them. Those keep their own date in `olderDates`. A rate this
    /// table itself kept from earlier gives way to a more recent one in `other`.
    func filled(from other: RateTable) -> RateTable {
        var result = self
        var older = olderDates ?? [:]
        for (code, rate) in other.rates where code != "USD" {
            guard let theirs = other.rateDate(code) else { continue }
            if rates[code] != nil {
                guard let ours = older[code], ours < theirs else { continue }
            }
            result.rates[code] = rate
            older[code] = theirs
        }
        result.olderDates = older.isEmpty ? nil : older
        return result
    }

    /// A copy that is safe to use whatever its origin: upper-case keys, only finite positive
    /// rates, base USD with "USD": 1. Nil when the result would hold no other currency.
    func sanitized() -> RateTable? {
        guard base.uppercased() == "USD" else { return nil }
        var clean: [String: Double] = [:]
        for (code, rate) in rates where rate.isFinite && rate > 0 { clean[code.uppercased()] = rate }
        clean["USD"] = 1
        guard clean.count > 1 else { return nil }
        var older: [String: Date] = [:]
        for (code, day) in olderDates ?? [:] where clean[code.uppercased()] != nil && code.uppercased() != "USD" {
            older[code.uppercased()] = day
        }
        return RateTable(base: "USD", date: date, rates: clean, isBundled: isBundled,
                         published: published, olderDates: older.isEmpty ? nil : older)
    }
}
