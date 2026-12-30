import Foundation
import MantelCore
import Testing
@testable import Mantel

/// A stand-in for Satchel that writes down what it is asked. It stops answering before it has saved, as the real one does.
/// It has its own name and folder, so these can run while Mantel is in use. In C, because macOS hides a shell's environment.
private nonisolated enum PretendSatchel {
    static let source = """
    #include <signal.h>
    #include <stdio.h>
    #include <stdlib.h>
    #include <string.h>
    #include <unistd.h>
    static volatile int asked = 0;
    static void term(int s) { asked = 1; }
    static void note(const char *what) {
        const char *wait = getenv("COPYQ_WAIT_FOR_SERVER_MS"); FILE *f = fopen("log", "a");
        fprintf(f, "%s%s%s\\n", what, wait ? " wait=" : "", wait ? wait : ""); fclose(f);
    }
    int main(int count, char **words) {
        alarm(60);
        if (count == 2 || count > 3 && !strcmp(words[3], "wait")) for (;;) pause();
        chdir(getenv("COPYQ_SETTINGS_PATH"));
        if (count > 3) {
            note(words[3]);
            if (access("up", F_OK)) return 1;
            if (!strcmp(words[3], "exit")) unlink("up"); else puts("1");
            return 0;
        }
        signal(SIGTERM, term);
        note("started"); fclose(fopen("up", "w"));
        while (!asked && !access("up", F_OK)) usleep(10000);
        unlink("up");
        int slow = 0; FILE *f = fopen("slow", "r"); if (f) { fscanf(f, "%d", &slow); fclose(f); }
        for (int i = 0; i < slow; i++) usleep(1000);
        note("saved");
        return 0;
    }
    """
    static let program: String = {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ps-\(UUID().uuidString.prefix(8))")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let code = folder.appending(path: "a.c"), out = folder.appending(path: "pretend")
        try! source.write(to: code, atomically: true, encoding: .utf8)
        let make = Process()
        make.executableURL = URL(filePath: "/usr/bin/clang"); make.arguments = ["-w", "-o", out.path, code.path]
        try! make.run(); make.waitUntilExit()
        return out.path
    }()
}

