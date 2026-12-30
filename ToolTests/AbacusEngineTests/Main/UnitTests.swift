import XCTest
import AbacusData
@testable import AbacusEngine

final class UnitTests: XCTestCase {
    func testLength() {
        check([
            ("20 inches in cm", "50.8 cm"),
            ("1 inch in mm", "25.4 mm"),
            ("5″ in cm", "12.7 cm"),
            ("12 inches in ft", "1 ft"),
            ("1 foot in inches", "12 in"),
            ("6 feet in cm", "182.88 cm"),
            ("1 yd in ft", "3 ft"),
            ("1 mile in feet", "5,280 ft"),
            ("1 mi in km", "1.6093 km"),
            ("1 nautical mile in km", "1.852 km"),
            ("1 nmi in m", "1,852 m"),
            ("1 km in m", "1,000 m"),
            ("1 kilometre in meters", "1,000 m"),
            ("3 Kilometers in m", "3,000 m"),
            ("5 KM in m", "5,000 m"),
            ("1 m in mm", "1,000 mm"),
            ("1 µm in nm", "1,000 nm"),
            ("1000 mil in inches", "1 in"),
            ("1 hand in inches", "4 in"),
            ("1 chain in rods", "4 rods"),
            ("1 furlong in chains", "10 chains"),
            ("1 cable in m", "185.2 m"),
            ("1 league in miles", "3 mi"),
            ("72 points in inches", "1 in"),
            ("72 pt in inch", "1 in"),
        ])
    }

    func testAreaAndVolume() {
        check([
            ("5 sq m", "5 m²"),
            ("5 square meters", "5 m²"),
            ("5 m²", "5 m²"),
            ("5 m2", "5 m²"),
            ("5 sqm", "5 m²"),
            ("5 m^2", "5 m²"),
            ("144 square inches in sq ft", "1 ft²"),
            ("1 km2 in ha", "100 ha"),
            ("1 hectare in sq m", "10,000 m²"),
            ("1 ha in ares", "100 ares"),
            ("1 acre in sq m", "4,046.8564 m²"),
            ("5 m × 2 m", "10 m²"),
            ("10 m² / 2 m", "5 m"),
            ("2 cubic m in litres", "2,000 L"),
            ("1 cu cm in ml", "1 mL"),
            ("1 cbm in l", "1,000 L"),
            ("3 m3", "3 m³"),
            ("3 m³ in L", "3,000 L"),
            ("2 m * 3 m * 1 m in litres", "6,000 L"),
            ("1 liter in ml", "1,000 mL"),
            ("50 cl in ml", "500 mL"),
            ("1 gallon in quarts", "4 quarts"),
            ("1 gal in pints", "8 pints"),
            ("1 quart in cups", "4 cups"),
            ("1 tablespoon in teaspoons", "3 tsp"),
            ("1 tbsp in tsp", "3 tsp"),
            ("1 cup in fl oz", "8 fl oz"),
            ("1 fluid ounce in tbsp", "2 tbsp"),
            ("5 cc in ml", "5 mL"),
        ])
    }

    func testMassTimeTemperature() {
        check([
            ("1 kg in g", "1,000 g"),
            ("500 mg in g", "0.5 g"),
            ("1 tonne in kg", "1,000 kg"),
            ("2 t in kg", "2,000 kg"),
            ("5 carats in g", "1 g"),
            ("16 ounces in pounds", "1 lb"),
            ("1 lb in oz", "16 oz"),
            ("1 stone in lb", "14 lb"),
            ("10 st in kg", "63.5029 kg"),
            ("90 min in h", "1.5 h"),
            ("1 h in s", "3,600 s"),
            ("2 hr in sec", "7,200 s"),
            ("1 day in hours", "24 h"),
            ("3 d in h", "72 h"),
            ("2 weeks in days", "14 days"),
            ("1 w in d", "7 days"),
            ("1 year in days", "365 days"),
            ("1 y in months", "12 months"),
            ("1 month in days", "30.4167 days"),
            ("1 day", "1 day"),
            ("14 days", "14 days"),
            ("7 days in weeks", "1 week"),
            ("100 °C in °F", "212 °F"),
            ("100 celsius in fahrenheit", "212 °F"),
            ("32 F in C", "0 °C"),
            ("0 °C in K", "273.15 K"),
            ("300 kelvin in celsius", "26.85 °C"),
            ("21 °C", "21 °C"),
            ("20 degrees celsius in F", "68 °F"),
        ])
    }

