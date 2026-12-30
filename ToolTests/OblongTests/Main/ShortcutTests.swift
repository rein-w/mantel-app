import Foundation
import FamilyKit
import Testing
import OblongCore
@testable import Oblong

@MainActor
struct ShortcutTests {
    private let control = Shortcut.control, option = Shortcut.option, shift = Shortcut.shift, command = Shortcut.command

    @Test func shortcutsThatGetInTheWayAreRefused() {
        func isRefused(_ code: Int, _ flags: UInt) -> Bool {
            if case .refuse = KeyRecorder.decide(Shortcut(keyCode: code, modifierFlags: flags).keys, current: nil, allowsAny: false, userOf: { _ in nil }) { true } else { false }
        }
        let l = 37, c = 8, f5 = 96
        #expect(isRefused(l, 0) && isRefused(l, option) && isRefused(l, option | shift) && isRefused(c, command))
        #expect(!isRefused(c, control | option) && !isRefused(f5, 0))
    }

    @Test func everyDefaultShortcutIsAllowed() {
        for (action, shortcut) in ShortcutSet.controlOption.shortcuts {
            #expect(!shortcut.keys.isUsedInMostApps && !shortcut.keys.label.isEmpty, "\(action)")
        }
    }

    @Test func shortcutsSurviveTheRoundTrip() {
        for shortcut in ShortcutSet.allCases.flatMap(\.shortcuts.values) { #expect(Shortcut(shortcut.keys) == shortcut) }
    }

    @Test func failedSaveIsReportedAndLinksAreKept() throws {
        let folder = URL.temporaryDirectory.appending(path: "oblong-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let real = folder.appending(path: "real.json"), link = folder.appending(path: "link.json")
        try Data("{}".utf8).write(to: real)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let store = SettingsStore(file: link)
        store.settings.gap = 9
        #expect(store.saveProblem == nil && SettingsStore(file: real).settings.gap == 9)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == real.path)

        let blocked = SettingsStore(file: real.appending(path: "settings.json"))
        blocked.settings.gap = 5
        #expect(blocked.saveProblem != nil)
    }
}
