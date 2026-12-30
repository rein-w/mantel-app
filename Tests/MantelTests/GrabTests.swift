import AppKit
import FamilyKit
import MantelCore
import Testing
@testable import Mantel

extension RealTools {
/// A stand-in for the Grab program that writes down what it hears and says what it is told to.
@Suite(.serialized) struct GrabToolTests {
    private let base = FileManager.default.temporaryDirectory.appending(path: "mantel-grab-\(UUID().uuidString)")
    private let registrar = CountingRegistrar()

    init() { ShortcutHub.shared = ShortcutHub(registrar: registrar) }

    private func program(_ says: String = "") throws -> URL {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let file = base.appending(path: "grab.sh")
        try "#!/bin/sh\necho start >> \"$GRAB_FOLDER/heard\"\n\(says)\nwhile read -r line; do echo \"$line\" >> \"$GRAB_FOLDER/heard\"; done\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file
    }
    private func host(_ leave: @escaping () async -> Void = {}) -> ToolHost { ToolHost(folder: base, isPretend: true, leavePanel: leave) }
    private func heard() -> [String] { ((try? String(contentsOf: base.appending(path: "heard"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
    private func wait(_ done: () -> Bool) async throws { for _ in 0..<150 where !done() { try await Task.sleep(for: .milliseconds(20)) } }

    @Test func capturesFromTheRowAndTheShortcut() async throws {
        let tool = GrabTool(program: try program("echo 'status Copy text'"), host: host())
        try await tool.start()
        #expect(tool.shortcut == GrabTool.standard && registrar.held.values.contains(GrabTool.standard))
        tool.open()
        try await wait { heard().contains("capture") }
        registrar.press(GrabTool.standard)
        try await wait { heard().filter { $0 == "capture" }.count == 2 }
        #expect(heard().prefix(2).map { $0.prefix(7) } == ["start", "options"] && heard().filter { $0 == "capture" }.count == 2)
        #expect(tool.status == "Copy text")
        await tool.stop()
        #expect(registrar.held.isEmpty && tool.status == GrabTool.idle)
    }

    @Test func aNewShortcutReplacesTheOldOneAndIsKept() async throws {
        let new = ShortcutKeys(keyCode: 17, modifierFlags: NSEvent.ModifierFlags([.control, .option]).rawValue)
        let first = GrabTool(program: try program(), host: host())
        try await first.start()
        first.choose(new)
        #expect(Array(registrar.held.values) == [new])
        registrar.press(new)
        try await wait { heard().contains("capture") }
        #expect(heard().contains("capture"))
        await first.stop()
        let second = GrabTool(program: try program(), host: host())
        try await second.start()
        #expect(second.shortcut == new && Array(registrar.held.values) == [new])
        await second.stop()
    }

    @Test func choicesAreSentAndKept() async throws {
        let first = GrabTool(program: try program(), host: host())
        try await first.start()
        first.choose(GrabTool.Choices(keepLineBreaks: false, codeMode: true, playSound: true))
        first.choose(nil as ShortcutKeys?)
        try await wait { heard().contains { $0.contains(#""codeMode":true"#) } }
        #expect(heard().contains { $0.hasPrefix("options ") && $0.contains(#""codeMode":true"#) && $0.contains(#""keepLineBreaks":false"#) })
        #expect(registrar.held.isEmpty)
        await first.stop()
        let second = GrabTool(program: try program(), host: host())
        try await second.start()
        #expect(second.choices == GrabTool.Choices(keepLineBreaks: false, codeMode: true, playSound: true) && second.shortcut == nil)
        await second.stop()
    }

    @Test func aStuckGrabGetsOneFreshStart() async throws {
        var failure: String?
        let tool = GrabTool(program: try program("echo stuck"), host: host())
        tool.onFailure = { failure = $0 }
        try await tool.start()
        try await wait { heard().filter { $0 == "start" }.count == 2 }
        // The second one says it is stuck too, and is left alone.
        try await Task.sleep(for: .milliseconds(300))
        #expect(heard().filter { $0 == "start" }.count == 2 && failure == nil)
        await tool.stop()
    }

    @Test func switchingOffDuringAFreshStartStaysOff() async throws {
        let tool = GrabTool(program: try program("echo stuck"), host: host())
        try await tool.start()
        try await Task.sleep(for: .milliseconds(30))
        await tool.stop()
        try await Task.sleep(for: .milliseconds(400))
        #expect(!tool.isRunning)
    }

    @Test func aCrashIsFollowedByOneFreshStart() async throws {
        var failure: String?
        // Ends the first time only.
        let tool = GrabTool(program: try program("[ -e \"$GRAB_FOLDER/once\" ] || { touch \"$GRAB_FOLDER/once\"; exit 3; }"), host: host())
        tool.onFailure = { failure = $0 }
        try await tool.start()
        try await wait { heard().filter { $0 == "start" }.count == 2 && tool.isRunning }
        try await wait { heard().contains { $0.hasPrefix("options") } }
        #expect(failure == nil && tool.isRunning && heard().last?.hasPrefix("options") == true, "With the same choices")
        await tool.stop()
    }

    @Test func aGrabThatKeepsClosingIsReported() async throws {
        var failure: String?
        let tool = GrabTool(program: try program("exit 3"), host: host(), returns: Returns(apart: .zero))
        tool.onFailure = { failure = $0 }
        try await tool.start()
        try await wait { failure != nil }
        #expect(failure == "Grab closed unexpectedly." && heard().filter { $0 == "start" }.count == 4)
        await tool.stop()
    }

    @Test func aCrashIsReportedAndAMissingProgramSaysSo() async throws {
        var failure: String?
        let tool = GrabTool(program: try program("exit 3"), host: host())
        tool.onFailure = { failure = $0 }
        try await tool.start()
        try await wait { failure != nil }
        #expect(failure == "Grab closed unexpectedly.")
        await tool.stop()
        await #expect(throws: ToolProblem("Grab isn’t in this copy of Mantel.")) { try await GrabTool(program: base.appending(path: "none"), host: host()).start() }
    }

    @Test func oldShortcutsAreUnderstood() {
        #expect(GrabTool.shortcut(from: nil) == GrabTool.standard)
        #expect(GrabTool.shortcut(from: []) == nil)
        #expect(GrabTool.shortcut(from: [19, 256 + 512]) == GrabTool.standard)
        #expect(GrabTool.shortcut(from: [19, 512]) == GrabTool.standard, "Shift alone would swallow typing")
        #expect(GrabTool.shortcut(from: ["x"]) == GrabTool.standard)
    }

    /// The real program, from the Dev build. Without permission it says so instead of showing anything.
    nonisolated static let real = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../build/Mantel Dev.app/Contents/Helpers/Grab.app/Contents/MacOS/Grab").standardizedFileURL
    @Test(.enabled(if: FileManager.default.fileExists(atPath: real.path))) func theRealProgramStartsAndEnds() async throws {
        let tool = GrabTool(program: Self.real, host: host())
        try await tool.start()
        try await wait { tool.status != GrabTool.idle }
        #expect(tool.status != GrabTool.idle && tool.isRunning)
        let began = ContinuousClock.now
        await tool.stop()
        #expect(!tool.isRunning && ContinuousClock.now - began < .seconds(2.5))
    }
}
}
