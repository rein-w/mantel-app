import AppKit
import FamilyKit
import MantelCore
import Observation
import SwiftUI

/// Satchel is its own program, in C++ and under the GPL. Mantel starts it unchanged, with its own folders, and talks to it only through its command line.
@Observable final class SatchelTool: Tool {
    let id = ToolID.satchel
    let status = "Open clipboard history"
    @ObservationIgnored var onFailure: (String) -> Void = { _ in }

    @ObservationIgnored private let command: [String]
    @ObservationIgnored let environment: [String: String]
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var helper: Helper?
    @ObservationIgnored private var returns: Returns
    @ObservationIgnored private var returning: Task<Void, Never>?
    @ObservationIgnored private let options: [String: String]
    @ObservationIgnored private let permissions: PermissionCenter
    /// To paste. Everything else works without it.
    let wants: Set<Need> = [.accessibility]

    /// - Parameters:
    ///   - command: Satchel's program. Tests put a wrapper in front.
    ///   - options: Satchel options set at every start.
    init(command: [String], folder: URL, options: [String: String] = SatchelTool.mantelOptions, permissions: PermissionCenter = PermissionCenter(), returns: Returns = Returns()) {
        self.returns = returns
        self.command = command
        self.folder = folder
        self.options = options
        self.permissions = permissions
        environment = ["COPYQ_SETTINGS_PATH": folder.path,
                       "COPYQ_ITEM_DATA_PATH": folder.appending(path: "data/items").path,
                       "COPYQ_STATE_PATH": folder.appending(path: "data").path,
                       // Has Satchel leave out what Mantel does itself, such as opening at login and the menu bar icon.
                       "SATCHEL_INSIDE": "Mantel"]
    }

    /// Mantel has the menu bar icon, opens at login and decides when to quit.
    static let mantelOptions = ["disable_tray": "true", "hide_main_window_in_task_bar": "true", "autostart": "false", "confirm_exit": "false"]

    private var session: [String] { Array(command.dropFirst()) + ["-s", ImportSource.satchelSession] }
    private var program: URL { URL(filePath: command[0]) }