@Suite(.serialized) struct SatchelStartTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "ss-\(UUID().uuidString.prefix(8))")
    private var log: [String] { ((try? String(contentsOf: folder.appending(path: "log"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    /// One left over from a Mantel that was forced to close.
    private func leftover(slow: Int, program: String = PretendSatchel.program, more: [String: String] = [:]) async throws -> Process {
        try Data("\(slow)".utf8).write(to: folder.appending(path: "slow"))
        let old = Process()
        old.executableURL = URL(filePath: program); old.arguments = ["-s", "m"]
        old.environment = more.merging(["COPYQ_SETTINGS_PATH": folder.path]) { $1 }
        try old.run()
        await eventually { log == ["started"] && FileManager.default.fileExists(atPath: folder.appending(path: "up").path) }
        return old
    }

    @Test func aLeftoverSavesBeforeANewOneStarts() async throws {
        let old = try await leftover(slow: 900), tool = SatchelTool(command: [PretendSatchel.program], folder: folder)
        try await tool.start()
        #expect(!old.isRunning)
        #expect(log.filter { ["started", "saved"].contains($0) } == ["started", "saved", "started"])
        await tool.stop()
    }

    @Test func aLeftoverThatNoLongerAnswersIsWaitedForToo() async throws {
        let old = try await leftover(slow: 900), tool = SatchelTool(command: [PretendSatchel.program], folder: folder)
        old.terminate()
        await eventually { !FileManager.default.fileExists(atPath: folder.appending(path: "up").path) }
        try await tool.start()
        #expect(log.filter { ["started", "saved"].contains($0) } == ["started", "saved", "started"])
        await tool.stop()
    }

    /// An update swaps the whole app while the old Satchel may still be saving.
    @Test func aLeftoverFromAnAppThatWasReplacedIsWaitedForToo() async throws {
        let files = FileManager.default
        // Line breaks in the environment must not hide it.
        // The second time, the new Mantel is in another place.
        let lines = Dictionary(uniqueKeysWithValues: (0..<20).map { ("LINES\($0)", "one\ntwo") })
        for isMoved in [false, true] {
            let app = folder.appending(path: "New Mantel \(isMoved).app"), program = app.appending(path: "pretend")
            try files.createDirectory(at: app, withIntermediateDirectories: true)
            try files.copyItem(atPath: PretendSatchel.program, toPath: program.path)
            try? files.removeItem(at: folder.appending(path: "log"))
            _ = try await leftover(slow: 900, program: program.path, more: lines)
            try files.moveItem(at: app, to: folder.appending(path: "Old \(isMoved).app"))
            try files.createDirectory(at: app, withIntermediateDirectories: true)
            try files.copyItem(atPath: PretendSatchel.program, toPath: program.path)
            let tool = SatchelTool(command: [isMoved ? PretendSatchel.program : program.path], folder: folder)
            try await tool.start()
            #expect(log.filter { ["started", "saved"].contains($0) } == ["started", "saved", "started"], "moved: \(isMoved)")
            await tool.stop()
        }
    }

    /// Satchel's commands can start programs, which get its environment.
    @Test func programsThatSatchelStartedHoldNobodyUp() async throws {
        let other = folder.appending(path: "other")
        try FileManager.default.copyItem(atPath: PretendSatchel.program, toPath: other.path)
        let started = try [(other.path, ["forever"]), (other.path, ["-s", "m", "wait"]), (PretendSatchel.program, ["-s", "m", "wait"])].map { path, words in
            let one = Process()
            one.executableURL = URL(filePath: path); one.arguments = words
            one.environment = ["COPYQ_SETTINGS_PATH": folder.path]
            try one.run()
            return one
        }
        defer { started.forEach { $0.terminate() } }
        let tool = SatchelTool(command: [PretendSatchel.program], folder: folder), began = ContinuousClock.now
        try await tool.start()
        #expect(ContinuousClock.now - began < .seconds(20) && started.allSatisfy(\.isRunning))
        await tool.stop()
    }

    @Test func cancellingWhileWaitingStartsNothing() async throws {
        let old = try await leftover(slow: 300), tool = SatchelTool(command: [PretendSatchel.program], folder: folder)
        // It takes for ever, until it is let go again.
        kill(old.processIdentifier, SIGSTOP)
        defer { if old.isRunning { kill(old.processIdentifier, SIGKILL) } }
        let start = Task { try await tool.start() }
        await eventually { log.contains { $0.hasPrefix("exit") } }
        try await Task.sleep(for: .milliseconds(200))
        start.cancel()
        await #expect(throws: CancellationError.self) { try await start.value }
        await tool.stop()
        #expect(old.isRunning, "It didn't wait for the old one")
        kill(old.processIdentifier, SIGCONT)
        await eventually { !old.isRunning }
        #expect(log.filter { ["started", "saved"].contains($0) } == ["started", "saved"])
    }

    @Test func cancellingAtOnceStartsNothing() async throws {
        let tool = SatchelTool(command: [PretendSatchel.program], folder: folder)
        let start = Task { try await tool.start() }
        start.cancel()
        await #expect(throws: CancellationError.self) { try await start.value }
        await tool.stop()
        #expect(!log.contains("started"))
    }

    @Test func stoppingDuringAReturnStartsNothing() async throws {
        let tool = SatchelTool(command: [PretendSatchel.program], folder: folder)
        var failure: String?
        tool.onFailure = { failure = $0 }
        try await tool.start()
        // One in another place is still closing when this one closes by itself.
        try Data("2500".utf8).write(to: folder.appending(path: "slow"))
        let other = Process()
        other.executableURL = URL(filePath: PretendSatchel.program); other.arguments = ["-s", "m"]
        other.environment = ["COPYQ_SETTINGS_PATH": folder.path]
        try other.run()
        await eventually { log.filter { $0 == "started" }.count == 2 }
        try Data("0".utf8).write(to: folder.appending(path: "slow"))
        kill(other.processIdentifier, SIGSTOP)
        defer { if other.isRunning { kill(other.processIdentifier, SIGKILL) } }
        try FileManager.default.removeItem(at: folder.appending(path: "up"))
        await eventually { log.contains("saved") }
        try await Task.sleep(for: .milliseconds(500))
        let began = ContinuousClock.now
        await tool.stop()
        #expect(ContinuousClock.now - began < .seconds(5) && failure == nil)
        kill(other.processIdentifier, SIGCONT)
        await eventually { !other.isRunning }
        #expect(log.filter { $0 == "started" }.count == 2)
    }

    @Test func aSatchelThatKeepsClosingIsReported() async throws {
        let tool = SatchelTool(command: [PretendSatchel.program], folder: folder, returns: Returns(apart: .zero)), up = folder.appending(path: "up")
        var failure: String?
        tool.onFailure = { failure = $0 }
        try await tool.start()
        for starts in 2...5 {
            await eventually { FileManager.default.fileExists(atPath: up.path) && log.last?.hasPrefix("eval") == true }
            try await Task.sleep(for: .milliseconds(400))
            try FileManager.default.removeItem(at: up)
            await eventually { failure != nil || log.filter { $0 == "started" }.count == starts }
        }
        #expect(failure == "Satchel closed unexpectedly." && log.filter { $0 == "started" }.count == 4)
        await tool.stop()
    }

    @Test func onlyTheFirstLookDoesNotWait() async throws {
        let tool = SatchelTool(command: [PretendSatchel.program], folder: folder)
        try await tool.start()
        let asked = log
        #expect(asked.first == "eval wait=0", "Nothing is running yet, and Satchel would wait a second for it")
        #expect(asked.last == "eval" && asked.contains("started"))
        await tool.stop()
        #expect(log.last == "saved")
    }

    @Test func stoppingWaitsForASlowSave() async throws {
        try Data("2500".utf8).write(to: folder.appending(path: "slow"))
        let tool = SatchelTool(command: [PretendSatchel.program], folder: folder)
        try await tool.start()
        await tool.stop()
        #expect(log.last == "saved")
    }
}
