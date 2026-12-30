import FamilyKit
import Foundation
import Testing
@testable import MantelCore

/// Holds a tool in the middle of starting, for as long as a test wants.
final class Gate {
    private(set) var isReached = false
    private var isOpen = false
    func wait() async { isReached = true; while !isOpen { await Task.yield() } }
    func reached() async { while !isReached { await Task.yield() } }
    func open() { isOpen = true }
}

final class FakeTool: Tool {
    let id: ToolID
    var status = "Ready", onFailure: (String) -> Void = { _ in }
    var log: Log, problem: String?, gate: Gate?
    /// False while it holds something it can't save.
    var canSave = true
    final class Log { var starts = 0, stops = 0, last: FakeTool?, events: [String] = [] }
    init(_ id: ToolID, log: Log, problem: String? = nil, gate: Gate? = nil) { self.id = id; self.log = log; self.problem = problem; self.gate = gate }
    func start() async throws {
        log.starts += 1
        log.events.append("start \(id.rawValue)")
        await gate?.wait()
        if isSlowToStart { try await Task.sleep(for: .seconds(20)) }
        if let problem { throw ToolProblem(problem) }
    }
    func save() -> Bool { log.events.append("save \(id.rawValue)"); return canSave }
    func turnedOff() { log.events.append("off \(id.rawValue)") }
    func stop() async {
        log.stops += 1
        log.events.append("stop \(id.rawValue)")
        if isSlowToStop { try? await Task.sleep(for: .milliseconds(200)) }
        log.events.append("stopped \(id.rawValue)")
    }
    var isSlowToStop = false, isSlowToStart = false
}

func temporaryFolder() -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "mantel-\(UUID().uuidString)", directoryHint: .isDirectory)
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

final class Rig {
    let folder: URL, settings: SettingsFile, log = FakeTool.Log()
    var problem: String?, gate: Gate?, granted = true, appOpen = false
    weak var made: FakeTool?
    var prepare: (FakeTool) -> Void = { _ in }
    private(set) var board: Switchboard!
    init(folder: URL = temporaryFolder(), grace: Duration = .zero, retryPause: Duration = .seconds(60)) {
        self.folder = folder
        settings = SettingsFile(folder: folder)
        board = Switchboard(settings: settings, crashes: CrashGuard(folder: folder), grace: grace, retryPause: retryPause,
                            make: { [unowned self] in let tool = FakeTool($0, log: log, problem: problem, gate: gate); made = tool; prepare(tool); return tool },
                            isSeparateAppOpen: { [unowned self] _ in appOpen }, isGranted: { [unowned self] _ in granted })
    }
}

@Suite struct SwitchboardTests {
    /// Hourglass's simple timer goes on after an update, but not after Hourglass was switched off.
    @Test func aToolKnowsWhetherItWasSwitchedOffOrMantelCloses() async {
        let rig = Rig()
        await rig.board.turnOn(.hourglass)
        await rig.board.turnOff(.hourglass)
        #expect(rig.log.events.contains("off hourglass"))
        rig.log.events = []
        await rig.board.turnOn(.hourglass)
        await rig.board.stopAll()
        #expect(rig.log.events.contains("stop hourglass") && !rig.log.events.contains("off hourglass"))
    }

    @Test func turningOnStartsOnce() async {
        let rig = Rig()
        await rig.board.turnOn(.lantern)
        await rig.board.turnOn(.lantern)
        await rig.board.recheck()
        #expect(rig.log.starts == 1 && rig.board.state(.lantern) == .on && rig.board.tool(.lantern) != nil)
        #expect(rig.board.state(.abacus) == .off)
    }

    @Test func turningOffStopsAndLetsGo() async {
        let rig = Rig()
        await rig.board.turnOn(.lantern)
        #expect(rig.made != nil)
        await rig.board.turnOff(.lantern)
        #expect(rig.log.stops == 1 && rig.board.state(.lantern) == .off && rig.made == nil)
    }

    @Test func offWhileStartingEndsOff() async {
        let rig = Rig()
        let gate = Gate()
        rig.gate = gate
        async let on: Void = rig.board.turnOn(.lantern)
        await gate.reached()
        #expect(rig.board.state(.lantern) == .starting)
        async let off: Void = rig.board.turnOff(.lantern)
        while rig.board.isWanted(.lantern) { await Task.yield() }
        gate.open()
        _ = await (on, off)
        #expect(rig.log.starts == 1 && rig.log.stops == 1 && rig.board.state(.lantern) == .off && rig.board.tool(.lantern) == nil)
    }