    func testDataAngleCSSSpeed() {
        check([
            ("1 GB in MB", "1,000 MB"),
            ("1 TB in GB", "1,000 GB"),
            ("1 GiB in MiB", "1,024 MiB"),
            ("1 KiB in bytes", "1,024 B"),
            ("1 byte in bits", "8 bits"),
            ("1 B in b", "8 bits"),
            ("1 kB in B", "1,000 B"),
            ("1 KB in bytes", "1,000 B"),
            ("1 kb in bits", "8,000 bits"),
            ("8 mb in kB", "8,000 kB"),
            ("1 gb in mb", "1,000 MB"),
            ("1 megabyte in kilobytes", "1,000 kB"),
            ("1 MB in kb", "1,000 kB"),
            ("180 degrees in radians", "3.1416 rad"),
            ("pi rad in °", "180°"),
            ("45°", "45°"),
            ("90 deg in rad", "1.5708 rad"),
            ("96 px in inches", "1 in"),
            ("1 inch in px", "96 px"),
            ("12 pt in px", "16 px"),
            ("2 em in px", "32 px"),
            ("60 mph in km/h", "96.5606 km/h"),
            ("100 kph in mph", "62.1371 mph"),
            ("100 kmh in m/s", "27.7778 m/s"),
            ("10 knots in km/h", "18.52 km/h"),
            ("10 m/s in km/h", "36 km/h"),
        ])
    }

    func testDimensionalArithmetic() {
        check([
            ("60 km/h × 30 min", "30 km"),
            ("100 km / 2 h", "50 km/h"),
            ("100 km / 50 km/h", "2 h"),
            ("$50 / $20", "2.5"),
            ("$20/hour * 8 hours", "$160.00"),
            ("$20 per hour * 30 min", "$10.00"),
            ("$160 per day to $/hour", "$6.67/h"),
            ("$100 / 4 h", "$25.00/h"),
            ("1 km + 500 m", "1.5 km"),
            ("500 m + 1 km", "1,500 m"),
            ("1 km - 2000 m", "-1 km"),
            ("$10 + 5", "$15.00"),
            ("5 + $10", "$15.00"),
            ("3 * 2 kg", "6 kg"),
            ("10 km / 2", "5 km"),
            ("(5 m)^2", "25 m²"),
            ("2^10 MB", "1,024 MB"),
            ("10 m / 2 s^2", "5 m/s²"),
            ("5 in km", "5 km"),
            ("5 km + 3 kg", "ERR: Can't add km and kg"),
            ("5 km - 3 kg", "ERR: Can't subtract kg from km"),
            ("5 kg in m", "ERR: Can't convert kg to m"),
            ("5 km/h in m", "ERR: Can't convert km/h to m"),
            ("$5 in kg", "ERR: Can't convert USD to kg"),
        ])
    }

    func testCurrency() {
        check([
            ("$10", "$10.00"),
            ("$ 10", "$10.00"),
            ("10$", "$10.00"),
            ("-$5", "-$5.00"),
            ("€5", "€5.00"),
            ("£5", "£5.00"),
            ("¥500", "¥500"),
            ("A$10", "10.00 AUD"),
            ("US$10", "$10.00"),
            ("10 USD", "$10.00"),
            ("10 usd", "$10.00"),
            ("10 euros", "€10.00"),
            ("10 australian dollars", "10.00 AUD"),
            ("10 dollars", "$10.00"),
            ("5 bucks", "$5.00"),
            ("$30 AUD", "30.00 AUD"),
            ("USD 50", "$50.00"),
            ("$1,259.3", "$1,259.30"),
            ("10 USD in EUR", "€8.00"),
            ("$10 in AUD", "15.00 AUD"),
            ("€10 + $5", "€14.00"),
            ("$5 + €10", "$17.50"),
            ("£5 in USD", "$10.00"),
            ("100 usd in jpy", "¥15,000"),
            ("1 BTC in USD", "$50,000.00"),
            ("0.5 btc", "₿0.5"),
            ("$1 in BTC", "₿0.00002"),
            ("$100 to euros", "€80.00"),
            ("$50 / €20", "2"),
        ])
    }

    func testDefaultDollarCurrency() {
        check([
            ("$10", "$10.00"),
            ("10 dollars", "$10.00"),
            ("10 AUD", "$10.00"),
            ("A$10", "$10.00"),
            ("10 USD", "10.00 USD"),
            ("US$10", "10.00 USD"),
            ("$15 in USD", "10.00 USD"),
            ("€8 + $1.50", "€8.80"),
        ], Fixture.settings(dollar: "AUD"))
    }

    func testMissingExchangeRate() {
        var s = Fixture.settings()
        s.rates = RateTable(date: Fixture.now, rates: ["USD": 1, "EUR": 0.8], isBundled: true)
        check([
            ("£5 in USD", "ERR: No exchange rate for GBP"),
            ("$5 + £5", "ERR: No exchange rate for GBP"),
            ("£5 + £5", "£10.00"),
            ("$5 in EUR", "€4.00"),
        ], s)
    }
}
