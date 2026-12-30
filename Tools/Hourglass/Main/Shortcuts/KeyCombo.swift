import FamilyKit

/// A keyboard shortcut as it is saved. Everything else about shortcuts comes from the shared `ShortcutKeys`.
struct KeyCombo: Codable, Hashable, Sendable {
    /// Virtual key code (kVK_...).
    var keyCode: UInt32
    /// `NSEvent.ModifierFlags` raw value, limited to command, option, control and shift.
    var modifiers: UInt
}

extension KeyCombo {
    init(_ keys: ShortcutKeys) { self.init(keyCode: UInt32(keys.keyCode), modifiers: keys.modifierFlags) }

    var keys: ShortcutKeys { ShortcutKeys(keyCode: Int(keyCode), modifierFlags: modifiers) }

    /// Has command or control, or is a function key. Option alone types characters, such as @ on a German keyboard.
    var isUsable: Bool { !keys.modifiers.isDisjoint(with: [.command, .control]) || keys.isFunctionKey }
}
