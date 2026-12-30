import AppKit
import FamilyKit
import Foundation
import MantelCore
import Testing
@testable import Kettle

/// A Mac and a clock that do as they are told.
final class PretendMac {
    var held: [Int: (screen: Bool, seconds: Double?)] = [:], made = 0, most = 0
    var accepts = true, battery: Battery? = Battery(percent: 80, isCharging: false), sleepIsOff = false
    var watchers = 0
    private var tell: ((MacChange) -> Void)?
    var now = ContinuousClock.now, date = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var sleepers: [UUID: (until: ContinuousClock.Instant, go: CheckedContinuation<Void, Never>)] = [:]

    var mac: Mac {
        Mac(hold: { [self] screen, seconds in
            guard accepts else { return nil }
            made += 1
            let id = made
            held[id] = (screen, seconds)
            most = max(most, held.count)
            return { [weak self] in self?.held[id] = nil }
        }, battery: { [self] in battery }, sleepIsOff: { [self] in sleepIsOff },
        watch: { [self] change in
            watchers += 1
            tell = change
            return { [weak self] in self?.watchers -= 1; self?.tell = nil }
        })
    }
    var time: Time {
        Time(now: { [self] in now }, date: { [self] in date }, sleep: { [self] until in
            let id = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { if Task.isCancelled || until <= now { $0.resume() } else { sleepers[id] = (until, $0) } }
            } onCancel: { Task { @MainActor in self.sleepers.removeValue(forKey: id)?.go.resume() } }
            try Task.checkCancellation()
        })
    }
    func say(_ change: MacChange) { tell?(change) }
    /// Time goes by, awake or asleep.
    func pass(_ seconds: Double) async {
        now += .seconds(seconds)
        date += seconds
        for (id, sleeper) in sleepers where sleeper.until <= now { sleepers[id] = nil; sleeper.go.resume() }
        for _ in 0..<20 { await Task.yield() }
    }
    func settle() async { for _ in 0..<20 { await Task.yield() } }
}

@Suite struct KettleTests {
    let mac = PretendMac()
    func kettle(_ choices: SavedChoices = SavedChoices(folder: nil)) -> Kettle { Kettle(mac: mac.mac, clock: mac.time, choices: choices) }

    @Test func nothingIsHeldUntilItIsStarted() {
        let kettle = kettle()
        #expect(!kettle.isOn && mac.made == 0 && mac.watchers == 0)
        #expect(kettle.keepsScreen)
    }

    @Test func itEndsByItself() async {
        let kettle = kettle()
        kettle.start(30)
        await mac.settle()
        #expect(kettle.isOn && kettle.end == mac.date + 1800 && mac.held.count == 1 && mac.watchers == 1)
        await mac.pass(1799)
        #expect(kettle.isOn && mac.held.count == 1)
        await mac.pass(1)
        #expect(!kettle.isOn && mac.held.isEmpty && mac.watchers == 0 && kettle.note == nil)
    }

    @Test func aMacThatSleptPastTheEndIsLetGoAtOnce() async {
        let kettle = kettle()
        kettle.start(30)
        await mac.settle()
        // The wait may wake late, so waking up settles it by itself.
        mac.now += .seconds(7200); mac.date += 7200
        mac.say(.wokeUp)
        #expect(!kettle.isOn && mac.held.isEmpty)
    }

    @Test func wakingAsksAgainForTheTimeThatIsLeft() async throws {
        let kettle = kettle()
        kettle.start(60)
        await mac.settle()
        mac.now += .seconds(1800); mac.date += 1800
        mac.say(.wokeUp)
        #expect(kettle.isOn && mac.made == 2 && mac.held.count == 1)
        let seconds = try #require(mac.held.values.first?.seconds)
        #expect((1800...1830).contains(seconds))
    }

    @Test func theRequestHasALimitOfItsOwn() throws {
        let kettle = kettle()
        kettle.start(30)
        let seconds = try #require(mac.held.values.first?.seconds)
        #expect(kettle.isOn && (1800...1830).contains(seconds), "Not shorter than it says, and never without an end")
    }

    @Test func theScreenChoiceIsKeptButNotBeingOn() {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kettle-\(UUID().uuidString)")
        let first = kettle(SavedChoices(folder: folder))
        first.start(nil)
        first.keepsScreen = false
        let second = kettle(SavedChoices(folder: folder))
        #expect(!second.isOn && !second.keepsScreen)
    }

    // MARK: No end time