    @Test func offAndOnAgainWhileStartingStaysOn() async {
        let rig = Rig()
        let gate = Gate()
        rig.gate = gate
        async let on: Void = rig.board.turnOn(.lantern)
        await gate.reached()
        async let off: Void = rig.board.turnOff(.lantern)
        while rig.board.isWanted(.lantern) { await Task.yield() }
        async let again: Void = rig.board.turnOn(.lantern)
        while !rig.board.isWanted(.lantern) { await Task.yield() }
        gate.open()
        _ = await (on, off, again)
        #expect(rig.board.state(.lantern) == .on && rig.log.starts - rig.log.stops == 1)
    }

    @Test func needsPermissionThenStartsWhenGranted() async {
        let rig = Rig()
        rig.granted = false
        await rig.board.turnOn(.oblong)
        #expect(rig.board.state(.oblong) == .needs(.accessibility) && rig.log.starts == 0)
        rig.granted = true
        await rig.board.recheck()
        #expect(rig.board.state(.oblong) == .on)
        rig.granted = false
        await rig.board.recheck()
        #expect(rig.board.state(.oblong) == .needs(.accessibility) && rig.log.stops == 1)
        await rig.board.turnOn(.lantern)
        #expect(rig.board.state(.lantern) == .on, "Lantern needs nothing")
    }

    @Test func separateAppBlocksPausesAndResumes() async {
        let rig = Rig()
        rig.appOpen = true
        await rig.board.turnOn(.abacus)
        #expect(rig.board.state(.abacus) == .separateAppOpen && rig.log.starts == 0)
        rig.appOpen = false
        await rig.board.recheck()
        #expect(rig.board.state(.abacus) == .on)
        rig.appOpen = true
        await rig.board.recheck()
        #expect(rig.board.state(.abacus) == .separateAppOpen && rig.log.stops == 1)
        rig.appOpen = false
        await rig.board.recheck()
        #expect(rig.board.state(.abacus) == .on && rig.log.starts == 2)
    }

    @Test func aFailureShowsAndTryAgainWorks() async {
        let rig = Rig()
        rig.problem = "No luck."
        await rig.board.turnOn(.satchel)
        #expect(rig.board.state(.satchel) == .failed("No luck.") && rig.log.stops == 1)
        await rig.board.recheck()
        #expect(rig.log.starts == 1, "It isn’t tried again by itself")
        rig.problem = nil
        await rig.board.turnOn(.satchel)
        #expect(rig.board.state(.satchel) == .on)
    }

    @Test func aToolThatDiesLaterIsReported() async {
        let rig = Rig()
        await rig.board.turnOn(.satchel)
        rig.made?.onFailure("It closed.")
        await rig.board.recheck()
        #expect(rig.board.state(.satchel) == .failed("It closed.") && rig.board.tool(.satchel) == nil && rig.log.starts == 1)
    }

    @Test func choicesSurviveARestart() async {
        let first = Rig()
        await first.board.turnOn(.hourglass)
        await first.board.stopAll()
        #expect(first.board.tool(.hourglass) == nil)
        let second = Rig(folder: first.folder)
        await second.board.recheck()
        #expect(second.board.state(.hourglass) == .on && second.board.state(.lantern) == .off)
    }

    @Test func twoCrashesWhileStartingKeepItOff() async {
        let folder = temporaryFolder()
        for crash in 1...2 {
            let rig = Rig(folder: folder, grace: .seconds(60))
            // Never reaching `finished` is what a crash looks like.
            await crash == 1 ? rig.board.turnOn(.lantern) : rig.board.recheck()
            #expect(rig.log.starts == 1, "One crash isn’t enough")
        }
        let third = Rig(folder: folder)
        await third.board.recheck()
        #expect(third.log.starts == 0)
        guard case .failed = third.board.state(.lantern) else { Issue.record("should have failed"); return }
        await third.board.turnOn(.lantern)
        #expect(third.board.state(.lantern) == .on)
    }

    @Test func quittingWhileStartingIsNoCrash() async {
        let folder = temporaryFolder()
        for _ in 1...3 {
            let rig = Rig(folder: folder, grace: .seconds(60))
            await rig.board.turnOn(.lantern)
            await rig.board.stopAll()
        }
        #expect(CrashGuard(folder: folder).suspects.isEmpty)
    }

