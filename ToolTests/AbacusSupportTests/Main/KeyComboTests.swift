import XCTest
import AppKit
import Carbon.HIToolbox
import FamilyKit
@testable import AbacusSupport

// No hot key is registered in these tests.
final class KeyComboTests: XCTestCase {
    private func combo(_ key: Int, _ flags: NSEvent.ModifierFlags) -> KeyCombo {
        KeyCombo(keyCode: UInt32(key), modifiers: flags.rawValue)
    }

    func testCodableRoundTrip() throws {
        let original = combo(kVK_Space, [.control, .option])
        let data = try JSONEncoder().encode(original)
        XCTAssertEqual(try JSONDecoder().decode(KeyCombo.self, from: data), original)

        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["keyCode", "modifiers"])
        XCTAssertEqual(json["keyCode"] as? Int, 49)

        let optional: KeyCombo? = nil
        let none = try JSONEncoder().encode([optional])
        XCTAssertEqual(try JSONDecoder().decode([KeyCombo?].self, from: none), [nil])
    }

    /// Exactly what earlier versions of Abacus wrote for the default shortcuts.
    func testShortcutsSavedByTheOldVersionStillRead() throws {
        for (json, label) in [(#"{"keyCode":49,"modifiers":786432}"#, "⌃⌥Space"), (#"{"modifiers":655360,"keyCode":49}"#, "⌥⇧Space")] {
            let saved = try JSONDecoder().decode(KeyCombo.self, from: Data(json.utf8))
            XCTAssertEqual(saved.keys.label, label)
            XCTAssertEqual(KeyCombo(saved.keys), saved, "and is written back unchanged")
        }
    }

    func testConversionKeepsOnlyTheFourModifiers() {
        XCTAssertEqual(combo(kVK_Space, [.command, .capsLock, .function]).keys, ShortcutKeys(keyCode: kVK_Space, carbonModifiers: UInt32(cmdKey)))
        XCTAssertEqual(combo(0, [.command, .shift, .option, .control]).keys.carbonModifiers, UInt32(cmdKey | shiftKey | optionKey | controlKey))
    }
}
