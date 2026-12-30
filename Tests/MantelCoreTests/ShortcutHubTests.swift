import FamilyKit
import Testing
@testable import MantelCore

final class FakeRegistrar: ShortcutRegistering {
    var onPress: (UInt32) -> Void = { _ in }
    var onRelease: (UInt32) -> Void = { _ in }
    var held: [UInt32: ShortcutKeys] = [:], refused: Set<ShortcutKeys> = []
    func register(_ keys: ShortcutKeys, id: UInt32) -> Bool {
        guard !refused.contains(keys), !held.values.contains(keys) else { return false }
        held[id] = keys
        return true
    }
    func unregister(id: UInt32) { held[id] = nil }
    func press(_ keys: ShortcutKeys) { for (id, key) in held where key == keys { onPress(id) } }
    func release(_ keys: ShortcutKeys) { for (id, key) in held where key == keys { onRelease(id) } }
}

@Suite struct ShortcutHubTests {
    let space = ShortcutKeys(keyCode: 49, modifierFlags: 0xC0000), two = ShortcutKeys(keyCode: 19, modifierFlags: 0x120000)

    @Test func eachPressReachesOnlyItsOwner() {
        let registrar = FakeRegistrar(), hub = ShortcutHub(registrar: registrar)
        var heard: [String] = []
        hub.set([.init(space, title: "Notes") { heard.append("abacus") }], for: .tool(.abacus))
        hub.set([.init(two, title: "Capture") { heard.append("grab") }], for: .tool(.grab))
        registrar.press(two); registrar.press(space); registrar.press(two)
        #expect(heard == ["grab", "abacus", "grab"])
    }

    @Test func aClashNamesTheOtherTool() {
        let registrar = FakeRegistrar(), hub = ShortcutHub(registrar: registrar)
        #expect(hub.set([.init(space, title: "Open") {}], for: .mantel).isEmpty)
        #expect(hub.set([.init(space, title: "Notes") {}], for: .tool(.abacus)) == [space: "⌃⌥Space is already used by Mantel."])
        #expect(hub.userOf(space, asking: .tool(.oblong)) == "Abacus" || hub.userOf(space, asking: .tool(.oblong)) == "Mantel")
        #expect(hub.userOf(two, asking: .mantel) == nil)
    }

    @Test func theSameKeysTwiceInOneTool() {
        let hub = ShortcutHub(registrar: FakeRegistrar())
        let problems = hub.set([.init(two, title: "Left Half") {}, .init(two, title: "Right Half") {}], for: .tool(.oblong))
        #expect(problems == [two: "⇧⌘2 is already used by Left Half."])
        #expect(hub.userOf(two, asking: .tool(.oblong)) == "Left Half")
    }

    @Test func removingFreesTheKeys() {
        let registrar = FakeRegistrar(), hub = ShortcutHub(registrar: registrar)
        hub.set([.init(space, title: "Notes") {}], for: .tool(.abacus))
        hub.remove(.tool(.abacus))
        #expect(registrar.held.isEmpty && hub.userOf(space, asking: .mantel) == nil)
        #expect(hub.set([.init(space, title: "Open") {}], for: .mantel).isEmpty)
    }

    @Test func aRefusalIsReported() {
        let registrar = FakeRegistrar(), hub = ShortcutHub(registrar: registrar)
        registrar.refused = [two]
        #expect(hub.set([.init(two, title: "Capture") {}], for: .tool(.grab)) == [two: "Another app is using this shortcut."])
    }

    @Test func pausedShortcutsComeBack() {
        let registrar = FakeRegistrar(), hub = ShortcutHub(registrar: registrar)
        hub.set([.init(space, title: "Notes") {}], for: .tool(.abacus))
        hub.pause()
        #expect(registrar.held.isEmpty)
        hub.set([.init(two, title: "Capture") {}], for: .tool(.grab))
        #expect(registrar.held.isEmpty)
        hub.resume(); hub.resume()
        #expect(Set(registrar.held.values) == [space, two] && registrar.held.count == 2)
    }

    @Test func aClashEndsWhenTheOtherToolStops() {
        let registrar = FakeRegistrar(), hub = ShortcutHub(registrar: registrar)
        var heard: [String] = []
        hub.set([.init(space, title: "Capture") { heard.append("grab") }], for: .tool(.grab))
        hub.set([.init(space, title: "Notes") { heard.append("abacus") }], for: .tool(.abacus))
        #expect(hub.problem(with: space, for: .tool(.abacus)) != nil && hub.otherUser(of: space, than: .tool(.abacus)) == "Grab")
        // Setting its shortcuts again must not lose them to whoever is waiting.
        hub.set([.init(space, title: "Capture") { heard.append("grab") }], for: .tool(.grab))
        registrar.press(space)
        hub.remove(.tool(.grab))
        registrar.press(space)
        #expect(heard == ["grab", "abacus"] && hub.problems.isEmpty)
    }

    @Test func aClashHasTheSameWinnerWhoeverStartsFirst() {
        let owners: [ShortcutHub.Owner] = [.mantel, .tool(.grab), .tool(.abacus)]
        for order in [[0, 1, 2], [2, 1, 0], [1, 2, 0], [2, 0, 1]] {
            let registrar = FakeRegistrar(), hub = ShortcutHub(registrar: registrar)
            var heard: [ShortcutHub.Owner] = [], released = 0
            for index in order {
                let owner = owners[index]
                hub.set([.init(space, title: "It", onRelease: { released += 1 }) { heard.append(owner) }], for: owner)
                if index == 2, index == order.first { registrar.press(space) }
            }
            registrar.press(space); registrar.release(space)
            #expect(heard.last == .mantel && registrar.held.count == 1 && released == heard.count, "\(order)")
            #expect(hub.problems == [.tool(.grab): [space: "⌃⌥Space is already used by Mantel."], .tool(.abacus): [space: "⌃⌥Space is already used by Mantel."]])
        }
    }

    @Test func aRefusedShortcutIsTriedAgain() {
        let registrar = FakeRegistrar(), hub = ShortcutHub(registrar: registrar)
        registrar.refused = [two]
        hub.set([.init(two, title: "Capture") {}, .init(space, title: "Other") {}], for: .tool(.grab))
        let kept = registrar.held
        hub.retry()
        #expect(hub.problem(with: two, for: .tool(.grab)) != nil && registrar.held == kept)
        registrar.refused = []
        hub.retry()
        #expect(hub.problems.isEmpty && Set(registrar.held.values) == [two, space])
        #expect(kept.allSatisfy { registrar.held[$0.key] == $0.value }, "What already works is left alone")
    }

    @Test func aHeldShortcutIsAlwaysLetGo() {
        let registrar = FakeRegistrar(), hub = ShortcutHub(registrar: registrar)
        var heard = ""
        let hold = ShortcutHub.Entry(space, title: "Hold", onRelease: { heard += "u" }) { heard += "d" }
        hub.set([hold], for: .tool(.lantern))
        registrar.press(space); registrar.release(space)
        #expect(heard == "du")
        registrar.press(space); registrar.press(space)
        #expect(heard == "dudud")
        hub.remove(.tool(.lantern))
        #expect(heard == "dududu")
        hub.set([hold], for: .tool(.lantern))
        registrar.press(space); hub.pause(); hub.resume()
        #expect(heard == "dudududu" && registrar.held.count == 1)
    }
}
