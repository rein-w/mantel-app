import XCTest
@testable import AbacusData

final class CurrencyCatalogTests: XCTestCase {
    private let catalog = CurrencyCatalog.shared

    private func code(_ phrase: String) -> String? { catalog.lookup(phrase: phrase)?.code }

    // MARK: Contents

    func testHoldsFiatAndCrypto() {
        let fiat = catalog.all.filter { !$0.isCrypto }
        let crypto = catalog.all.filter { $0.isCrypto }
        XCTAssertGreaterThan(fiat.count, 140)
        XCTAssertEqual(crypto.count, 40)
        XCTAssertEqual(Set(catalog.all.map(\.code)).count, catalog.all.count, "codes are unique")
        XCTAssertEqual(catalog.all.first?.code, "USD")
        for info in catalog.all {
            XCTAssertEqual(info.code, info.code.uppercased())
            XCTAssertFalse(info.name.isEmpty)
        }
    }

    func testInfoByCode() {
        XCTAssertEqual(catalog.info(code: "USD")?.name, "US Dollar")
        XCTAssertEqual(catalog.info(code: "aud")?.name, "Australian Dollar")
        XCTAssertEqual(catalog.info(code: "Eur")?.code, "EUR")
        XCTAssertEqual(catalog.info(code: "BTC")?.isCrypto, true)
        XCTAssertEqual(catalog.info(code: "GBP")?.isCrypto, false)
        XCTAssertNil(catalog.info(code: "ZZZ"))
        XCTAssertNil(catalog.info(code: ""))
    }

    func testDecimals() {
        for zero in ["JPY", "KRW", "VND", "CLP", "ISK"] {
            XCTAssertEqual(catalog.info(code: zero)?.decimals, 0, zero)
        }
        for two in ["USD", "EUR", "GBP", "AUD", "CHF", "INR", "HUF", "USDT", "USDC", "DAI"] {
            XCTAssertEqual(catalog.info(code: two)?.decimals, 2, two)
        }
        XCTAssertEqual(catalog.info(code: "BTC")?.decimals, 8)
        XCTAssertEqual(catalog.info(code: "ETH")?.decimals, 6)
        for coin in catalog.all where coin.isCrypto {
            XCTAssertTrue((2...8).contains(coin.decimals), coin.code)
        }
    }

    // MARK: Names, plurals, aliases

    func testFullNamesAndPlurals() {
        XCTAssertEqual(code("australian dollar"), "AUD")
        XCTAssertEqual(code("australian dollars"), "AUD")
        XCTAssertEqual(code("Australian Dollars"), "AUD")
        XCTAssertEqual(code("US Dollar"), "USD")
        XCTAssertEqual(code("us dollars"), "USD")
        XCTAssertEqual(code("japanese yen"), "JPY")
        XCTAssertEqual(code("british pounds"), "GBP")
        XCTAssertEqual(code("swiss francs"), "CHF")
        XCTAssertEqual(code("mexican pesos"), "MXN")
        XCTAssertEqual(code("philippine pesos"), "PHP")
        XCTAssertEqual(code("indian rupees"), "INR")
        XCTAssertEqual(code("pakistani rupees"), "PKR")
        XCTAssertEqual(code("new zealand dollars"), "NZD")
        XCTAssertEqual(code("hong kong dollar"), "HKD")
        XCTAssertEqual(code("south korean won"), "KRW")
        XCTAssertEqual(code("north korean won"), "KPW")
        XCTAssertEqual(code("danish krone"), "DKK")
        XCTAssertEqual(code("danish kroner"), "DKK")
        XCTAssertEqual(code("brazilian reais"), "BRL")
        XCTAssertEqual(code("turkish lira"), "TRY")
        XCTAssertEqual(code("albanian lek"), "ALL")
    }

    func testYenHasNoPlural() {
        XCTAssertEqual(code("yen"), "JPY")
        XCTAssertNil(code("yens"))
        XCTAssertNil(code("japanese yens"))
        XCTAssertFalse(catalog.info(code: "JPY")!.phrases.contains("yens"))
    }

