import Foundation

/// The hand-curated parts of the currency catalogue. Everything else (the list of fiat
/// currencies and their English names) comes from Foundation at run time.
enum CurrencyTables {

    // MARK: Fiat

    /// Listed first in `CurrencyCatalog.all`, and the winners when two currencies would
    /// otherwise claim the same phrase.
    static let majorFiat: [String] = [
        "USD", "EUR", "GBP", "JPY", "AUD", "CAD", "CHF", "CNY", "NZD", "SGD", "HKD",
        "SEK", "NOK", "DKK", "INR", "KRW", "MXN", "BRL", "ZAR", "RUB", "TRY", "PLN",
        "THB", "IDR", "MYR", "PHP", "VND", "ILS", "AED", "SAR", "TWD", "CZK", "HUF",
    ]

    /// Currencies with no decimal places (ISO 4217 minor unit 0).
    static let zeroDecimalFiat: Set<String> = [
        "JPY", "KRW", "VND", "CLP", "ISK", "PYG", "UGX", "RWF", "BIF",
        "DJF", "GNF", "KMF", "VUV", "XAF", "XOF", "XPF",
    ]

    /// Currencies divided into thousandths (ISO 4217 minor unit 3). All others have two places.
    static let threeDecimalFiat: Set<String> = ["BHD", "IQD", "JOD", "KWD", "LYD", "OMR", "TND"]

    /// Precious metals, one troy ounce each. Known only by code: "gold" and "silver" are ordinary
    /// words. ISO 4217 gives them no minor unit; four places is how ounces are usually quoted.
    static let metals: [(code: String, name: String)] = [
        ("XAU", "Gold (troy ounce)"), ("XAG", "Silver (troy ounce)"),
        ("XPT", "Platinum (troy ounce)"), ("XPD", "Palladium (troy ounce)"),
    ]
    static let metalDecimals = 4

    /// Currencies whose everyday symbol is a bare "$", most common first. Any other currency
    /// whose English name ends in "Dollar" is added after these, in alphabetical order.
    static let leadingDollarCurrencies: [String] = [
        "USD", "AUD", "CAD", "NZD", "SGD", "HKD", "TWD", "MXN", "ARS", "CLP", "COP", "UYU",
    ]

    /// Display symbols other than "$".
    static let symbols: [String: String] = [
        "EUR": "€", "GBP": "£", "JPY": "¥", "CNY": "¥", "INR": "₹", "KRW": "₩", "ILS": "₪",
        "VND": "₫", "PHP": "₱", "NGN": "₦", "UAH": "₴", "THB": "฿", "RUB": "₽", "TRY": "₺",
        "PLN": "zł", "BRL": "R$", "KZT": "₸", "GEL": "₾", "AZN": "₼", "MNT": "₮", "LAK": "₭",
        "CRC": "₡", "GHS": "₵", "PYG": "₲", "KHR": "៛", "BDT": "৳",
        "BTC": "₿", "ETH": "Ξ",
    ]

    /// Symbols that name exactly one currency. Keys are upper-case; a bare "$" is deliberately
    /// absent, and "¥" means the yen.
    static let unambiguousSymbols: [String: String] = [
        "€": "EUR", "£": "GBP", "¥": "JPY", "JP¥": "JPY", "円": "JPY", "CN¥": "CNY", "元": "CNY",
        "₹": "INR", "₩": "KRW", "₪": "ILS", "₫": "VND", "₱": "PHP", "₦": "NGN", "₴": "UAH",
        "฿": "THB", "₽": "RUB", "₺": "TRY", "ZŁ": "PLN", "₸": "KZT", "₾": "GEL", "₼": "AZN",
        "₮": "MNT", "₭": "LAK", "₡": "CRC", "₵": "GHS", "₲": "PYG", "៛": "KHR", "৳": "BDT",
        "₿": "BTC", "Ξ": "ETH",
        "US$": "USD", "A$": "AUD", "AU$": "AUD", "C$": "CAD", "CA$": "CAD", "NZ$": "NZD",
        "HK$": "HKD", "S$": "SGD", "SG$": "SGD", "MX$": "MXN", "R$": "BRL", "NT$": "TWD",
        "FJ$": "FJD", "TT$": "TTD", "EC$": "XCD", "BZ$": "BZD", "CI$": "KYD", "GY$": "GYD",
        "BB$": "BBD", "AR$": "ARS", "J$": "JMD", "N$": "NAD",
    ]

