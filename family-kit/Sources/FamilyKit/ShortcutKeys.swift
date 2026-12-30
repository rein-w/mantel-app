import AppKit
import Carbon.HIToolbox

/// A keyboard shortcut. Apps keep their own saved format and convert to this, so existing settings stay valid.
public nonisolated struct ShortcutKeys: Hashable, Sendable {
    public let keyCode: Int
    /// `NSEvent.ModifierFlags`, only ever Control, Option, Shift and Command.
    public let modifierFlags: UInt

    public init(keyCode: Int, modifierFlags: UInt) {
        self.keyCode = keyCode
        // Other bits, such as Fn, would stop two equal shortcuts from matching.
        self.modifierFlags = NSEvent.ModifierFlags(rawValue: modifierFlags).intersection([.control, .option, .shift, .command]).rawValue
    }

    public init(keyCode: Int, carbonModifiers: UInt32) {
        var flags: NSEvent.ModifierFlags = []
        for (flag, key) in [(NSEvent.ModifierFlags.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
        where carbonModifiers & UInt32(key) != 0 { flags.insert(flag) }
        self.init(keyCode: keyCode, modifierFlags: flags.rawValue)
    }

    public init(_ event: NSEvent) {
        self.init(keyCode: Int(event.keyCode), modifierFlags: event.modifierFlags.rawValue)
    }

    public var modifiers: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifierFlags).intersection([.control, .option, .shift, .command])
    }

    public var carbonModifiers: UInt32 {
        var result = 0
        if modifiers.contains(.control) { result |= controlKey }
        if modifiers.contains(.option) { result |= optionKey }
        if modifiers.contains(.shift) { result |= shiftKey }
        if modifiers.contains(.command) { result |= cmdKey }
        return UInt32(result)
    }

    /// For example ⌃⌥← or ⌃⌥U.
    public var label: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + (Self.specialKeys[keyCode]?.label ?? capital ?? "Key \(keyCode)")
    }

    /// Some letters have no single capital: "ß" would become "SS".
    private var capital: String? {
        character.map { $0.uppercased().count == $0.count ? $0.uppercased() : $0 }
    }

    /// The same key in the form menus use.
    public var menuKey: String { Self.specialKeys[keyCode]?.menuKey ?? character ?? "" }

    public var isFunctionKey: Bool { Self.specialKeys[keyCode]?.label.hasPrefix("F") ?? false }

    /// True if macOS already uses this shortcut, such as for Spotlight or screenshots.
    public var isUsedByMacOS: Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        // macOS adds the Fn bit to arrows, function keys and the like. Space, Return, Tab, Delete and Escape don't have it.
        let plain = [kVK_Space, kVK_Return, kVK_Tab, kVK_Delete, kVK_Escape, kVK_ANSI_KeypadEnter]
        let fn = Self.specialKeys[keyCode] != nil && !plain.contains(keyCode) ? 0x20000 : 0
        return keys.contains {
            $0[kHISymbolicHotKeyEnabled as String] as? Bool == true && $0[kHISymbolicHotKeyCode as String] as? Int == keyCode
                && $0[kHISymbolicHotKeyModifiers as String] as? Int == Int(carbonModifiers) | fn
        }
    }

    /// Copy, paste, quit and the like, which would stop working in every app.
    public var isUsedInMostApps: Bool {
        let key = menuKey.lowercased()
        if modifiers == .command { return "acfhmnopqstvwxz,".contains(key) && key.count == 1 || key == "\t" }
        if modifiers == [.command, .shift] { return ["q", "s", "t", "z", "\t"].contains(key) }
        return false
    }

    /// What the key types in the current keyboard layout.
    private var character: String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0, length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { buffer in
            UCKeyTranslate(buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(keyCode),
                           UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                           &deadKeys, characters.count, &length, &characters)
        }
        let text = String(utf16CodeUnits: characters, count: length).trimmingCharacters(in: .controlCharacters)
        return status == noErr && !text.isEmpty ? text : nil
    }

    private static let specialKeys: [Int: (label: String, menuKey: String)] = {
        func key(_ code: Int) -> String { String(UnicodeScalar(UInt16(code))!) }
        var keys: [Int: (String, String)] = [
            kVK_LeftArrow: ("←", key(NSLeftArrowFunctionKey)), kVK_RightArrow: ("→", key(NSRightArrowFunctionKey)),
            kVK_UpArrow: ("↑", key(NSUpArrowFunctionKey)), kVK_DownArrow: ("↓", key(NSDownArrowFunctionKey)),
            kVK_Return: ("↩", "\r"), kVK_ANSI_KeypadEnter: ("⌅", key(NSEnterCharacter)), kVK_Tab: ("⇥", "\t"),
            kVK_Space: ("Space", " "), kVK_Delete: ("⌫", key(NSBackspaceCharacter)), kVK_ForwardDelete: ("⌦", key(NSDeleteFunctionKey)),
            kVK_Escape: ("⎋", key(0x1B)), kVK_Home: ("↖", key(NSHomeFunctionKey)), kVK_End: ("↘", key(NSEndFunctionKey)),
            kVK_PageUp: ("⇞", key(NSPageUpFunctionKey)), kVK_PageDown: ("⇟", key(NSPageDownFunctionKey)),
        ]
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for (index, code) in functionKeys.enumerated() { keys[code] = ("F\(index + 1)", key(NSF1FunctionKey + index)) }
        return keys
    }()
}