    func testMajorAliases() {
        let expected: [String: String] = [
            "dollar": "USD", "dollars": "USD", "bucks": "USD", "us dollar": "USD", "us dollars": "USD",
            "euro": "EUR", "euros": "EUR",
            "pound": "GBP", "pounds": "GBP", "pound sterling": "GBP", "quid": "GBP",
            "yen": "JPY",
            "yuan": "CNY", "renminbi": "CNY", "rmb": "CNY",
            "rupee": "INR", "rupees": "INR",
            "swiss franc": "CHF", "swiss francs": "CHF", "franc": "CHF", "francs": "CHF",
            "won": "KRW",
            "ruble": "RUB", "rubles": "RUB", "rouble": "RUB", "roubles": "RUB",
            "aussie dollar": "AUD", "aussie dollars": "AUD",
            "kiwi dollar": "NZD", "kiwi dollars": "NZD",
            "loonie": "CAD", "loonies": "CAD",
            "rand": "ZAR", "real": "BRL", "reais": "BRL", "baht": "THB", "ringgit": "MYR",
            "rupiah": "IDR", "dong": "VND", "shekel": "ILS", "shekels": "ILS",
            "dirham": "AED", "dirhams": "AED", "riyal": "SAR", "riyals": "SAR",
            "krona": "SEK", "kronor": "SEK", "krone": "NOK", "kroner": "NOK",
            "zloty": "PLN", "lira": "TRY", "forint": "HUF", "peso": "MXN", "pesos": "MXN",
        ]
        for (phrase, currency) in expected {
            XCTAssertEqual(code(phrase), currency, phrase)
            XCTAssertEqual(code(phrase.uppercased()), currency, phrase.uppercased())
            XCTAssertEqual(code(phrase.capitalized), currency, phrase.capitalized)
            XCTAssertTrue(catalog.info(code: currency)!.phrases.contains(phrase), "\(currency) lists \(phrase)")
        }
    }

    func testAccentsSpacingAndPunctuationAreForgiven() {
        XCTAssertEqual(code("icelandic króna"), "ISK")
        XCTAssertEqual(code("icelandic krona"), "ISK")
        XCTAssertEqual(code("costa rican colon"), "CRC")
        XCTAssertEqual(code("  us   dollars "), "USD")
        XCTAssertEqual(code("trinidad and tobago dollar"), "TTD")
        XCTAssertEqual(code("trinidad & tobago dollars"), "TTD")
        XCTAssertEqual(code("st helena pound"), "SHP")
        XCTAssertEqual(code("St. Helena Pound"), "SHP")
        XCTAssertEqual(code("złoty"), "PLN")
    }

    func testSupersededCurrenciesDoNotStealNames() {
        XCTAssertEqual(code("venezuelan bolivar"), "VES")
        XCTAssertEqual(code("sierra leonean leone"), "SLE")
        XCTAssertEqual(code("VEF"), "VEF")
    }

    func testEverydayWordsAreNotCurrencies() {
        for word in ["", " ", "$", "money", "gold", "mark", "sol", "kip", "dram", "avalanche", "polygon",
                     "cosmos", "optimism", "maker", "stellar", "price", "total", "in", "to", "of"] {
            XCTAssertNil(code(word), word)
        }
    }

    // MARK: Codes

    func testUpperCaseCodesAlwaysMatch() {
        for info in catalog.all {
            XCTAssertEqual(code(info.code), info.code)
        }
        XCTAssertEqual(code("TRY"), "TRY")
        XCTAssertEqual(code("ALL"), "ALL")
        XCTAssertEqual(code("CUP"), "CUP")
        XCTAssertEqual(code("PEN"), "PEN")
        XCTAssertEqual(code(" TOP "), "TOP")
    }