    /// Currency words that are everyday English, or are used for something other than money
    /// ("we won 3 games", "5 real problems", "100 pounds of flour", "mark 5"). Singulars and
    /// plurals; some are not currency phrases today and are listed so that they never slip in.
    static let everydayWords: Set<String> = [
        "won", "real", "reals", "rand", "pound", "pounds", "quid", "buck", "bucks",
        "dollar", "dollars", "cent", "cents", "penny", "pennies", "pence",
        "mark", "marks", "crown", "crowns", "franc", "francs", "peso", "pesos",
        "sol", "sols", "soles", "colon", "colons", "colones", "dram", "drams", "kip", "kips",
        "som", "soms", "dong", "pula", "leone", "leones", "lev", "leva", "levs", "leu", "lei",
        "tala", "loti", "gold", "silver", "platinum", "palladium",
        "ether", "tether", "tron", "maker", "stellar", "ripple", "cosmos", "polygon", "avalanche", "optimism",
    ]

    /// Hand-picked phrases. These beat every generated phrase, which is how the major currency
    /// wins a generic word that several currencies share ("dollar", "pound", "franc", "peso").
    static let aliases: [(code: String, phrases: [String])] = [
        ("USD", ["dollar", "dollars", "us dollar", "us dollars", "american dollar",
                 "american dollars", "bucks"]),
        ("EUR", ["euro", "euros"]),
        ("GBP", ["pound", "pounds", "pound sterling", "pounds sterling", "quid",
                 "british pound", "british pounds"]),
        ("JPY", ["yen", "japanese yen"]),
        ("CNY", ["yuan", "chinese yuan", "renminbi", "rmb"]),
        ("INR", ["rupee", "rupees", "indian rupee", "indian rupees"]),
        ("CHF", ["franc", "francs", "swiss franc", "swiss francs"]),
        ("KRW", ["won", "korean won", "south korean won"]),
        ("RUB", ["ruble", "rubles", "rouble", "roubles", "russian ruble", "russian rubles",
                 "russian rouble", "russian roubles"]),
        ("AUD", ["aussie dollar", "aussie dollars", "australian dollar", "australian dollars"]),
        ("NZD", ["kiwi dollar", "kiwi dollars", "nz dollar", "nz dollars"]),
        ("CAD", ["loonie", "loonies", "canadian dollar", "canadian dollars"]),
        ("HKD", ["hk dollar", "hk dollars"]),
        ("SGD", ["singaporean dollar", "singaporean dollars"]),
        ("TWD", ["taiwan dollar", "taiwan dollars", "taiwanese dollar", "taiwanese dollars",
                 "nt dollar", "nt dollars"]),
        ("ZAR", ["rand"]),
        ("BRL", ["real", "reais"]),
        ("MXN", ["peso", "pesos"]),
        ("THB", ["baht"]),
        ("MYR", ["ringgit"]),
        ("IDR", ["rupiah"]),
        ("VND", ["dong"]),
        ("ILS", ["shekel", "shekels", "israeli shekel", "israeli shekels", "new israeli shekel",
                 "new israeli shekels"]),
        ("AED", ["dirham", "dirhams", "uae dirham", "uae dirhams", "emirati dirham", "emirati dirhams"]),
        ("SAR", ["riyal", "riyals", "saudi riyal", "saudi riyals"]),
        ("SEK", ["krona", "kronor", "swedish krona", "swedish kronor"]),
        ("NOK", ["krone", "kroner", "norwegian krone", "norwegian kroner"]),
        ("DKK", ["danish krone", "danish kroner"]),
        ("PLN", ["zloty", "zlotys", "złoty"]),
        ("TRY", ["lira", "liras", "turkish lira", "turkish liras"]),
        ("HUF", ["forint", "forints"]),
        ("CZK", ["koruna", "korunas", "czech crown", "czech crowns"]),
        ("PHP", ["filipino peso", "filipino pesos"]),
        ("RON", ["leu"]),
        ("BAM", ["convertible mark", "convertible marks", "bosnian mark", "bosnian marks"]),
        ("LAK", ["lao kip"]),
        ("KGS", ["kyrgyzstani som", "kyrgyzstani soms"]),
        ("VES", ["bolivar", "bolivars"]),
    ]

