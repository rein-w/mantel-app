import Foundation
import Observation

/// Registers system-wide shortcuts.
@MainActor @Observable
final class HotKeyCenter {
    @ObservationIgnored var onPress: (HotKeyAction) -> Void = { _ in }
    /// Actions whose shortcut macOS refused, usually because another app has it.
    private(set) var refused: Set<HotKeyAction> = []
    /// Lets a shortcut that is in use be typed without setting it off, while a new one is recorded.
    @ObservationIgnored var isSuspended = false { didSet { if oldValue != isSuspended { apply() } } }

    @ObservationIgnored private let registrar: any HotKeyRegistering
    @ObservationIgnored private var wanted: [HotKeyAction: KeyCombo] = [:]
    @ObservationIgnored private var registered: [HotKeyAction: KeyCombo] = [:]

    init(registrar: any HotKeyRegistering = CarbonHotKeys()) {
        self.registrar = registrar
        registrar.onPress = { [weak self] id in
            guard let self, let action = HotKeyAction.allCases.first(where: { $0.hotKeyID == id }),
                  registered[action] != nil else { return }
            onPress(action)
        }
    }

    /// Makes the registered shortcuts match `hotKeys`, keyed by `HotKeyAction.rawValue`.
    func update(_ hotKeys: [String: KeyCombo]) {
        wanted = [:]
        for action in HotKeyAction.allCases { wanted[action] = hotKeys[action.rawValue] }
        apply()
    }

    private func apply() {
        guard !isSuspended else { return releaseAll() }

        // Release everything that changed first, so two actions can swap shortcuts.
        for (action, combo) in registered where wanted[action] != combo { release(action) }

        var refused: Set<HotKeyAction> = []
        for action in HotKeyAction.allCases {
            guard let combo = wanted[action], registered[action] == nil else { continue }
            // A saved file could hold a bare letter, which would stop that letter being typed anywhere.
            if combo.isUsable, !registered.values.contains(combo), registrar.register(combo, id: action.hotKeyID) {
                registered[action] = combo
            } else {
                refused.insert(action)
            }
        }
        if refused != self.refused { self.refused = refused }
    }

    private func release(_ action: HotKeyAction) {
        registrar.unregister(id: action.hotKeyID)
        registered[action] = nil
    }

    private func releaseAll() {
        for action in registered.keys { release(action) }
    }
}

private extension HotKeyAction {
    var hotKeyID: UInt32 { UInt32(Self.allCases.firstIndex(of: self)!) + 1 }
}