    func testOrdinaryCodesMatchInAnyCase() {
        for text in ["usd", "Usd", "uSD", "eur", "Eur", "gbp", "jpy", "aud", "cad", "chf", "cny", "nzd",
                     "inr", "krw", "sek", "nok", "huf", "ars", "btc", "Btc", "eth", "usdt", "xrp", "ltc"] {
            XCTAssertEqual(code(text), text.uppercased(), text)
        }
    }

    func testAmbiguousCodesNeedUpperCase() {
        let ambiguous = ["all", "try", "top", "cup", "pen", "cop", "mad", "ron", "sos", "gel", "bam",
                         "mop", "lak", "mga", "dop", "bob", "gip", "pab", "rub", "kgs"]
        for word in ambiguous {
            XCTAssertNil(code(word), word)
            XCTAssertNil(code(word.capitalized), word.capitalized)
            XCTAssertEqual(code(word.uppercased()), word.uppercased())
            XCTAssertFalse(catalog.info(code: word.uppercased())!.phrases.contains(word), word)
        }
        // Not codes at all.
        XCTAssertNil(code("lap"))
        XCTAssertNil(code("LAP"))
        XCTAssertNil(code("hug"))
    }

    func testNoPhraseIsAnAmbiguousBareCode() {
        let codes = Set(catalog.all.map { $0.code.lowercased() })
        for info in catalog.all {
            for phrase in info.phrases where codes.contains(phrase) {
                XCTAssertTrue(CurrencyCatalog.isSafeInLowercase(phrase), "\(info.code) lists the word \(phrase)")
                XCTAssertEqual(phrase, info.code.lowercased(), "\(info.code) lists another currency's code")
            }
        }
    }

    // MARK: Crypto

    func testCryptoTickersAndNames() {
        let expected = ["BTC", "ETH", "USDT", "USDC", "BNB", "SOL", "XRP", "ADA", "DOGE", "TRX", "DOT", "LTC",
                        "BCH", "LINK", "XLM", "XMR", "AVAX", "POL", "ATOM", "UNI", "ETC", "FIL", "APT", "ARB",
                        "OP", "NEAR", "ALGO", "AAVE", "SHIB", "TON", "ICP", "HBAR", "VET", "XTZ", "EOS", "SUI",
                        "DAI", "MKR", "INJ", "PEPE"]
        XCTAssertEqual(catalog.all.filter(\.isCrypto).map(\.code), expected)

        let names: [String: String] = [
            "bitcoin": "BTC", "bitcoins": "BTC", "Bitcoin": "BTC", "ethereum": "ETH", "ether": "ETH",
            "tether": "USDT", "usd coin": "USDC", "solana": "SOL", "cardano": "ADA", "dogecoin": "DOGE",
            "polkadot": "DOT", "litecoin": "LTC", "bitcoin cash": "BCH", "chainlink": "LINK",
            "monero": "XMR", "uniswap": "UNI", "ethereum classic": "ETC", "filecoin": "FIL",
            "arbitrum": "ARB", "near protocol": "NEAR", "shiba inu": "SHIB", "toncoin": "TON",
            "tezos": "XTZ", "matic": "POL",
        ]
        for (phrase, coin) in names { XCTAssertEqual(code(phrase), coin, phrase) }
    }

    func testCryptoTickersThatAreWordsNeedUpperCase() {
        for word in ["dot", "link", "one", "near", "atom", "uni", "op", "sol", "ton", "etc", "sui", "apt",
                     "arb", "fil", "ada", "dai", "eos", "inj"] {
            XCTAssertNil(code(word), word)
            XCTAssertNil(code(word.capitalized), word.capitalized)
        }
        for ticker in ["DOT", "LINK", "NEAR", "ATOM", "UNI", "OP", "SOL", "TON", "ETC", "SUI", "APT", "ARB",
                       "FIL", "ADA", "DAI", "EOS", "INJ"] {
            XCTAssertEqual(code(ticker), ticker)
        }
        XCTAssertNil(code("ONE"), "Harmony is not in the catalogue")
        XCTAssertEqual(code("MATIC"), "POL")
        XCTAssertEqual(code("XBT"), "BTC")
    }