    /// Last words of currency names that are never offered on their own as a phrase, because
    /// they are ordinary words, units or place names ("gold", "mark", "dram", "sol").
    static let blockedGenericWords: Set<String> = [
        "sol", "kip", "colon", "gold", "mark", "cordoba", "dram",
    ]

    /// Currency words that read the same in the plural.
    static let invariantPlurals: Set<String> = [
        "yen", "won", "yuan", "baht", "rand", "ringgit", "rupiah", "dong", "renminbi", "gold",
    ]

    /// Irregular plurals, keyed by the singular exactly as Foundation spells it.
    static let irregularPlurals: [String: [String]] = [
        "krona": ["kronor"], "króna": ["krónur"], "krone": ["kroner"],
        "real": ["reais", "reals"], "leu": ["lei"], "lev": ["leva", "levs"],
        "sol": ["soles", "sols"], "colón": ["colones"], "loti": ["maloti"],
        "lilangeni": ["emalangeni"], "metical": ["meticais", "meticals"],
        "koruna": ["korunas", "koruny"], "lira": ["liras", "lire"],
    ]

    // MARK: Codes that look like words

    /// Codes and tickers that are accepted only in upper case, because in lower or mixed case
    /// they read as ordinary English words, common abbreviations or measurement units.
    /// Entries that are not codes today are harmless and guard against future additions.
    static let ambiguousLowercaseCodes: Set<String> = [
        // ISO 4217 codes
        "all", "try", "top", "cup", "pen", "cop", "mad", "ron", "sos", "gel", "bam", "mop",
        "lak", "mga", "dop", "bob", "gip", "pab", "rub", "kgs", "awg", "shp", "ern", "yer",
        "nad",
        // Crypto tickers
        "dot", "link", "one", "near", "atom", "uni", "op", "sol", "ton", "etc", "sui", "apt",
        "arb", "fil", "ada", "dai", "eos", "inj", "vet", "pol", "pepe", "algo", "hbar",
        // Not codes, but must never become bare lower-case phrases
        "kip", "lap", "hug", "bar", "min", "max", "sum", "mod", "sec", "day", "now", "per",
    ]

    // MARK: Crypto

    struct Coin {
        let code: String
        let name: String
        let decimals: Int
        /// Lower-case names people type. The ticker is added automatically when it is safe.
        let phrases: [String]
        /// Other tickers for the same coin (upper case), matched like codes.
        var otherTickers: [String] = []
    }