    @Test func withoutAnEndItGoesOnUntilItIsStopped() async {
        let kettle = kettle()
        kettle.start(nil)
        await mac.settle()
        #expect(kettle.isOn && kettle.end == nil && kettle.left == 0 && mac.held.values.map(\.seconds) == [nil])
        await mac.pass(10 * 86_400)
        for change in [MacChange.wokeUp, .clock, .power, .locked, .unlocked] { mac.say(change) }
        #expect(kettle.isOn && kettle.end == nil && mac.held.count == 1 && mac.held.values.first?.seconds == nil && mac.watchers == 1)
        kettle.stop()
        #expect(!kettle.isOn && mac.held.isEmpty && mac.watchers == 0)
    }

    @Test func thereIsNothingToAddToWithoutAnEnd() {
        let kettle = kettle()
        kettle.start(nil)
        #expect(!kettle.canAdd)
        kettle.addHalfHour()
        #expect(kettle.end == nil && mac.made == 1)
    }

    @Test func fromATimeToNoEnd() async {
        let kettle = kettle()
        kettle.start(30)
        await mac.settle()
        kettle.start(nil)
        #expect(kettle.isOn && kettle.end == nil && mac.held.count == 1 && mac.most == 2, "The new one is there before the old one goes")
        await mac.pass(3600)
        #expect(kettle.isOn, "The old end no longer counts")
    }

    @Test func fromNoEndToATime() async {
        let kettle = kettle()
        kettle.start(nil)
        await mac.pass(5000)
        kettle.start(30)
        #expect(kettle.end == mac.date + 1800 && mac.held.count == 1 && mac.most == 2 && mac.watchers == 1)
        await mac.pass(1800)
        #expect(!kettle.isOn && mac.held.isEmpty)
    }

    @Test func aLowBatteryAlsoEndsItWithoutAnEnd() {
        let kettle = kettle()
        kettle.start(nil)
        mac.battery = Battery(percent: 20, isCharging: false)
        mac.say(.power)
        #expect(!kettle.isOn && kettle.note == .stoppedByBattery && mac.held.isEmpty)
        kettle.start(nil)
        #expect(!kettle.isOn && kettle.note == .batteryIsLow)
        mac.battery = Battery(percent: 20, isCharging: true)
        mac.say(.power)
        #expect(!kettle.isOn && kettle.note == nil, "It doesn't start again by itself")
    }

    @Test func startingAgainWithABatteryThatRanLowStopsIt() {
        let kettle = kettle()
        kettle.start(30)
        mac.battery = Battery(percent: 20, isCharging: false)
        kettle.start(nil)
        #expect(!kettle.isOn && kettle.end == nil && mac.held.isEmpty && kettle.note == .batteryIsLow)
    }

    @Test func itKnowsWhetherTheBatteryMayEndIt() {
        let kettle = kettle()
        kettle.start(nil)
        #expect(kettle.isOnBattery)
        mac.battery = Battery(percent: 60, isCharging: true)
        mac.say(.power)
        #expect(!kettle.isOnBattery && kettle.isOn)
        mac.battery = Battery(percent: 60, isCharging: false)
        mac.say(.wokeUp)
        #expect(kettle.isOnBattery)
        kettle.stop()
        mac.battery = nil
        kettle.start(nil)
        #expect(!kettle.isOnBattery)
    }

    @Test func moreTimeWithoutAGap() async {
        let kettle = kettle()
        kettle.start(30)
        await mac.pass(600)
        kettle.addHalfHour()
        #expect(kettle.end == mac.date + 1200 + 1800 && mac.held.count == 1 && mac.most == 2, "The new one is there before the old one goes")
        await mac.pass(1200)
        #expect(kettle.isOn, "The first end no longer counts")
        await mac.pass(1800)
        #expect(!kettle.isOn)
    }

    @Test func neverMoreThanADay() async {
        let kettle = kettle()
        kettle.start(240)
        for _ in 0..<200 { kettle.addHalfHour() }
        #expect(!kettle.canAdd && kettle.end == mac.date + 86_400)
        await mac.pass(1800)
        #expect(kettle.canAdd)
    }

    @Test func startingAgainReplacesTheTime() async {
        let kettle = kettle()
        kettle.start(240)
        kettle.start(30)
        #expect(kettle.end == mac.date + 1800 && mac.held.count == 1 && mac.watchers == 1)
        await mac.pass(1800)
        #expect(!kettle.isOn)
    }

