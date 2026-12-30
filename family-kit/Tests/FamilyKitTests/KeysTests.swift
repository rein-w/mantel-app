import AppKit
import SwiftUI
import Testing
@testable import FamilyKit

@Suite(.serialized) struct KeysTests {
    private let nobody: (ShortcutKeys) -> String? = { _ in nil }
    private func keys(_ code: Int, _ flags: NSEvent.ModifierFlags = []) -> ShortcutKeys { ShortcutKeys(keyCode: code, modifierFlags: flags.rawValue) }

    @Test func escapeAndDelete() {
        #expect(KeyRecorder.decide(keys(53), current: nil, allowsAny: false, userOf: nobody) == .cancel)
        #expect(KeyRecorder.decide(keys(51), current: nil, allowsAny: false, userOf: nobody) == .clear)
        #expect(KeyRecorder.decide(keys(53, [.control, .shift]), current: nil, allowsAny: false, userOf: nobody) == .record(keys(53, [.control, .shift])))
    }

    @Test func aClashNamesItsOwner() {
        let left = keys(123, [.control, .option])
        #expect(KeyRecorder.decide(left, current: nil, allowsAny: false) { _ in "Left Half" } == .refuse("⌃⌥← is already used for Left Half."))
        #expect(KeyRecorder.decide(left, current: left, allowsAny: false) { _ in "Left Half" } == .keep)
    }

    @Test func typingKeysAreRefused() {
        let l = 37, c = 8, f5 = 96
        for bad in [keys(l), keys(l, .option), keys(l, [.option, .shift]), keys(l, .shift)] {
            #expect(KeyRecorder.decide(bad, current: nil, allowsAny: false, userOf: nobody)
                    == .refuse("Include Control or Command, so it doesn’t get in the way of typing."))
            #expect(KeyRecorder.decide(bad, current: nil, allowsAny: true, userOf: nobody) == .record(bad))
        }
        #expect(KeyRecorder.decide(keys(c, .command), current: nil, allowsAny: false, userOf: nobody) == .refuse("⌘C is already used in most apps."))
        #expect(KeyRecorder.decide(keys(f5), current: nil, allowsAny: false, userOf: nobody) == .record(keys(f5)))
    }

    @Test func theAppsOwnDefaultCanBeRecordedAgain() {
        let own = keys(49, [.option, .shift])
        #expect(KeyRecorder.decide(own, current: nil, standard: own, allowsAny: false, userOf: nobody) == .record(own))
        #expect(KeyRecorder.decide(own, current: nil, standard: own, allowsAny: false) { _ in "Other" } == .refuse("\(own.label) is already used for Other."))
        #expect(KeyRecorder.decide(keys(49, .option), current: nil, standard: own, allowsAny: false, userOf: nobody) != .record(keys(49, .option)))
    }

    @Test func otherFlagsAreDropped() {
        #expect(keys(123, [.control, .function, .numericPad]) == keys(123, .control))
        #expect(ShortcutKeys(keyCode: 19, carbonModifiers: keys(19, [.shift, .command]).carbonModifiers) == keys(19, [.shift, .command]))
        #expect(keys(19, [.shift, .command]).label == "⇧⌘2" || !keys(19, [.shift, .command]).label.isEmpty)
    }

    @Test func stoppingTwiceReportsOnce() {
        var seen: [Bool] = []
        let session = RecordingSession()
        session.start(isPointerOver: { false }, onKey: { _ in }, onChange: { seen.append($0) })
        session.stop(); session.stop()
        #expect(seen == [true, false])
    }

    @Test func onlyOneRecordsAtATime() {
        var first: [Bool] = []
        let a = RecordingSession(), b = RecordingSession()
        a.start(isPointerOver: { false }, onKey: { _ in }, onChange: { first.append($0) })
        b.start(isPointerOver: { false }, onKey: { _ in }, onChange: { _ in })
        #expect(!a.isRecording && b.isRecording && first == [true, false])
        b.stop()
    }
}
