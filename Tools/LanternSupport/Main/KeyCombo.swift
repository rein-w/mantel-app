// A keyboard shortcut as Lantern saves it. FamilyKit shows and records them.
import AppKit
import Carbon.HIToolbox

public struct KeyCombo: Codable, Hashable, Sendable {
    /// Virtual key code (kVK_…).
    public var keyCode: UInt32
    /// `NSEvent.ModifierFlags` raw value, always limited to command, option, control and shift.
    public var modifiers: UInt {
        didSet { modifiers = Self.cleaned(modifiers) }
    }

    public init(keyCode: UInt32, modifiers: UInt) {
        self.keyCode = keyCode
        self.modifiers = Self.cleaned(modifiers)
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(keyCode: try values.decode(UInt32.self, forKey: .keyCode),
                  modifiers: try values.decode(UInt.self, forKey: .modifiers))
    }

    /// A system-wide shortcut needs command or control, or is a function key, so it never takes over normal typing.
    public var isValid: Bool {
        !modifierFlags.isDisjoint(with: [.command, .control]) || Self.functionKeys.contains(Int(keyCode))
    }

    private static let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                                       kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]

    public var modifierFlags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    private static func cleaned(_ raw: UInt) -> UInt {
        NSEvent.ModifierFlags(rawValue: raw).intersection(relevantModifiers).rawValue
    }

    /// The same modifiers in the form `RegisterEventHotKey` wants.
    var carbonModifiers: UInt32 {
        let flags = modifierFlags
        var carbon = 0
        if flags.contains(.command) { carbon |= cmdKey }
        if flags.contains(.option) { carbon |= optionKey }
        if flags.contains(.control) { carbon |= controlKey }
        if flags.contains(.shift) { carbon |= shiftKey }
        return UInt32(carbon)
    }
}
