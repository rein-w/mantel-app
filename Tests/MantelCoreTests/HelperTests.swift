import Foundation
import Testing
@testable import MantelCore

@Suite struct HelperTests {
    private func shell(_ script: String) -> Helper { Helper(program: URL(filePath: "/bin/sh"), arguments: ["-c", script]) }
    private func wait(_ limit: Duration = .seconds(4), for done: () -> Bool) async {
        let end = ContinuousClock.now + limit
        while !done(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(10)) }
    }
    private func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

    @Test func linesGoBothWays() async throws {
        let helper = shell("while read l; do echo \"got $l\"; done")
        var lines: [String] = []
        helper.onLine = { lines.append($0) }
        try helper.start()
        helper.send("one"); helper.send("zwölf ⌘")
        await wait { lines.count == 2 }
        #expect(lines == ["got one", "got zwölf ⌘"])
        await helper.stop()
        #expect(!helper.isRunning)
    }

    // The stand-ins end by themselves too, as one left behind by a crashed test keeps `swift test` waiting for ever.

    @Test func aStubbornHelperIsForcedToStop() async throws {
        let helper = shell("trap '' TERM; exec 0<&-; for i in $(seq 200); do sleep 0.1; done")
        try helper.start()
        let pid = try #require(helper.processID)
        await helper.stop(within: .milliseconds(200))
        #expect(!isAlive(pid))
    }

    @Test func anUnexpectedExitIsReportedOnce() async throws {
        let helper = shell("exit 7")
        var exits: [Int32] = []
        helper.onExit = { exits.append($0) }
        try helper.start()
        await wait { !exits.isEmpty }
        helper.send("anyone there?")
        await helper.stop()
        #expect(exits == [7])
    }

    @Test func stoppingIsNotReportedAsAFailure() async throws {
        let helper = shell("cat >/dev/null")
        var exits = 0
        helper.onExit = { _ in exits += 1 }
        try helper.start()
        await helper.stop()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(exits == 0)
        try helper.start()
        #expect(helper.isRunning, "It can be started again")
        await helper.stop()
    }

    @Test func aMissingProgramIsAnError() {
        #expect(throws: (any Error).self) { try Helper(program: URL(filePath: "/nowhere/tool")).start() }
    }

    @Test func aWatchedProgramClosesWithItsInput() async throws {
        let helper = Helper.watched(program: URL(filePath: "/bin/sh"), arguments: ["-c", "echo $$; exec sleep 60"], environment: [:])
        var child: pid_t?
        helper.onLine = { child = pid_t($0) }
        try helper.start()
        await wait { child != nil }
        let pid = try #require(child)
        #expect(isAlive(pid))
        await helper.stop()
        await wait { !isAlive(pid) }
        #expect(!isAlive(pid))
    }

    @Test func aWatchedProgramReportsItsOwnEnd() async throws {
        let helper = Helper.watched(program: URL(filePath: "/bin/sh"), arguments: ["-c", "exit 5"], environment: [:])
        var exits: [Int32] = []
        helper.onExit = { exits.append($0) }
        try helper.start()
        await wait { !exits.isEmpty }
        #expect(exits == [5])
        await helper.stop()
    }

    @Test func aHelperMayComeBackAFewTimes() {
        let start = ContinuousClock.now
        func answers(_ minutes: [Double]) -> [Bool] { var returns = Returns(); return minutes.map { returns.mayReturn(at: start + .seconds($0 * 60)) } }
        #expect(answers([0, 0.5]) == [true, false], "It keeps closing")
        #expect(answers([0, 1.1, 2.2, 3.3, 4.4]) == [true, true, true, false, false])
        #expect(answers([0, 60, 120, 180, 240]) == [true, true, true, true, true], "Now and then is fine")
    }

    @Test func aWatchedProgramGetsTimeToSave() async throws {
        let file = temporaryFolder().appending(path: "saved")
        let helper = Helper.watched(program: URL(filePath: "/bin/sh"), arguments: ["-c", "trap 'sleep 3.5; echo > \"\(file.path)\"; exit' TERM; echo ready; for i in $(seq 200); do sleep 0.1; done"], environment: [:])
        var isReady = false
        helper.onLine = { _ in isReady = true }
        try helper.start()
        await wait { isReady }
        // Mantel doesn't stay for it. The program carries on.
        await helper.stop(within: .milliseconds(200))
        await wait(.seconds(6)) { FileManager.default.fileExists(atPath: file.path) }
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aWatchedProgramThatWontCloseIsForced() async throws {
        let helper = Helper.watched(program: URL(filePath: "/bin/sh"), arguments: ["-c", "trap '' TERM; echo $$; for i in $(seq 100); do sleep 0.2; done"], environment: [:], patience: 1)
        var child: pid_t?
        helper.onLine = { child = pid_t($0) }
        try helper.start()
        await wait { child != nil }
        let pid = try #require(child)
        await helper.stop()
        await wait { !isAlive(pid) }
        #expect(!isAlive(pid))
    }
}
