import Foundation

public struct CurrencyInfo: Sendable, Hashable {
    /// Upper-case code: ISO 4217 ("USD") or a crypto ticker ("BTC").
    public let code: String
    /// English name, e.g. "US Dollar".
    public let name: String
    /// Display symbol if the currency has a well-known one ("$", "€", "£"), else nil.
    public let symbol: String?
    /// Lower-case phrases that mean this currency: code, name, plural, aliases.
    ///
    /// The lower-case code is listed only when it cannot be mistaken for an ordinary word or a
    /// unit ("usd" is listed, "try" is not); `CurrencyCatalog.lookup(phrase:)` still accepts such
    /// a code when it is written in upper case.
    public let phrases: [String]
    /// Usual number of decimal places (2 for most, 0 for JPY, 3 for KWD, up to 8 for crypto).
    public let decimals: Int
    public let isCrypto: Bool

    public init(code: String, name: String, symbol: String?, phrases: [String], decimals: Int, isCrypto: Bool) {
        self.code = code; self.name = name; self.symbol = symbol
        self.phrases = phrases; self.decimals = decimals; self.isCrypto = isCrypto
    }
}
