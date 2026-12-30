// A keyboard shortcut as Abacus saves it. Everything else about shortcuts is FamilyKit's `ShortcutKeys`.
import FamilyKit

public struct KeyCombo: Codable, Equatable, Sendable {
    /// Virtual key code (kVK_…).
    public var keyCode: UInt32
    /// `NSEvent.ModifierFlags` raw value, limited to command, option, control and shift.
    public var modifiers: UInt

    public init(keyCode: UInt32, modifiers: UInt) {
        self.keyCode = keyCode; self.modifiers = modifiers
    }

    public init(_ keys: ShortcutKeys) {
        self.init(keyCode: UInt32(keys.keyCode), modifiers: keys.modifierFlags)
    }

    public var keys: ShortcutKeys { ShortcutKeys(keyCode: Int(keyCode), modifierFlags: modifiers) }
}
