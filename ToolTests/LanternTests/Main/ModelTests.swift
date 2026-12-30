import AppKit
import FamilyKit
import LanternCore
import MantelCore
import Testing
@testable import Lantern

/// Models here have no screen, so nothing is tinted and no real shortcut or permission is used.
@MainActor struct ModelTests {
    @MainActor private final class Log { var said: [String] = [], kinds: [MessageKind] = [], asked: [Bool] = [], dark: [Bool] = [], allows = false, answer = PermissionAnswer.notAsked }
    private let log = Log()

    private func model(tone: Tone = Tone(kelvin: 3400), _ change: (inout Preferences) -> Void = { _ in }) -> AppModel {
        var preferences = Preferences.initial
        preferences.schedule.day = tone; preferences.schedule.sunset = tone; preferences.schedule.bedtime = tone
        change(&preferences)
        let log = log
        let model = AppModel(preferences: preferences, permissions: PermissionCenter(mac: MacPermissions(
            now: { _ in nil }, check: { _, _ in log.asked.append(false); return log.allows ? .allowed : log.answer },
            prompt: { _ in log.asked.append(true); log.answer = .refused }, openList: { _ in })),
            setDark: { log.dark.append($0); return true })
        model.announce = { log.said.append($0); log.kinds.append($1) }
        return model
    }

    // MARK: Shortcuts always say something

    @Test func turningOnAndOff() {
        let model = model()
        model.perform(.toggle); model.perform(.toggle); model.perform(.restore)
        #expect(log.said == ["Lantern is off", "Lantern is on", "Screen restored. Lantern is off."])
        #expect(!model.preferences.isOn)
    }

    @Test func changesSayTheNewValue() {
        let model = model()
        model.perform(.warmer); model.perform(.dimmer)
        #expect(log.said == ["\(model.current.kelvinText) · Soft lamp", "Dimming 5%"] && model.current.kelvin < 3400)
        #expect(log.kinds.allSatisfy { if case .success = $0 { true } else { false } })
    }

    @Test func limitsSaySo() {
        let model = model(tone: .neutral)
        model.perform(.cooler); model.perform(.brighter); model.perform(.trueColours)
        #expect(log.said == ["Already at its coolest", "Already at full brightness", "Already showing true colours"])
    }

    @Test func aShortcutWithNoEffectSaysWhy() {
        let off = model { $0.isOn = false }
        off.perform(.warmer)
        #expect(log.said == ["Lantern is off"] && off.adjustment == nil)
        let ruled = model { $0.rules = [AppRule(bundleID: "x", name: "Photos", effect: .off)] }
        ruled.pose(frontApp: ("x", "Photos"))
        ruled.perform(.warmer)
        #expect(log.said.last == "Off for Photos")
    }

    // MARK: Permissions

    @Test func darkModeAsksWhenTurnedOn() async {
        let model = model()
        await model.setDarkAtSunset(true)
        #expect(log.asked.filter(\.self).count == 1 && model.preferences.darkAtSunset && model.isBlocked(.automation))
        log.allows = true
        await model.checkPermissions()
        #expect(log.asked.filter(\.self).count == 1 && !model.isBlocked(.automation))
        await model.setDarkAtSunset(false)
        #expect(log.asked.filter(\.self).count == 1)
    }

    @Test func sunsetNeverAsks() async throws {
        let model = model { $0.darkAtSunset = true }
        model.switchAppearance(dark: true)
        for _ in 0..<100 where !model.isBlocked(.automation) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(log.asked == [false] && log.dark.isEmpty && model.isBlocked(.automation))
        log.allows = true
        model.switchAppearance(dark: true)
        for _ in 0..<100 where log.dark.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(log.asked == [false, false] && log.dark == [true] && !model.isBlocked(.automation))
    }

    @Test func permissionsAreLeftAloneWhileTheirOptionsAreOff() async {
        await model().checkPermissions()
        #expect(log.asked.isEmpty)
    }

    @Test func everyTabFitsTheFamily() {
        #expect(Page.allCases.map(\.title) == ["General", "Schedule", "Displays", "Shortcuts", "About"])
        for page in Page.allCases { #expect(NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil) != nil) }
    }
}