    // MARK: Symbols

    func testDisplaySymbols() {
        let expected: [String: String?] = [
            "USD": "$", "AUD": "$", "CAD": "$", "NZD": "$", "SGD": "$", "HKD": "$", "MXN": "$",
            "EUR": "€", "GBP": "£", "JPY": "¥", "CNY": "¥", "INR": "₹", "KRW": "₩", "ILS": "₪",
            "VND": "₫", "PHP": "₱", "NGN": "₦", "UAH": "₴", "THB": "฿", "RUB": "₽", "TRY": "₺",
            "PLN": "zł", "BTC": "₿", "ETH": "Ξ", "CHF": nil, "SEK": nil,
        ]
        for (currency, symbol) in expected {
            XCTAssertEqual(catalog.info(code: currency)?.symbol, symbol, currency)
        }
    }

    func testUnambiguousSymbols() {
        let expected = [
            "€": "EUR", "£": "GBP", "¥": "JPY", "₹": "INR", "₩": "KRW", "₪": "ILS", "₫": "VND",
            "₱": "PHP", "₦": "NGN", "₴": "UAH", "฿": "THB", "₽": "RUB", "₺": "TRY", "zł": "PLN",
            "₿": "BTC", "Ξ": "ETH",
            "A$": "AUD", "AU$": "AUD", "US$": "USD", "C$": "CAD", "CA$": "CAD", "NZ$": "NZD",
            "HK$": "HKD", "S$": "SGD", "MX$": "MXN", "R$": "BRL",
        ]
        for (symbol, currency) in expected {
            XCTAssertEqual(catalog.currency(forSymbol: symbol)?.code, currency, symbol)
        }
        XCTAssertEqual(catalog.currency(forSymbol: "a$")?.code, "AUD")
        XCTAssertNil(catalog.currency(forSymbol: "$"))
        XCTAssertNil(catalog.currency(forSymbol: ""))
        XCTAssertNil(catalog.currency(forSymbol: "#"))
        XCTAssertNil(catalog.currency(forSymbol: "kr"))
    }

    func testDollarCurrencyOrder() {
        let dollars = catalog.dollarCurrencyCodes
        XCTAssertEqual(Array(dollars.prefix(6)), ["USD", "AUD", "CAD", "NZD", "SGD", "HKD"])
        XCTAssertEqual(Set(dollars).count, dollars.count)
        XCTAssertEqual(Set(dollars), Set(catalog.all.filter { $0.symbol == "$" }.map(\.code)))
        for expected in ["MXN", "TWD", "FJD", "JMD", "BBD", "XCD"] {
            XCTAssertTrue(dollars.contains(expected), expected)
        }
        XCTAssertFalse(dollars.contains("BRL"))
        XCTAssertFalse(dollars.contains("EUR"))
    }

    // MARK: Phrase list invariants

    func testEveryPhraseIsLowerCaseAndFindsItsCurrency() {
        var owners: [String: String] = [:]
        for info in catalog.all {
            XCTAssertEqual(Set(info.phrases).count, info.phrases.count, "\(info.code) repeats a phrase")
            for phrase in info.phrases {
                XCTAssertEqual(phrase, phrase.lowercased(), phrase)
                XCTAssertEqual(phrase, phrase.trimmingCharacters(in: .whitespaces), phrase)
                XCTAssertEqual(code(phrase), info.code, phrase)
                XCTAssertNil(owners.updateValue(info.code, forKey: phrase), "\(phrase) is listed twice")
            }
        }
    }

    func testMaxPhraseWordsIsTheTrueMaximum() {
        let widest = catalog.all.flatMap(\.phrases).map { $0.split(separator: " ").count }.max()
        XCTAssertEqual(catalog.maxPhraseWords, widest)
        XCTAssertGreaterThanOrEqual(catalog.maxPhraseWords, 3)
    }
}
