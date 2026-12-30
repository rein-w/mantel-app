/// The two notes Abacus writes itself: the first-launch welcome and Help ▸ Syntax Guide.
enum BuiltInNotes {
    static let welcome = """
    # Welcome to Abacus

    Write on the left, read the answers on the right.
    Click an answer to copy it.

    # A weekend away
    Train tickets: $84.50
    Two nights: 2 * $129
    Dinner: $62 + 15%
    total

    # Things to try
    20% of 340
    180 cm in inches
    $250 in EUR
    today + 6 weeks

    rate = 85
    hours = 37.5
    rate * hours

    // Help ▸ Syntax Guide has the full tour.
    """

    static let syntaxGuide = """
    # Syntax Guide

    Every line is its own sum. Change anything here and watch the answers follow.
    This note lives in your notes folder; delete it and Help ▸ Syntax Guide writes a fresh one.
    // Abacus never guesses. A line it can't fully read has no answer, or a message that says why.

    # Operators
    8 + 4 * 3
    (8 + 4) * 3
    2 ^ 10
    17 mod 5
    1 / 3
    3(4 + 1)
    3²

    # Word operators
    8 plus 4
    20 minus 5
    6 times 7
    90 divided by 4
    5 multiplied by 12

    # Percentages
    15% of 240
    240 + 15%
    240 - 15%
    15% on 240
    15% off 240
    30 as a % of 120
    40 to 50 is what %
    20% more than 50
    25% of what is 90
    $80 with 15% discount

    # Variables
    rent = 1450
    bills = 210
    rent + bills
    share = (rent + bills) / 3
    // For names you want in every note, use Settings ▸ Variables for every note.

    # Previous answer, sum and average
    120
    80
    prev * 2
    sum
    average
    // In a total of money, a plain number counts as money too ($840 and 405 make $1,245).
    // A named line that another line uses, like nights = 6, is left out: the line using it counts.

    # Tags
    Coffee 4.50 #food
    Lunch 16 #food
    Bus 3.20 #travel
    total of #food

    # Carrying on from the line above
    Invoice 1000
    + 10%
    - 150
    × 2
    // Start a line with + - × or ÷ and a space, and it carries on from the answer above.

    # Subtotals
    Flights 840
    Hotel 810
    subtotal

    Food 320
    Taxis 95
    subtotal

    grand total
    // A subtotal adds everything since the last subtotal or heading.

    # Referring to another line
    // ⌘-click an answer, or right-click it, to write a reference to it where you are typing.
    // It reads like "line 3", and it follows its line when you add or remove lines above.

    # Units and conversions
    5 km in miles
    72 kg to lb
    2 hours + 45 minutes
    350 ml in cups
    5'10" in cm
    1h 30m + 45m
    1 1/2 cups in ml
    12 ft by 10 ft
    // Cups, spoons, pints and gallons follow your Mac's region. "US cup" and "imperial pint" always work.
    1 GB in MB
    100 fahrenheit in celsius

    # Currencies
    $40 + €15
    120 USD in GBP
    3 * 19.99 EUR in USD
    0.05 BTC in USD
    3 nights at $120
    $240 split 4 ways
    $30 per hour in EUR
    // "$" means the currency chosen in Settings. Rates refresh from the Abacus menu.

    # Dates and time zones
    today
    today + 3 weeks
    today + 1 month 3 days
    3 days ago
    25 Dec - today
    now in Tokyo
    3pm in London

    # Working days and time between dates
    today + 10 workdays
    days until 31 Dec
    days between 3 April and 12 June
    workdays from 1 March to 31 March
    days in February 2028
    9am to 5:30pm
    1:30 + 0:45 + 2:10
    time difference between London and Sydney

    # Everyday phrases
    half of 90
    midpoint between 5 and 10
    average of 12, 18 and 30
    larger of 40 and 65
    remainder of 17 divided by 5
    10 is to 20 as 50 is to what
    5!
    $900 at $30/hour
    30 hours at $30/hour
    random number between 1 and 6
    // A random number stays put until you edit its line.

    # Number formats
    1,250,000 / 4
    3.2e6
    0xFF
    0b1010
    255 in hex
    1.5k + 2M
    22 / 7 to 2 dp

    # Functions
    sqrt(144)
    round(3.14159, 2)
    abs(-12)
    min(4, 9, 2)
    max(4, 9, 2)
    sin(pi / 2)
    log(1000)

    # Comments, labels and headings
    // A line that starts with two slashes is a comment and is never calculated.
    Groceries: 86.40
    86.40 // a comment can also end a line
    Words before a colon are a label. A line that starts with # is a heading.

    # Outside this window
    // Quick sum: press ⌥⇧Space in any app, type a line, and Return copies its answer.
    // In other apps: select some sums, then choose Services ▸ Calculate with Abacus
    // from the app's menu or by right-clicking the selection.
    // In the Shortcuts app: add the Calculate action from Abacus.
    // Both shortcut keys can be changed in Settings.
    """
}