    @Test func theScreenSwitchWorksAtOnce() {
        let kettle = kettle()
        kettle.keepsScreen = false
        #expect(mac.made == 0)
        kettle.start(30)
        #expect(mac.held.values.map(\.screen) == [false])
        kettle.keepsScreen = true
        #expect(mac.held.values.map(\.screen) == [true])
    }

    @Test func aLockedScreenMayTurnOff() {
        let kettle = kettle()
        kettle.start(30)
        mac.say(.locked)
        #expect(mac.held.values.map(\.screen) == [false] && kettle.isOn && kettle.keepsScreen)
        mac.say(.unlocked)
        #expect(mac.held.values.map(\.screen) == [true])
    }

    @Test func lockedIsForgottenOnceItEnds() async {
        let kettle = kettle()
        kettle.start(30)
        mac.say(.locked)
        await mac.pass(1800)
        kettle.start(30)
        #expect(mac.held.values.map(\.screen) == [true])
    }

    @Test func itStopsAt20Percent() {
        let kettle = kettle()
        kettle.start(60)
        mac.battery = Battery(percent: 21, isCharging: false)
        mac.say(.power)
        #expect(kettle.isOn)
        mac.battery = Battery(percent: 20, isCharging: false)
        mac.say(.power)
        #expect(!kettle.isOn && mac.held.isEmpty && kettle.note == .stoppedByBattery && mac.watchers == 1, "Waits for the charger")
        mac.battery = Battery(percent: 19, isCharging: false)
        mac.say(.power)
        #expect(kettle.note == .stoppedByBattery)
        mac.battery = Battery(percent: 19, isCharging: true)
        mac.say(.power)
        #expect(kettle.note == nil && !kettle.isOn && mac.watchers == 0, "It doesn't start again by itself")
    }

    @Test func itStopsWhenTheChargerIsPulledOutTooLow() {
        let kettle = kettle()
        mac.battery = Battery(percent: 15, isCharging: true)
        kettle.start(60)
        #expect(kettle.isOn && kettle.note == nil)
        mac.battery = Battery(percent: 15, isCharging: false)
        mac.say(.power)
        #expect(!kettle.isOn && kettle.note == .stoppedByBattery)
    }

    @Test func itWontStartTooLow() {
        let kettle = kettle()
        mac.battery = Battery(percent: 20, isCharging: false)
        kettle.start(120)
        #expect(!kettle.isOn && mac.made == 0 && kettle.note == .batteryIsLow)
        mac.battery = Battery(percent: 90, isCharging: false)
        kettle.start(120)
        #expect(kettle.isOn && kettle.note == nil && mac.watchers == 1)
    }

    @Test func aMacWithoutABatteryIsNeverLow() {
        mac.battery = nil
        let kettle = kettle()
        kettle.start(60)
        mac.say(.power)
        #expect(kettle.isOn)
    }

    @Test func itSaysWhenMacOSRefuses() {
        mac.accepts = false
        let kettle = kettle()
        kettle.start(60)
        #expect(!kettle.isOn && kettle.note == .refused && mac.watchers == 0)
        mac.accepts = true
        kettle.start(60)
        #expect(kettle.isOn && kettle.note == nil)
        // The old request must not be trusted if a new one fails.
        mac.accepts = false
        mac.say(.locked)
        #expect(!kettle.isOn && kettle.note == .refused && mac.held.isEmpty && mac.watchers == 0)
    }

    @Test func changingTheClockMovesTheEndButNotTheLength() async {
        let kettle = kettle()
        kettle.start(60)
        await mac.settle()
        mac.date += 36_000
        mac.say(.clock)
        #expect(kettle.end == mac.date + 3600 && kettle.isOn)
        await mac.pass(3600)
        #expect(!kettle.isOn)
    }

    @Test func closingLetsEverythingGo() async {
        weak var gone: Kettle?
        do {
            let kettle = kettle()
            gone = kettle
            kettle.start(60)
            await mac.settle()
            kettle.close()
            #expect(mac.held.isEmpty && mac.watchers == 0 && !kettle.isOn)
        }
        for _ in 0..<50 where gone != nil { await mac.settle() }
        #expect(gone == nil)
    }

    @Test func aWaitThatEndsEarlyGoesOnWaiting() async {
        var waits = 0
        var time = mac.time
        let real = time.sleep
        time.sleep = { waits += 1; if waits > 1 { try await real($0) } }
        let kettle = Kettle(mac: mac.mac, clock: time, choices: SavedChoices(folder: nil))
        kettle.start(30)
        await mac.settle()
        #expect(kettle.isOn && waits == 2)
        await mac.pass(1800)
        #expect(!kettle.isOn && mac.held.isEmpty)
    }