    @Test func quittingSavesFirstThenStopsTogether() async {
        let rig = Rig()
        rig.prepare = { $0.isSlowToStop = true }
        for id in [ToolID.hourglass, .satchel, .abacus] { await rig.board.turnOn(id) }
        rig.log.events = []
        await rig.board.stopAll()
        #expect(rig.log.events.prefix(3) == ["save hourglass", "save satchel", "save abacus"])
        #expect(rig.log.events.dropFirst(3).prefix(3).allSatisfy { $0.hasPrefix("stop ") }, "No tool waits for a slow one")
        #expect(rig.log.stops == 3 && ToolID.allCases.allSatisfy { rig.board.tool($0) == nil })
        await rig.board.recheck()
        #expect(rig.log.starts == 3, "Nothing starts again while quitting")
    }

    @Test func aToolWithUnsavedWorkIsNotPausedForTheSeparateApp() async {
        let rig = Rig()
        rig.prepare = { $0.canSave = false }
        await rig.board.turnOn(.abacus)
        rig.appOpen = true
        await rig.board.recheck()
        #expect(rig.board.state(.abacus) == .on && rig.log.stops == 0)
        rig.made?.canSave = true
        await rig.board.recheck()
        #expect(rig.board.state(.abacus) == .separateAppOpen && rig.log.stops == 1)
    }

