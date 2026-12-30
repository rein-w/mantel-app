import Foundation

public final class CurrencyCatalog: Sendable {
    public static let shared = CurrencyCatalog()

    /// Every known currency: the major fiat currencies first, then the other fiat currencies in
    /// code order, then crypto. Precious metals are not listed: they are recognised by code but
    /// have no rates (see `isMetal`).
    public let all: [CurrencyInfo]
    /// Largest number of words in any phrase (for greedy multi-word matching).
    public let maxPhraseWords: Int

    private let byCode: [String: CurrencyInfo]
    /// Normalised phrase → code. Holds names, plurals, aliases and the lower-case codes that are
    /// safe to match in any case.
    private let byPhrase: [String: String]
    /// Extra upper-case tickers for a currency already in the catalogue ("MATIC" → "POL").
    private let otherTickers: [String: String]
    private let dollarCodes: [String]
    /// Every symbol `currency(forSymbol:)` knows, and "$", longest first, so that a scanner that
    /// tries them in order finds "CN¥" before "¥" and "US$" before "$". Letters are given as they
    /// are usually written ("zł"); compare without regard to case.
    public let symbolsLongestFirst: [String]

    public init() {
        let drafts = CurrencyCatalog.fiatDrafts() + CurrencyCatalog.cryptoDrafts()

        // Phrases are claimed in rounds, so that a hand-picked alias beats a code, and a code
        // beats a generated name. Within a round the catalogue order decides (majors first).
        var owner: [String: String] = [:]
        func claim(_ phrases: [String], for code: String) {
            for phrase in phrases {
                let key = PhraseText.normalize(phrase)
                if !key.isEmpty, owner[key] == nil { owner[key] = code }
            }
        }
        for d in drafts { claim(d.aliasPhrases, for: d.code) }
        for d in drafts { claim(d.codePhrases, for: d.code) }
        for d in drafts { claim(d.namePhrases, for: d.code) }
        for d in drafts { claim(d.genericPhrases, for: d.code) }

        var infos: [CurrencyInfo] = []
        var tickers: [String: String] = [:]
        var widest = 1
        for d in drafts {
            var seen = Set<String>()
            var phrases: [String] = []
            for phrase in d.codePhrases + d.namePhrases + d.aliasPhrases + d.genericPhrases {
                // A phrase that another currency won is not listed here.
                guard owner[PhraseText.normalize(phrase)] == d.code, seen.insert(phrase).inserted else { continue }
                phrases.append(phrase)
                widest = max(widest, PhraseText.wordCount(phrase))
            }
            infos.append(CurrencyInfo(code: d.code, name: d.name, symbol: d.symbol, phrases: phrases,
                                      decimals: d.decimals, isCrypto: d.isCrypto))
            for ticker in d.otherTickers { tickers[ticker] = d.code }
        }

        all = infos
        maxPhraseWords = widest
        let metals = CurrencyTables.metals.map { metal in
            CurrencyInfo(code: metal.code, name: metal.name, symbol: nil, phrases: [metal.code.lowercased()],
                         decimals: CurrencyTables.metalDecimals, isCrypto: false)
        }
        for metal in metals { claim(metal.phrases, for: metal.code) }
        let codes = Dictionary((infos + metals).map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
        byCode = codes
        byPhrase = owner
        otherTickers = tickers.filter { codes[$0.key] == nil }

        let dollars = Set(infos.filter { $0.symbol == "$" }.map(\.code))
        let leading = CurrencyTables.leadingDollarCurrencies.filter(dollars.contains)
        dollarCodes = leading + dollars.subtracting(leading).sorted()
        symbolsLongestFirst = (CurrencyTables.unambiguousSymbols.keys.map { $0 == "ZŁ" ? "zł" : $0 } + ["$"])
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
    }

    public func info(code: String) -> CurrencyInfo? {
        byCode[code.uppercased()]
    }

    /// Looks up a currency by the words a person might type, passed with their original case.
    /// Names and aliases match in any case ("Euro", "us dollars"). A code matches when written in
    /// upper case ("TRY", "ALL"), and in any case only when it cannot be mistaken for an ordinary
    /// English word or a unit ("usd", "eur" are fine; "try", "all", "cup", "pen" are not).
    /// A bare "$" is not handled here.
    public func lookup(phrase: String) -> CurrencyInfo? {
        let typed = PhraseText.collapseSpaces(phrase)
        guard !typed.isEmpty else { return nil }
        // Written entirely in capitals: a code always wins, whatever it spells.
        if typed == typed.uppercased(), typed != typed.lowercased() {
            if let exact = byCode[typed] { return exact }
            if let code = otherTickers[typed], let info = byCode[code] { return info }
        }
        guard let code = byPhrase[PhraseText.normalize(typed)] else { return nil }
        return byCode[code]
    }

    /// Looks up a single currency code or crypto ticker, never a name.
    ///
    /// With `allowingAmbiguous`, any real code matches in any letter case, including those that
    /// are also English words ("try" → TRY, "rub" → RUB, "pen" → PEN). Use that only where the
    /// line leaves no doubt that a currency is meant: straight after an amount or straight after a
    /// conversion word, in a line that converts money ("100 rub in usd", "$50 in try"). Without it
    /// the rules are those of `lookup(phrase:)`.
    public func lookupCode(_ text: String, allowingAmbiguous: Bool = false) -> CurrencyInfo? {
        let typed = PhraseText.collapseSpaces(text)
        let code = typed.uppercased()
        guard let info = byCode[code] ?? otherTickers[code].flatMap({ byCode[$0] }) else { return nil }
        return allowingAmbiguous || typed == code || CurrencyCatalog.isSafeInLowercase(code) ? info : nil
    }

    /// True for a currency name that is also everyday English ("won", "real", "pounds", "mark"),
    /// in any case. Such a word means money only when something else in the line says so.
    /// Codes are not covered: `lookup(phrase:)` already refuses the ones that look like words.
    public func isEverydayWord(_ phrase: String) -> Bool {
        CurrencyTables.everydayWords.contains(PhraseText.normalize(phrase))
    }

    /// True for XAU, XAG, XPT and XPD: known codes that no rate table here carries.
    public func isMetal(_ code: String) -> Bool {
        CurrencyTables.metals.contains { $0.code == code.uppercased() }
    }

    /// Unambiguous symbols only: "€" → EUR, "£" → GBP, "A$" → AUD, "US$" → USD.
    /// A bare "$" returns nil; the engine applies the user's default dollar currency.
    public func currency(forSymbol symbol: String) -> CurrencyInfo? {
        let key = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let code = CurrencyTables.unambiguousSymbols[key] else { return nil }
        return byCode[code]
    }

    /// Codes of the currencies whose symbol is "$", most common first.
    public var dollarCurrencyCodes: [String] { dollarCodes }

    // MARK: - Building

    private struct Draft {
        var code: String
        var name: String
        var symbol: String?
        var decimals: Int
        var isCrypto: Bool
        /// The lower-case code, when it is safe to match in lower case.
        var codePhrases: [String] = []
        var namePhrases: [String] = []
        var aliasPhrases: [String] = []
        var genericPhrases: [String] = []
        var otherTickers: [String] = []
    }

    /// True when a code may be matched in lower or mixed case.
    static func isSafeInLowercase(_ code: String) -> Bool {
        !CurrencyTables.ambiguousLowercaseCodes.contains(code.lowercased())
    }

    /// ISO 4217 minor units.
    static func fiatDecimals(_ code: String) -> Int {
        if CurrencyTables.zeroDecimalFiat.contains(code) { return 0 }
        return CurrencyTables.threeDecimalFiat.contains(code) ? 3 : 2
    }

    private static func fiatDrafts() -> [Draft] {
        let english = Locale(identifier: "en_US")
        let majors = CurrencyTables.majorFiat
        var codes = Set(Locale.commonISOCurrencyCodes.map { $0.uppercased() })
        codes.formUnion(majors)

        struct Named { let code: String; let name: String; let base: String; let superseded: Bool }
        var named: [String: Named] = [:]
        for code in codes {
            guard var name = english.localizedString(forCurrencyCode: code), !name.isEmpty else { continue }
            name = capitalizingWords(name)
            // "Venezuelan Bolívar (2008–2018)" names a currency that has been replaced.
            var base = name
            var superseded = false
            if let open = base.firstIndex(of: "(") {
                base = String(base[..<open])
                superseded = true
            }
            base = PhraseText.collapseSpaces(base.lowercased())
            named[code] = Named(code: code, name: name, base: base, superseded: superseded)
        }

        let others = named.values.filter { !majors.contains($0.code) }
        let ordered = majors.compactMap { named[$0] }
            + others.filter { !$0.superseded }.sorted { $0.code < $1.code }
            + others.filter { $0.superseded }.sorted { $0.code < $1.code }

        // A name's last word ("lek", "naira", "baht") may stand alone when only one current
        // currency uses it and it is not an everyday word.
        var lastWordUsers: [String: Int] = [:]
        for n in ordered where !n.superseded {
            lastWordUsers[PhraseText.normalize(lastWord(of: n.base)), default: 0] += 1
        }

        var curated: [String: [String]] = [:]
        for entry in CurrencyTables.aliases { curated[entry.code, default: []] += entry.phrases }

        let dollarLeaders = Set(CurrencyTables.leadingDollarCurrencies)
        return ordered.map { n in
            let isDollar = !n.superseded && (dollarLeaders.contains(n.code) || n.base.hasSuffix(" dollar"))
            var draft = Draft(code: n.code, name: n.name,
                              symbol: isDollar ? "$" : CurrencyTables.symbols[n.code],
                              decimals: fiatDecimals(n.code),
                              isCrypto: false)
            if isSafeInLowercase(n.code) { draft.codePhrases = [n.code.lowercased()] }
            draft.namePhrases = phrases(forName: n.base)
            draft.aliasPhrases = curated[n.code] ?? []
            if !n.superseded {
                let word = lastWord(of: n.base)
                let key = PhraseText.normalize(word)
                if word != n.base, lastWordUsers[key] == 1, !CurrencyTables.blockedGenericWords.contains(key) {
                    draft.genericPhrases = phrases(forName: word)
                }
            }
            return draft
        }
    }

    private static func cryptoDrafts() -> [Draft] {
        CurrencyTables.coins.map { coin in
            var draft = Draft(code: coin.code, name: coin.name, symbol: CurrencyTables.symbols[coin.code],
                              decimals: coin.decimals, isCrypto: true)
            if isSafeInLowercase(coin.code) { draft.codePhrases = [coin.code.lowercased()] }
            draft.aliasPhrases = coin.phrases
                + coin.otherTickers.filter(isSafeInLowercase).map { $0.lowercased() }
            draft.otherTickers = coin.otherTickers
            return draft
        }
    }

    /// The spellings of one lower-case name: itself, "and" for "&", "st"/"saint" for "st.",
    /// "rouble" for "ruble", each with its plural, and all of those again without accents.
    static func phrases(forName base: String) -> [String] {
        var singulars = [base]
        func addVariants(_ transform: (String) -> [String]) {
            for existing in singulars {
                for variant in transform(existing) where !singulars.contains(variant) { singulars.append(variant) }
            }
        }
        addVariants { $0.contains(" & ") ? [$0.replacingOccurrences(of: " & ", with: " and ")] : [] }
        addVariants { name in
            guard name.hasPrefix("st. ") else { return [] }
            let rest = name.dropFirst(4)
            return ["st " + rest, "saint " + rest]
        }
        addVariants { $0.contains("ruble") ? [$0.replacingOccurrences(of: "ruble", with: "rouble")] : [] }

        var spelled: [String] = []
        for singular in singulars {
            spelled.append(singular)
            spelled.append(contentsOf: plurals(of: singular))
        }
        var result: [String] = []
        for phrase in spelled + spelled.map(PhraseText.normalize) where !result.contains(phrase) {
            result.append(phrase)
        }
        return result
    }

    /// Plural forms of a currency name, formed on its last word. Empty when the plural reads
    /// the same as the singular ("yen").
    static func plurals(of phrase: String) -> [String] {
        let word = lastWord(of: phrase)
        let stem = String(phrase.dropLast(word.count))
        if CurrencyTables.invariantPlurals.contains(PhraseText.normalize(word)) { return [] }
        if let irregular = CurrencyTables.irregularPlurals[word] { return irregular.map { stem + $0 } }
        if word.isEmpty || word.hasSuffix("s") { return [] }
        return [stem + word + "s"]
    }

    private static func lastWord(of phrase: String) -> String {
        phrase.split(separator: " ").last.map(String.init) ?? phrase
    }

    /// "Caribbean guilder" → "Caribbean Guilder"; leaves "US Dollar" and "CFP Franc" alone.
    private static func capitalizingWords(_ name: String) -> String {
        name.split(separator: " ").map { word -> String in
            guard let first = word.first, first.isLowercase, word.count > 3 else { return String(word) }
            return first.uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }
}
