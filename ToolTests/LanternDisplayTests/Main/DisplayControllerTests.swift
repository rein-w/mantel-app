import Synchronization
import Testing
@testable import LanternDisplay

/// Pretend displays. Nothing here touches a real screen.
private final class FakeDisplays: DisplayHardware {
    struct State {
        var infos: [DisplayInfo]
        var tables: [UInt32: ColorTable] = [:]
        var asleep = false, ignoresWrites = false, restoresToBlack = false
        var writes = 0, restores = 0
    }
    let state: Mutex<State>

    init(_ ids: [UInt32]) {
        state = Mutex(State(infos: ids.map(Self.info), tables: Dictionary(uniqueKeysWithValues: ids.map { ($0, .linear(count: 256)) })))
    }
    static func info(_ id: UInt32) -> DisplayInfo {
        DisplayInfo(id: "D\(id)", displayID: id, name: "Display \(id)", isBuiltIn: id == 1)
    }
    func set(_ change: (inout sending State) -> Void) { state.withLock { change(&$0) } }
    func table(_ id: UInt32) -> ColorTable? { state.withLock { $0.tables[id] } }
    var writes: Int { state.withLock { $0.writes } }
    var restores: Int { state.withLock { $0.restores } }

    func displayIDs() -> [UInt32] { state.withLock { $0.infos.map(\.displayID) } }
    func isAsleep(_ display: UInt32) -> Bool { state.withLock { $0.asleep } }
    func tableSize(_ display: UInt32) -> Int { 256 }
    func readTable(_ display: UInt32) -> ColorTable? { table(display) }
    func writeTable(_ table: ColorTable, to display: UInt32) -> Bool {
        state.withLock {
            $0.writes += 1
            if !$0.ignoresWrites { $0.tables[display] = table }
            return true
        }
    }
    func restoreColorProfiles() {
        state.withLock { state in
            state.restores += 1
            let level = state.restoresToBlack ? 0.0 : 1
            for id in state.tables.keys {
                state.tables[id] = .linear(count: 256).applying(ChannelGain(red: level, green: level, blue: level))
            }
        }
    }
    @MainActor func describeDisplays() -> [DisplayInfo] { state.withLock { $0.infos } }
}

@MainActor private final class FakeOverlays: OverlayTinting {
    var shown: [String: OverlayTint] = [:]
    func show(_ tint: OverlayTint, on display: DisplayInfo) -> Bool { shown[display.id] = tint; return true }
    func remove(_ id: String) { shown[id] = nil }
    func removeAll() { shown = [:] }
}

@MainActor @Suite struct DisplayControllerTests {
    private let hardware = FakeDisplays([1, 2])
    private let overlays = FakeOverlays()
    private let controller: DisplayController
    private let linear = ColorTable.linear(count: 256)
    private let warm = ChannelGain(red: 1, green: 0.6, blue: 0.25)
    private let mild = ChannelGain(red: 1, green: 0.9, blue: 0.8)

    init() { controller = DisplayController(hardware: hardware, overlays: overlays) }

    @Test func startingChangesNothing() {
        #expect(hardware.writes == 0 && hardware.restores == 0)
        #expect(controller.status == ["D1": .off, "D2": .off])
    }

    @Test func missingAndIdentityDisplaysAreUntouched() {
        controller.apply(["D1": warm, "D2": .identity])
        #expect(hardware.table(1) == linear.applying(warm))
        #expect(hardware.table(2) == linear)
        #expect(hardware.writes == 1 && hardware.restores == 0)
        #expect(controller.status == ["D1": .working, "D2": .off])
    }

    @Test func tintsNeverStackAndRepeatsAreSkipped() {
        controller.apply(["D1": warm])
        controller.apply(["D1": mild])
        controller.apply(["D1": mild])
        #expect(hardware.table(1) == linear.applying(mild))
        #expect(hardware.writes == 2)
    }

    @Test func fallsBackToALinearRampWhenTheTableIsNotNormal() {
        hardware.set { $0.tables[1] = .linear(count: 256).applying(ChannelGain(red: 0.01, green: 0.01, blue: 0.01)) }
        controller.apply(["D1": warm])
        #expect(hardware.table(1) == linear.applying(warm))
    }