    @Test func aSlowToolHoldsNobodyUp() async {
        let rig = Rig(), gate = Gate()
        rig.settings.current.enabled = [.lantern, .satchel, .abacus]
        rig.prepare = { if $0.id == .satchel { $0.gate = gate } }
        async let start: Void = rig.board.recheck()
        await gate.reached()
        for _ in 0..<200 where rig.board.state(.abacus) != .on { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(rig.board.state(.abacus) == .on && rig.board.state(.lantern) == .on && rig.board.state(.satchel) == .starting)
        gate.open()
        await start
        #expect(rig.log.events == ["start lantern", "start satchel", "start abacus"])
    }

    @Test func quittingOrTurningOffDoesNotWaitForASlowStart() async {
        for quits in [true, false] {
            let rig = Rig()
            rig.prepare = { $0.isSlowToStart = true }
            let on = Task { await rig.board.turnOn(.satchel) }
            await eventually { rig.log.starts == 1 }
            let began = ContinuousClock.now
            if quits { await rig.board.stopAll() } else { await rig.board.turnOff(.satchel) }
            await on.value
            #expect(ContinuousClock.now - began < .seconds(5) && rig.board.state(.satchel) == .off && rig.board.tool(.satchel) == nil)
            #expect(rig.log.starts == 1 && rig.log.stops == 1)
        }
    }

    @Test func turningOnAgainDuringASlowStartStartsAfresh() async {
        let rig = Rig()
        rig.prepare = { $0.isSlowToStart = rig.log.starts == 0 }
        let on = Task { await rig.board.turnOn(.satchel) }
        await eventually { rig.log.starts == 1 }
        let off = Task { await rig.board.turnOff(.satchel) }
        while rig.settings.current.enabled.contains(.satchel) { await Task.yield() }
        await rig.board.turnOn(.satchel)
        await on.value; await off.value
        #expect(rig.board.state(.satchel) == .on && rig.log.starts == 2)
    }

    @Test func oneCrashIsBlamedOnOneTool() async {
        let folder = temporaryFolder()
        let first = Rig(folder: folder, grace: .seconds(60))
        first.settings.current.enabled = [.lantern, .satchel, .abacus]
        await first.board.recheck()
        #expect(first.log.starts == 3)
        // What the file says at the moment of the crash is all that the next launch knows.
        let atCrash = try! Data(contentsOf: folder.appending(path: "starting.json"))
        first.settings.current.enabled = []
        await first.board.stopAll()
        try! atCrash.write(to: folder.appending(path: "starting.json"))
        #expect(CrashGuard(folder: folder).suspects.isEmpty, "Any of the three could have done it")

        // Next time they start one at a time, so only the culprit is starting when it happens again.
        try! atCrash.write(to: folder.appending(path: "starting.json"))
        let second = Rig(folder: folder, grace: .milliseconds(40))
        second.settings.current.enabled = [.lantern, .satchel, .abacus]
        var crash: Data?, together = 0
        second.prepare = { tool in
            if tool.id == .satchel { Task { try? await Task.sleep(for: .milliseconds(5)); crash = try? Data(contentsOf: folder.appending(path: "starting.json")) } }
            let starting = (try? JSONSerialization.jsonObject(with: Data(contentsOf: folder.appending(path: "starting.json"))) as? [String: Any])?["starting"] as? [Any]
            together = max(together, starting?.count ?? 0)
        }
        await second.board.recheck()
        #expect(together == 1 && second.log.starts == 3)
        second.settings.current.enabled = []
        await second.board.stopAll()
        try! crash!.write(to: folder.appending(path: "starting.json"))
        let third = CrashGuard(folder: folder)
        #expect(third.suspects == [.satchel], "It was starting in both crashes, and alone in the last")
    }

    @Test func aFailedStartIsTriedAgainAFewTimes() async {
        let rig = Rig(retryPause: .milliseconds(20))
        rig.problem = "No luck."
        await rig.board.turnOn(.satchel)
        await eventually { rig.log.starts == 4 }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(rig.log.starts == 4 && rig.board.state(.satchel) == .failed("No luck."), "Three more times, then it waits")
        await rig.board.wokeUp()
        #expect(rig.log.starts == 5, "Waking the Mac tries at once")
        rig.problem = nil
        await eventually { rig.board.state(.satchel) == .on }
        #expect(rig.board.state(.satchel) == .on)
    }

    @Test func onlyAToolThatWorkedForAWhileGetsItsTriesBack() async {
        let rig = Rig(retryPause: .milliseconds(20))
        // Fails after starting, again and again.
        rig.prepare = { tool in Task { [weak tool] in try? await Task.sleep(for: .milliseconds(5)); tool?.onFailure("It closed.") } }
        await rig.board.turnOn(.satchel)
        await eventually { rig.log.starts == 4 }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(rig.log.starts == 4 && rig.board.state(.satchel) == .failed("It closed."))
        rig.prepare = { _ in }
        await rig.board.turnOn(.satchel)
        for starts in 6...10 {
            try? await Task.sleep(for: .milliseconds(250))
            rig.made?.onFailure("It closed.")
            await eventually { rig.log.starts == starts && rig.board.state(.satchel) == .on }
            #expect(rig.log.starts == starts && rig.board.state(.satchel) == .on, "Now and then is fine")
        }
    }

    @Test func turningOffEndsTheRetries() async {
        let rig = Rig(retryPause: .milliseconds(20))
        rig.problem = "No luck."
        await rig.board.turnOn(.satchel)
        await rig.board.turnOff(.satchel)
        await rig.board.wokeUp()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(rig.log.starts == 1 && rig.board.state(.satchel) == .off)
    }

    @Test func aToolKeptOffAfterCrashesIsNotTriedByItself() async throws {
        let folder = temporaryFolder()
        try Data(#"{"starting":["lantern"],"crashes":{"lantern":1}}"#.utf8).write(to: folder.appending(path: "starting.json"))
        let rig = Rig(folder: folder, retryPause: .milliseconds(10))
        rig.settings.current.enabled = [.lantern]
        await rig.board.recheck()
        await rig.board.wokeUp()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(rig.log.starts == 0)
    }

    @Test func aDamagedSettingsFileIsKeptAside() throws {
        let folder = temporaryFolder(), file = folder.appending(path: "mantel.json")
        try Data("{ not json".utf8).write(to: file)
        let settings = SettingsFile(folder: folder)
        #expect(settings.current == MantelSettings())
        settings.current.hasSeenWelcome = true
        #expect(SettingsFile(folder: folder).current.hasSeenWelcome)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix("mantel.unreadable") })
    }

    @Test func oneOddValueDoesNotLoseTheRest() throws {
        let folder = temporaryFolder()
        try Data(#"{"enabled":["lantern","teapot"],"hasSeenWelcome":"yes","showsMenuBarIcon":false}"#.utf8).write(to: folder.appending(path: "mantel.json"))
        let settings = SettingsFile(folder: folder).current
        #expect(settings.enabled == [.lantern] && !settings.hasSeenWelcome && !settings.showsMenuBarIcon)
        #expect(settings.panelShortcut?.label == "⌃⌥⌘Space")
    }

    @Test func everyToolHasItsOwnLetter() { #expect(Set(ToolID.allCases.map(\.letter)) == Set("hlokgsat")) }
}
