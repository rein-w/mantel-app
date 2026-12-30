import AppKit

enum ThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    /// nil follows the system setting.
    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// The notepad's own colours: the page, its text and its answers. Everything around the page uses
/// FamilyKit's `Palette` and the Mac's own colours. The names come from the things an abacus and a
/// ledger are made of. Every colour is dynamic, so views only have to redraw when the appearance
/// changes; nothing caches a resolved colour.
/// All text colours reach a contrast of 4.5:1 or more on the page in both themes.
enum Theme {
    /// Paper by day, lacquer by night: the page you write on.
    static let background = dynamic(light: 0xFAF6EC, dark: 0x1B1A17)
    /// Ink: what you write.
    static let text = dynamic(light: 0x2A2620, dark: 0xECE6D8)
    /// Pencil: labels, comments and operators.
    static let muted = dynamic(light: 0x6F6756, dark: 0x8A8375)
    /// Brass: answers.
    static let brass = dynamic(light: 0x96560F, dark: 0xE9B44C)
    /// Verdigris: words Abacus understands (units, currencies, functions, dates).
    static let verdigris = dynamic(light: 0x27707A, dark: 0x7FB7BE)
    /// Clay: the names you define yourself.
    static let clay = dynamic(light: 0xAC4A2A, dark: 0xD98E73)
    static let error = dynamic(light: 0xB0453C, dark: 0xC9817A)

    static let hairline = dynamic(light: NSColor.black.withAlphaComponent(0.08), dark: NSColor.white.withAlphaComponent(0.08))
    /// Text selection: the answer colour, thinned.
    static let selection = dynamic(light: hex(0x96560F).withAlphaComponent(0.20), dark: hex(0xE9B44C).withAlphaComponent(0.24))
    /// Wash behind a hovered answer.
    static let answerHover = dynamic(light: hex(0x96560F).withAlphaComponent(0.12), dark: hex(0xE9B44C).withAlphaComponent(0.14))

    static func hex(_ value: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    private static func dynamic(light: Int, dark: Int) -> NSColor {
        dynamic(light: hex(light), dark: hex(dark))
    }

    private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }

    /// The editor's fonts and line metrics for one font size.
    struct Fonts {
        let size: CGFloat
        let body: NSFont
        let comment: NSFont
        let heading: NSFont
        let answer: NSFont
        let error: NSFont
        /// Height of an ordinary line: about 1.4 × the font size.
        let lineHeight: CGFloat
        /// Headings keep the same proportion; their first row also gets `headingExtraAbove`.
        let headingLineHeight: CGFloat
        let headingExtraAbove: CGFloat

        init(size: CGFloat) {
            self.size = size
            // Apple's system faces throughout: SF Mono for what you type, SF Pro for the rest.
            let body = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
            self.body = body
            comment = NSFont(descriptor: body.fontDescriptor.withSymbolicTraits(.italic), size: size) ?? body
            let headingSize = (size * 1.15 * 2).rounded() / 2
            heading = NSFont.systemFont(ofSize: headingSize, weight: .bold)
            // Fixed-width digits, so figures line up in their column.
            answer = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
            error = NSFont.systemFont(ofSize: max(10, (size * 0.85).rounded()), weight: .regular)
            lineHeight = (size * 1.4).rounded()
            headingExtraAbove = (size * 0.3).rounded()
            headingLineHeight = (headingSize * 1.4).rounded()
        }
    }
}
