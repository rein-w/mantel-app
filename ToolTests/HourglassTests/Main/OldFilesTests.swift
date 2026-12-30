import Foundation
import HourglassCore
import Testing
@testable import Hourglass

/// Files written by Hourglass as it was before the style guide, on 24 December 2026.
func fixture(_ name: String) -> URL { Bundle.module.resourceURL!.appending(path: "Fixtures/\(name)") }

@MainActor
struct OldFilesTests {
    private let folder = URL.temporaryDirectory.appending(path: "HourglassTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func copy(_ name: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name)
        try FileManager.default.copyItem(at: fixture(name), to: file)
        return file
    }

    @Test func settingsAndShortcutsLoadAndSurviveBeingSavedAgain() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try copy("preferences.json")
        let store = PreferencesStore(file: file)
        var expected = Preferences()
        expected.sessionMinutes = 45; expected.shortBreakMinutes = 7; expected.longBreakMinutes = 22; expected.sessionsPerCycle = 5
        expected.breaks = .shortOnly; expected.autoStartSessions = true; expected.autoStartBreaks = true
        expected.manualFinish = true; expected.resetAfterInactivity = true
        expected.pauseOnSleep = true; expected.resumeOnWake = true; expected.keepAwake = true
        expected.alertSound = .marimba; expected.alertVolume = 0.35
        expected.ticks = true; expected.tickSound = .wood; expected.tickVolume = 0.2; expected.muteTicksInBreaks = false
        expected.menuBarStyle = .time; expected.widgetSize = .large
        expected.widgetShowsControlsOnHover = false; expected.widgetOnAllSpaces = false; expected.showCompletedOnly = true
        expected.hotKeys = ["toggle": KeyCombo(keyCode: 49, modifiers: 786_432), "skip": KeyCombo(keyCode: 97, modifiers: 0)]
        #expect(store.current == expected)
        // New since then, so not in the file.
        #expect(store.current.showInMenuBar)

        store.current.showInMenuBar = false
        expected.showInMenuBar = false
        #expect(PreferencesStore(file: file).current == expected)
    }

    @Test func statisticsLoad() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        // SQLite keeps two more files beside it.
        _ = try (copy("statistics.store-wal"), copy("statistics.store-shm"))
        let store = StatisticsStore(file: try copy("statistics.store"))
        let start = Date(timeIntervalSince1970: 1_766_500_000)
        #expect(store.problem == nil)
        #expect(store.allEntries() == [
            PeriodEntry(kind: .session, planned: .seconds(1500), elapsed: .seconds(1530), start: start, end: start + 1600, wasSkipped: false),
            PeriodEntry(kind: .longBreak, planned: .seconds(900), elapsed: .seconds(120), start: start + 1700, end: start + 1820, wasSkipped: true),
        ])
    }
}