    @Test func aDroppedKettleLetsGo() {
        kettle().start(30)
        #expect(mac.made == 1 && mac.held.isEmpty)
    }

    @Test(arguments: ["more time", "screen", "wake"]) func aLaterRefusalStopsItToo(_ what: String) {
        let kettle = kettle()
        kettle.start(60)
        mac.accepts = false
        switch what {
        case "more time": kettle.addHalfHour()
        case "screen": kettle.keepsScreen = false
        default: mac.say(.wokeUp)
        }
        #expect(!kettle.isOn && kettle.note == .refused && mac.held.isEmpty && mac.watchers == 0)
    }

    @Test func wakingWithALowBatteryStopsIt() {
        let kettle = kettle()
        kettle.start(60)
        mac.battery = Battery(percent: 12, isCharging: false)
        mac.say(.wokeUp)
        #expect(!kettle.isOn && kettle.note == .stoppedByBattery && mac.held.isEmpty)
    }

    @Test func theScreenSwitchWaitsForTheLock() {
        let kettle = kettle()
        kettle.start(60)
        mac.say(.locked)
        kettle.keepsScreen = false
        kettle.keepsScreen = true
        #expect(mac.held.values.map(\.screen) == [false])
        mac.say(.unlocked)
        #expect(mac.held.values.map(\.screen) == [true])
    }

    @Test func words() async {
        var words = KettleWords(date: mac.date)
        words.calendar = Calendar(identifier: .gregorian)
        words.calendar.timeZone = .gmt
        words.locale = Locale(identifier: "en_AU")
        let midnight = words.calendar.startOfDay(for: mac.date)
        words.date = midnight + 13 * 3600
        // macOS puts a narrow space before “pm”.
        func plain(_ text: String) -> String { text.replacing("\u{202F}", with: " ") }
        #expect(plain(words.until(midnight + 15.5 * 3600)) == "Awake until 3:30 pm")
        #expect(plain(words.until(midnight + 25 * 3600)) == "Awake until 1:00 am tomorrow")
        #expect(plain(words.until(midnight + 25 * 3600, inRow: true)) == "Until 1:00 am tomorrow" && plain(words.until(midnight + 15.5 * 3600, inRow: true)) == "Awake until 3:30 pm")
        #expect(KettleWords.length(30) == "30 min" && KettleWords.length(120) == "2 h")
        #expect(KettleWords.left(7180) == "1:59:40" && KettleWords.left(59.2) == "1:00" && KettleWords.left(0) == "0:00" && KettleWords.left(3600) == "1:00:00")
    }

    // MARK: The tool

    private func rowTool() -> KettleTool {
        KettleTool(host: ToolHost(folder: FileManager.default.temporaryDirectory.appending(path: "kettle-\(UUID().uuidString)"), isPretend: true), mac: mac.mac, clock: mac.time)
    }

    @Test func oneClickOnOneClickOff() async throws {
        let tool = rowTool()
        mac.battery = Battery(percent: 80, isCharging: true)
        try await tool.start()
        #expect(tool.status == "Keep the Mac awake" && tool.extra?.isOn == false && tool.menuBarSign == nil)
        tool.extra?.action()
        #expect(tool.status == "Awake until you turn it off" && tool.extra?.isOn == true && tool.menuBarSign?.spoken == tool.status)
        // The limit is said as soon as it can end it.
        mac.battery = Battery(percent: 80, isCharging: false)
        mac.say(.power)
        #expect(tool.status == "Awake until 20% battery" && tool.menuBarSign != nil)
        tool.extra?.action()
        #expect(tool.extra?.isOn == false && mac.held.isEmpty && tool.menuBarSign == nil)
        await tool.stop()
    }

    @Test func theRowHearsOfTheCharger() async throws {
        let tool = rowTool()
        try await tool.start()
        tool.extra?.action()
        nonisolated(unsafe) var told = false
        withObservationTracking { _ = tool.status } onChange: { told = true }
        mac.battery = Battery(percent: 80, isCharging: true)
        mac.say(.power)
        #expect(told && tool.status == "Awake until you turn it off")
        await tool.stop()
    }

