extension Preferences {
    /// Gives `action` a shortcut, or none. Another action with the same shortcut loses it.
    mutating func setHotKey(_ combo: KeyCombo?, for action: HotKeyAction) {
        if let combo {
            hotKeys = hotKeys.filter { $0.value != combo }
        }
        hotKeys[action.rawValue] = combo
    }

    /// The action, other than `action` itself, that already has this shortcut.
    func user(of combo: KeyCombo, besides action: HotKeyAction) -> HotKeyAction? {
        HotKeyAction.allCases.first { $0 != action && hotKeys[$0.rawValue] == combo }
    }
}