    /// Forty large coins. A coin whose name is an everyday word ("Avalanche", "Polygon",
    /// "Cosmos", "Optimism", "Maker", "Stellar", "Ripple") is reachable by ticker only.
    static let coins: [Coin] = [
        Coin(code: "BTC", name: "Bitcoin", decimals: 8, phrases: ["bitcoin", "bitcoins"], otherTickers: ["XBT"]),
        Coin(code: "ETH", name: "Ethereum", decimals: 6, phrases: ["ethereum", "ether"]),
        Coin(code: "USDT", name: "Tether", decimals: 2, phrases: ["tether", "tether usd"]),
        Coin(code: "USDC", name: "USD Coin", decimals: 2, phrases: ["usd coin"]),
        Coin(code: "BNB", name: "BNB", decimals: 6, phrases: ["binance coin"]),
        Coin(code: "SOL", name: "Solana", decimals: 6, phrases: ["solana"]),
        Coin(code: "XRP", name: "XRP", decimals: 4, phrases: []),
        Coin(code: "ADA", name: "Cardano", decimals: 4, phrases: ["cardano"]),
        Coin(code: "DOGE", name: "Dogecoin", decimals: 4, phrases: ["dogecoin", "dogecoins"]),
        Coin(code: "TRX", name: "TRON", decimals: 4, phrases: ["tron"]),
        Coin(code: "DOT", name: "Polkadot", decimals: 4, phrases: ["polkadot"]),
        Coin(code: "LTC", name: "Litecoin", decimals: 6, phrases: ["litecoin", "litecoins"]),
        Coin(code: "BCH", name: "Bitcoin Cash", decimals: 6, phrases: ["bitcoin cash"]),
        Coin(code: "LINK", name: "Chainlink", decimals: 4, phrases: ["chainlink"]),
        Coin(code: "XLM", name: "Stellar", decimals: 4, phrases: ["stellar lumen", "stellar lumens"]),
        Coin(code: "XMR", name: "Monero", decimals: 6, phrases: ["monero"]),
        Coin(code: "AVAX", name: "Avalanche", decimals: 4, phrases: []),
        Coin(code: "POL", name: "Polygon", decimals: 4, phrases: ["matic"], otherTickers: ["MATIC"]),
        Coin(code: "ATOM", name: "Cosmos", decimals: 4, phrases: []),
        Coin(code: "UNI", name: "Uniswap", decimals: 4, phrases: ["uniswap"]),
        Coin(code: "ETC", name: "Ethereum Classic", decimals: 4, phrases: ["ethereum classic"]),
        Coin(code: "FIL", name: "Filecoin", decimals: 4, phrases: ["filecoin"]),
        Coin(code: "APT", name: "Aptos", decimals: 4, phrases: ["aptos"]),
        Coin(code: "ARB", name: "Arbitrum", decimals: 4, phrases: ["arbitrum"]),
        Coin(code: "OP", name: "Optimism", decimals: 4, phrases: []),
        Coin(code: "NEAR", name: "NEAR Protocol", decimals: 4, phrases: ["near protocol"]),
        Coin(code: "ALGO", name: "Algorand", decimals: 4, phrases: ["algorand"]),
        Coin(code: "AAVE", name: "Aave", decimals: 6, phrases: []),
        Coin(code: "SHIB", name: "Shiba Inu", decimals: 4, phrases: ["shiba inu"]),
        Coin(code: "TON", name: "Toncoin", decimals: 4, phrases: ["toncoin"]),
        Coin(code: "ICP", name: "Internet Computer", decimals: 4, phrases: ["internet computer"]),
        Coin(code: "HBAR", name: "Hedera", decimals: 4, phrases: ["hedera"]),
        Coin(code: "VET", name: "VeChain", decimals: 4, phrases: ["vechain"]),
        Coin(code: "XTZ", name: "Tezos", decimals: 4, phrases: ["tezos"]),
        Coin(code: "EOS", name: "EOS", decimals: 4, phrases: []),
        Coin(code: "SUI", name: "Sui", decimals: 4, phrases: []),
        Coin(code: "DAI", name: "Dai", decimals: 2, phrases: []),
        Coin(code: "MKR", name: "Maker", decimals: 6, phrases: []),
        Coin(code: "INJ", name: "Injective", decimals: 4, phrases: ["injective"]),
        Coin(code: "PEPE", name: "Pepe", decimals: 4, phrases: ["pepe coin"]),
    ]
}
