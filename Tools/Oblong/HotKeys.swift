import FamilyKit
import MantelCore
import OblongCore

/// Hands Oblong's shortcuts to Mantel, which holds everyone's.
final class HotKeys {
    func replaceAll(with shortcuts: [(Shortcut, () -> Void)]) {
        ShortcutHub.shared.set(shortcuts.map { .init($0.0.keys, title: "another Oblong shortcut", action: $0.1) }, for: .tool(.oblong))
    }
}

/// The settings file keeps its own type, so existing files stay valid.
extension Shortcut {
    init(_ keys: ShortcutKeys) { self.init(keyCode: keys.keyCode, modifierFlags: keys.modifierFlags) }
    var keys: ShortcutKeys { ShortcutKeys(keyCode: keyCode, modifierFlags: modifierFlags) }
}