    @Test func theRowNeverUsesATimeChosenBefore() async throws {
        let tool = rowTool()
        try await tool.start()
        tool.kettle?.start(30)
        #expect(tool.extra?.isOn == true && tool.status.contains("ntil "))
        tool.extra?.action()
        #expect(tool.extra?.isOn == false && mac.held.isEmpty)
        tool.extra?.action()
        #expect(tool.kettle?.isOn == true && tool.kettle?.end == nil)
        await tool.stop()
    }

    @Test func theRow() async throws {
        let tool = KettleTool(host: ToolHost(folder: FileManager.default.temporaryDirectory.appending(path: "kettle-\(UUID().uuidString)"), isPretend: true), mac: mac.mac, clock: mac.time)
        #expect(tool.status == "Off" && tool.extra == nil && tool.controls == nil)
        try await tool.start()
        #expect(tool.status == "Keep the Mac awake" && tool.extra?.isOn == false && tool.menuBarSign == nil && tool.controls != nil)
        tool.kettle?.start(60)
        #expect(tool.status.contains("ntil ") && tool.extra?.isOn == true)
        #expect(tool.menuBarSign?.spoken.hasPrefix("Awake until ") == true && tool.warning == nil)
        mac.battery = Battery(percent: 20, isCharging: false)
        mac.say(.power)
        #expect(tool.status == "Stopped, battery at 20%" && tool.extra?.isOn == false && tool.menuBarSign == nil)
        tool.extra?.action()
        #expect(tool.status == "Battery low, plug in first")
        await tool.stop()
        #expect(mac.held.isEmpty && mac.watchers == 0 && tool.status == "Off")
        try await tool.start()
        #expect(tool.status == "Keep the Mac awake")
        await tool.stop()
    }

    @Test func mantelDevOnlyPretends() async throws {
        let tool = KettleTool(host: ToolHost(folder: FileManager.default.temporaryDirectory.appending(path: "kettle-\(UUID().uuidString)"), isPretend: true))
        try await tool.start()
        tool.extra?.action()
        #expect(tool.kettle?.isOn == true && !Mac.requests(of: getpid()).contains { $0.limit > 100 })
        await tool.stop()
    }

    @Test func theRowStopsForGoodWhenTheToolIsSwitchedOff() async throws {
        let tool = KettleTool(host: ToolHost(folder: FileManager.default.temporaryDirectory.appending(path: "kettle-\(UUID().uuidString)"), isPretend: true), mac: mac.mac, clock: mac.time)
        try await tool.start()
        tool.extra?.action()
        await tool.stop()
        try await tool.start()
        #expect(mac.held.isEmpty && tool.extra?.isOn == false)
        await tool.stop()
    }
}

/// The real macOS, for a moment, and let go again. Holding a request needs no permission and changes no setting.
@Suite(.serialized) struct RealMacTests {
    private func mine() -> [(type: String, limit: Double)] { Mac.requests(of: getpid()) }

    @Test func aRequestIsMadeAndLetGo() throws {
        let drop = try #require(Mac.real.hold(false, 60))
        #expect(mine().map(\.type) == ["PreventUserIdleSystemSleep"] && mine().first?.limit == 60)
        let screen = try #require(Mac.real.hold(true, 60))
        #expect(mine().map(\.type).sorted() == ["PreventUserIdleDisplaySleep", "PreventUserIdleSystemSleep", "PreventUserIdleSystemSleep"])
        drop()
        #expect(mine().map(\.type).sorted() == ["PreventUserIdleDisplaySleep", "PreventUserIdleSystemSleep"], "A screen turned off by hand must not let the Mac sleep")
        screen()
        #expect(mine().isEmpty)
        let endless = try #require(Mac.real.hold(false, nil))
        #expect(mine().map(\.limit) == [0], "No limit")
        endless()
        #expect(mine().isEmpty)
        // Letting go twice must not let go of somebody else's.
        drop()
    }

    /// The lock isn't tried here, as pretending it would reach other apps too.
    @Test func watchingCanBeStopped() async {
        var heard: [MacChange] = []
        let stop = Mac.real.watch { heard.append($0) }
        func wake() { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil) }
        func clock() async {
            NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
            for _ in 0..<20 { await Task.yield() }
        }
        wake()
        #expect(heard == [.wokeUp])
        await clock()
        #expect(heard == [.wokeUp, .clock])
        stop()
        stop()
        wake()
        await clock()
        #expect(heard == [.wokeUp, .clock])
        if let battery = Mac.real.battery() { #expect((0...100).contains(battery.percent)) }
        _ = Mac.real.sleepIsOff()
    }
}