    func start() async throws {
        guard FileManager.default.isExecutableFile(atPath: command[0]) else { throw ToolProblem("Satchel isn’t in this copy of Mantel.") }
        let name = "copyq-\(ImportSource.satchelSession)"
        guard folder.appending(path: "\(name)/.\(name)_s").path.utf8.count <= 103 else {
            throw ToolProblem("Satchel can’t run from this folder, because its path is too long.")
        }
        for part in ["copyq-\(ImportSource.satchelSession)", "data/items"] {
            try FileManager.default.createDirectory(at: folder.appending(path: part), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        // One may be left if Mantel was forced to close a moment ago. It stops answering before it has saved, so its end is what counts.
        if await ask(["eval", "1"], waits: false) == "1" { await ask(["exit"], waits: false) }
        let patience = ContinuousClock.now + .seconds(35)
        while await isLeftRunning() {
            guard ContinuousClock.now < patience else { throw ToolProblem("The last Satchel is still closing.") }
            try await Task.sleep(for: .milliseconds(100))
        }
        try Task.checkCancellation()
        try setOptions()
        let helper = Helper.watched(program: program, arguments: session, environment: environment)
        self.helper = helper
        var hasStarted = false
        helper.onExit = { [weak self] _ in if hasStarted { self?.closedByItself() } }
        try helper.start()
        let deadline = ContinuousClock.now + .seconds(20)
        while await ask(["eval", "1"]) != "1" {
            guard helper.isRunning else { throw ToolProblem("Satchel closed while starting.") }
            guard ContinuousClock.now < deadline else { throw ToolProblem("Satchel took too long to start.") }
            try await Task.sleep(for: .milliseconds(100))
        }
        hasStarted = true
        try await checkCopiedTabs()
    }

    func stop() async {
        returning?.cancel()
        await returning?.value
        guard let helper else { return }
        self.helper = nil
        helper.onExit = { _ in }
        // Its own exit saves the history. Closing its input is the way out if that fails.
        let heard = helper.isRunning ? await ask(["exit"]) != nil : false
        // Saving a long history, or an item that is being edited, can take a while.
        for _ in 0..<(heard ? 1500 : 50) where helper.isRunning { try? await Task.sleep(for: .milliseconds(20)) }
        await helper.stop()
    }

    /// Satchel has a Quit of its own, on ⌘Q in its window. The history should go on, so it comes back, unless it keeps closing.
    private func closedByItself() {
        helper = nil
        guard returns.mayReturn() else { return onFailure("Satchel closed unexpectedly.") }
        returning = Task {
            do { try await start() } catch { if !Task.isCancelled { onFailure(error.localizedDescription) } }
            returning = nil
        }
    }

    func open() { Task { await ask(["show"]) } }

    let shortcutSummary: String? = "In its own settings"
    var openOwnSettings: (() -> Void)? { { [weak self] in Task { await self?.ask(["config"]) } } }

    var pages: [ToolPage] {
        [ToolPage("Satchel") { [weak self] in
            Form {
                Section {
                    LabeledContent("Clipboard history") { Button("Open Satchel") { self?.open() } }
                    if let permissions = self?.permissions, permissions.isBlocked(.accessibility) {
                        BlockedLine("Satchel can’t paste for you yet. Until then, press ⌘V yourself.", need: .accessibility, permissions: permissions)
                    }
                    LabeledContent("Settings and shortcuts") { Button("Open Satchel’s Settings") { self?.openOwnSettings?() } }
                } footer: { Text("Satchel’s settings open in a window of its own.") }
            }
        }]
    }

    private func isLeftRunning() async -> Bool {
        // By name and not by place, as Mantel may have been moved or updated since. Programs that Satchel started have its environment too,
        // but not its name and these words.
        let path = folder.path, ending = "/\(URL(filePath: command.last!).lastPathComponent) -s \(ImportSource.satchelSession)"
        return await Task.detached { !Helper.processes(running: ending, with: "COPYQ_SETTINGS_PATH", path).isEmpty }.value
    }

    /// Runs one Satchel command and returns what it prints. Nil if it fails or takes too long.
    /// - Parameter waits: false where Satchel may well not be running. It would give it a second to start.
    @discardableResult func ask(_ words: [String], waits: Bool = true) async -> String? {
        let client = Process(), output = Pipe()
        client.executableURL = program
        client.arguments = session + words
        client.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        if !waits { client.environment?["COPYQ_WAIT_FOR_SERVER_MS"] = "0" }
        client.standardInput = FileHandle.nullDevice
        client.standardOutput = output
        client.standardError = FileHandle.nullDevice
        let (ends, ended) = AsyncStream.makeStream(of: Int32.self)
        client.terminationHandler = { ended.yield($0.terminationStatus); ended.finish() }
        guard (try? client.run()) != nil else { return nil }
        let limit = Task { try await Task.sleep(for: .seconds(10)); client.terminate() }
        defer { limit.cancel() }
        let reading = output.fileHandleForReading
        let text = await Task.detached { String(decoding: reading.readDataToEndOfFile(), as: UTF8.self) }.value
        for await status in ends where status != 0 { return nil }
        return text.trimmingCharacters(in: .newlines)
    }

    // MARK: Files

    private var settingsFile: URL {
        let name = "copyq-\(ImportSource.satchelSession)"
        return folder.appending(path: "\(name)/\(name).ini")
    }

    private func setOptions() throws {
        // Latin 1 keeps every byte of what is already there.
        let old = (try? Data(contentsOf: settingsFile)).flatMap { String(data: $0, encoding: .isoLatin1) } ?? ""
        let new = Self.setting(options, in: old)
        if new != old { try Data(new.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }).write(to: settingsFile, options: .atomic) }
    }

    /// Changes options in the text of a settings file and leaves the rest as it is.
    static func setting(_ options: [String: String], in text: String) -> String {
        var lines = text.isEmpty ? [] : text.components(separatedBy: "\n")
        if !lines.contains("[Options]") { lines = ["[Options]"] + lines }
        let start = lines.firstIndex(of: "[Options]")! + 1
        for (key, value) in options.sorted(by: { $0.key < $1.key }) {
            let end = lines[start...].firstIndex { $0.hasPrefix("[") } ?? lines.endIndex
            if let line = lines[start..<end].firstIndex(where: { $0.hasPrefix(key + "=") }) { lines[line] = "\(key)=\(value)" } else {
                lines.insert("\(key)=\(value)", at: start)
            }
        }
        return lines.joined(separator: "\n") + (text.isEmpty ? "\n" : "")
    }

    /// The first time copied data is opened, makes sure every tab is there.
    private func checkCopiedTabs() async throws {
        let marker = folder.appending(path: "checked")
        guard !FileManager.default.fileExists(atPath: marker.path) else { return }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "data").path)) ?? []
        let copied = files.filter { $0.hasPrefix("copyq-\(ImportSource.satchelSession)_tab_") && $0.hasSuffix(".dat") }.count
        let shown = await ask(["eval", "tab().length"]).flatMap { Int($0) } ?? 0
        guard shown >= copied else { throw ToolProblem("Satchel found \(shown) of your \(copied) copied tabs. Your original history is untouched.") }
        try Data().write(to: marker)
    }
}
