import AppKit
import Carbon.HIToolbox
import Testing
@testable import LanternSupport

func combo(_ key: Int, _ flags: NSEvent.ModifierFlags) -> KeyCombo {
    KeyCombo(keyCode: UInt32(key), modifiers: flags.rawValue)
}

@MainActor struct KeyComboTests {
    @Test func needsCommandControlOrAFunctionKey() {
        #expect(combo(kVK_ANSI_A, .command).isValid)
        #expect(combo(kVK_ANSI_A, [.control, .shift]).isValid)
        #expect(!combo(kVK_ANSI_A, [.option, .shift]).isValid)
        #expect(!combo(kVK_ANSI_A, []).isValid)
        #expect(combo(kVK_F5, []).isValid)
    }

    @Test func modifiersAreAlwaysCleaned() throws {
        let clean = combo(kVK_Space, .command)
        #expect(combo(kVK_Space, [.command, .capsLock]) == clean)
        var changed = combo(kVK_Space, [])
        changed.modifiers = NSEvent.ModifierFlags([.command, .function]).rawValue
        #expect(changed == clean)
        let raw = NSEvent.ModifierFlags([.command, .capsLock]).rawValue
        let decoded = try JSONDecoder().decode(KeyCombo.self, from: Data(#"{"keyCode":49,"modifiers":\#(raw)}"#.utf8))
        #expect(decoded == clean)
    }

    @Test func codableRoundTrip() throws {
        let original = combo(kVK_Space, [.control, .option])
        let data = try JSONEncoder().encode(original)
        #expect(try JSONDecoder().decode(KeyCombo.self, from: data) == original)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Int])
        #expect(json == ["keyCode": 49, "modifiers": Int(original.modifiers)])
    }

    @Test func carbonModifiers() {
        #expect(combo(0, [.control, .option]).carbonModifiers == UInt32(controlKey | optionKey))
        #expect(combo(0, [.command, .shift, .capsLock]).carbonModifiers == UInt32(cmdKey | shiftKey))
        #expect(combo(0, []).carbonModifiers == 0)
    }
}
