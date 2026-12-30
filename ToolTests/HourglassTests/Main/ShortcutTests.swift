import AppKit
import Carbon.HIToolbox
import FamilyKit
import Testing
@testable import Hourglass

/// Stands in for macOS, so no real shortcut is registered.
@MainActor
final class FakeHotKeys: HotKeyRegistering {
    var onPress: (UInt32) -> Void = { _ in }
    var held: [UInt32: KeyCombo] = [:]
    var takenByAnotherApp: Set<KeyCombo> = []
    var log: [String] = []

    func register(_ combo: KeyCombo, id: UInt32) -> Bool {
        log.append("+\(combo.keys.label)")
        guard !takenByAnotherApp.contains(combo), !held.values.contains(combo) else { return false }
        held[id] = combo
        return true
    }

    func unregister(id: UInt32) {
        if let combo = held.removeValue(forKey: id) { log.append("-\(combo.keys.label)") }
    }

    func press(_ combo: KeyCombo) {
        for (id, held) in held where held == combo { onPress(id) }
    }
}

private func combo(_ key: Int, _ flags: NSEvent.ModifierFlags = []) -> KeyCombo {
    KeyCombo(ShortcutKeys(keyCode: key, modifierFlags: flags.rawValue))
}

struct KeyComboTests {
    @Test func theSavedFormGoesToTheSharedOneAndBack() {
        for saved in [combo(kVK_Space, [.control, .option]), combo(kVK_F5), combo(kVK_LeftArrow, [.command, .shift])] {
            #expect(KeyCombo(saved.keys) == saved)
        }
        #expect(KeyCombo(keyCode: 49, modifiers: 786_432).keys.label == "⌃⌥Space")
    }

    @Test func neverTakesOverOrdinaryTyping() {
        #expect(!combo(kVK_ANSI_K).isUsable && !combo(kVK_ANSI_K, .shift).isUsable)
        // Types a character on many keyboards.
        #expect(!combo(kVK_ANSI_L, [.option, .shift]).isUsable)
        #expect(combo(kVK_F5).isUsable && combo(kVK_ANSI_K, .control).isUsable)
    }
}

@MainActor
struct HotKeyCenterTests {
    private let system = FakeHotKeys()
    private let a = combo(kVK_ANSI_A, [.control, .option])
    private let b = combo(kVK_ANSI_B, [.control, .option])

    @Test func pressesReachTheRightAction() {
        let center = HotKeyCenter(registrar: system)
        var pressed: [HotKeyAction] = []
        center.onPress = { pressed.append($0) }
        center.update(["skip": a, "toggleWidget": b, "notAnAction": combo(kVK_F5)])
        #expect(system.held.count == 2)
        system.press(b)
        system.press(a)
        #expect(pressed == [.toggleWidget, .skip])
    }

    @Test func changesOnlyWhatIsDifferent() {
        let center = HotKeyCenter(registrar: system)
        center.update(["stop": a, "skip": b])
        system.log = []
        center.update(["stop": a, "skip": b])
        #expect(system.log.isEmpty)
        center.update(["stop": a])
        #expect(system.log == ["-\(b.keys.label)"])
    }

    @Test func twoActionsCanSwap() {
        let center = HotKeyCenter(registrar: system)
        center.update(["stop": a, "skip": b])
        center.update(["stop": b, "skip": a])
        #expect(center.refused.isEmpty)
        var pressed: [HotKeyAction] = []
        center.onPress = { pressed.append($0) }
        system.press(a)
        #expect(pressed == [.skip])
    }

    @Test func reportsWhatWasRefusedAndTriesAgain() {
        let center = HotKeyCenter(registrar: system)
        system.takenByAnotherApp = [a]
        center.update(["stop": a, "skip": b])
        #expect(center.refused == [.stop])
        system.takenByAnotherApp = []
        center.update(["stop": a, "skip": b])
        #expect(center.refused.isEmpty)
        #expect(system.held.count == 2)
    }

    @Test func theSameShortcutTwiceIsRefusedUntilTheFirstLetsGo() {
        let center = HotKeyCenter(registrar: system)
        center.update(["stop": a, "skip": a])
        #expect(center.refused == [.skip])
        center.update(["skip": a])
        #expect(center.refused.isEmpty)
        #expect(Array(system.held.values) == [a])
    }

    @Test func neverTakesABareLetter() {
        let center = HotKeyCenter(registrar: system)
        center.update(["stop": combo(kVK_ANSI_A)])
        #expect(system.log.isEmpty)
        #expect(center.refused == [.stop])
    }

    @Test func suspendingReleasesAndRestores() {
        let center = HotKeyCenter(registrar: system)
        center.update(["stop": a])
        center.isSuspended = true
        #expect(system.held.isEmpty)
        // A change made meanwhile waits.
        center.update(["stop": b])
        #expect(system.held.isEmpty)
        center.isSuspended = false
        #expect(Array(system.held.values) == [b])
        #expect(!system.log.dropFirst(2).contains("+\(a.keys.label)"))
    }
}