    @Test func badValuesKeepTheCurrentTint() {
        controller.apply(["D1": warm])
        controller.apply(["D1": ChannelGain(red: .nan, green: 1, blue: 1)])
        #expect(hardware.table(1) == linear.applying(warm))
    }

    @Test func reportsAndRetriesAnIgnoredWrite() {
        hardware.set { $0.ignoresWrites = true }
        controller.apply(["D1": warm])
        #expect(controller.status["D1"] == .notApplied)
        hardware.set { $0.ignoresWrites = false }
        controller.apply(["D1": warm])
        #expect(controller.status["D1"] == .working)
    }

    @Test func turningOffOneDisplayKeepsTheOther() {
        controller.apply(["D1": warm, "D2": warm])
        controller.apply(["D2": warm])
        #expect(hardware.table(1) == linear && hardware.table(2) == linear.applying(warm))
        #expect(hardware.restores == 0)
        controller.apply([:])
        #expect(hardware.table(2) == linear)
        #expect(hardware.restores == 1)
    }

    @Test func switchingMethodNeverTintsTwice() {
        controller.apply(["D1": warm])
        controller.methods["D1"] = .overlay
        #expect(hardware.table(1) == linear)
        #expect(overlays.shown == ["D1": OverlayTint(warm)])
        #expect(controller.status["D1"] == .usingOverlay)
        controller.methods["D1"] = .colorTable
        #expect(overlays.shown.isEmpty)
        #expect(hardware.table(1) == linear.applying(warm))
    }

    @Test func sleepingDisplaysWaitForWake() {
        hardware.set { $0.asleep = true }
        controller.apply(["D1": warm])
        #expect(hardware.writes == 0)
        hardware.set { $0.asleep = false }
        controller.reapply()
        #expect(hardware.table(1) == linear.applying(warm))
    }

    @Test func reapplyRewritesAfterMacOSResetsTheTable() {
        controller.apply(["D1": warm])
        hardware.set { $0.tables[1] = .linear(count: 256) }
        controller.reapply()
        #expect(hardware.table(1) == linear.applying(warm))
    }

    @Test func followsDisplaysComingAndGoing() {
        var changes = 0
        controller.onChange = { changes += 1 }
        controller.apply(["D1": warm, "D3": warm])
        hardware.set { $0.infos = [FakeDisplays.info(1), FakeDisplays.info(3)]; $0.tables[3] = .linear(count: 256) }
        controller.reapply()
        #expect(controller.displays.map(\.id) == ["D1", "D3"])
        #expect(controller.status == ["D1": .working, "D3": .working])
        #expect(changes == 2)
        controller.reapply()
        #expect(changes == 2)
    }

    @Test func burstsOfEventsAreHandledOnce() async throws {
        controller.apply(["D1": warm])
        for _ in 0..<5 { controller.scheduleReapply(after: [.milliseconds(20)]) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(hardware.writes == 2)
    }

    @Test func restoreClearsEverythingAndStaysClear() {
        controller.methods["D2"] = .overlay
        controller.apply(["D1": warm, "D2": warm])
        controller.restore()
        #expect(hardware.table(1) == linear && overlays.shown.isEmpty)
        #expect(controller.status == ["D1": .off, "D2": .off])
        controller.reapply()
        #expect(hardware.table(1) == linear && overlays.shown.isEmpty)
    }

    @Test func rescueReplacesABlackTable() {
        hardware.set { $0.restoresToBlack = true }
        ScreenRescue.reset(hardware)
        #expect(hardware.table(1) == linear && hardware.table(2) == linear)
    }
}

/// Reads the real displays. Never writes to them.
@MainActor @Test func realDisplaysCanBeRead() {
    let system = SystemDisplays()
    for display in system.describeDisplays() {
        #expect(!display.id.isEmpty && !display.name.isEmpty)
        #expect(system.readTable(display.displayID)?.isWellFormed == true)
    }
}
