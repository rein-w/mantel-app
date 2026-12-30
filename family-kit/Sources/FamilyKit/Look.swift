import AppKit
import SwiftUI

/// One colour with its light and dark values. Follows the appearance by itself.
public nonisolated struct Tint: Hashable, Sendable {
    public let light, dark: UInt32

    public init(_ light: UInt32, _ dark: UInt32) {
        self.light = light
        self.dark = dark
    }

    public var ns: NSColor {
        let (light, dark) = (light, dark)
        return NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                           blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        }
    }

    public var color: Color { Color(nsColor: ns) }
}

/// The family colours. Everything else is the Mac's own.
public nonisolated enum Palette {
    /// The fill of the one main button, and its label.
    public static let mainAction = Tint(0xB83D1C, 0xF26A3F), onMainAction = Tint(0xFFFFFF, 0x1C1C1E)
    /// Links and other orange words.
    public static let orangeText = Tint(0xB83D1C, 0xFF9776)
    /// Switches, sliders, progress and selected things. Never behind or in small text.
    public static let highlight = Tint(0xE8552B, 0xF26A3F)
    public static let success = Tint(0x1B7A36, 0x4CD070), warning = Tint(0x8A6100, 0xF2C14E)
    /// Deleting and errors.
    public static let danger = Tint(0xBE123C, 0xFF7B92), onDanger = Tint(0xFFFFFF, 0x1C1C1E)
    public static let neutral = Tint(0xE8E8ED, 0x3A3A3C), quietText = Tint(0x636368, 0xA1A1A8)
}

/// Steps for layouts we make ourselves. Standard forms keep their own spacing.
public nonisolated enum Space {
    public static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24, xxl: CGFloat = 32
}

public nonisolated enum Corner {
    public static let small: CGFloat = 6, card: CGFloat = 12, panel: CGFloat = 16
}

public nonisolated enum Measure {
    public static let settingsWidth: CGFloat = 500, settingsMaxHeight: CGFloat = 600, sheetWidth: CGFloat = 400, popoverWidth: CGFloat = 320
    public static let recorderWidth: CGFloat = 160, hitArea: CGFloat = 28, rowButtonMinWidth: CGFloat = 72
}

public nonisolated enum Timing {
    /// Seconds. Nothing opened by a keyboard shortcut animates in.
    public static let appear = 0.18, vanish = 0.12
    public static let success: Duration = .seconds(1.5), failure: Duration = .seconds(4)
}
