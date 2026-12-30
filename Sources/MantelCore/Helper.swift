import Foundation

/// How often a helper that closed by itself may come back. After that it counts as failed, and Switchboard takes over.
public struct Returns {
    private let apart: Duration, limit: Int, within: Duration
    private var times: [ContinuousClock.Instant] = []

    public init(apart: Duration = .seconds(60), limit: Int = 3, within: Duration = .seconds(600)) {
        self.apart = apart
        self.limit = limit
        self.within = within
    }

    public mutating func mayReturn(at now: ContinuousClock.Instant = .now) -> Bool {
        guard times.last.map({ now - $0 >= apart }) ?? true else { return false }
        times.removeAll { now - $0 > within }
        guard times.count < limit else { return false }
        times.append(now)
        return true
    }
}

/// A tool that runs as its own process. It is started as a child, so macOS counts its permissions as Mantel's,
/// and it hears about Mantel's end through its closed input.
public final class Helper {
    public var onLine: (String) -> Void = { _ in }
    /// It ended without being asked to.
    public var onExit: (Int32) -> Void = { _ in }
    public var isRunning: Bool { process?.isRunning ?? false }
    public var processID: pid_t? { process?.processIdentifier }

    private let program: URL, arguments: [String], environment: [String: String]
    private var process: Process?, input: FileHandle?
    private var isStopping = false
    private var reading: Task<Void, Never>?, ending: Task<Void, Never>?

    /// - Parameter environment: added to Mantel's own.
    public init(program: URL, arguments: [String] = [], environment: [String: String] = [:]) {
        self.program = program
        self.arguments = arguments
        self.environment = environment
    }

    /// Wraps a program that takes no notice of its input, so that it still closes when Mantel ends.
    /// - Parameter patience: how many seconds it gets to save after being asked to close. It may outlive Mantel by that long.
    public static func watched(program: URL, arguments: [String], environment: [String: String], patience: Int = 30) -> Helper {
        let script = #"exec 3<&0; "$0" "$@" </dev/null & p=$!; (cat <&3 >/dev/null; kill $p 2>/dev/null || exit; i=0; while [ $i -lt \#(patience * 10) ]; do sleep 0.1; kill -0 $p 2>/dev/null || exit; i=$((i+1)); done; kill -9 $p 2>/dev/null) & trap 'kill $p 2>/dev/null' TERM; wait $p; s=$?; [ $s -gt 128 ] && wait $p; exit $s"#
        return Helper(program: URL(filePath: "/bin/sh"), arguments: ["-c", script, program.path] + arguments, environment: environment)
    }

    /// Processes of this person whose command ends like this, and that were started with `variable=value` in their environment.
    /// A command stays as it was when its program is moved or replaced.
    public nonisolated static func processes(running ending: String, with variable: String, _ value: String) -> [pid_t] {
        list("-xww", "-o", "pid=,command=").split(separator: "\n").filter { $0.hasSuffix(ending) }
            .compactMap { pid_t($0.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber }) }
            .filter { pid in
                // One at a time, because an environment can have line breaks in it.
                let text = list("-Eww", "-o", "command=", "-p", "\(pid)")
                return text.contains(" \(variable)=\(value) ") || text.contains(" \(variable)=\(value)\n")
            }
    }

    /// Only `ps` may see an environment. macOS hides it from other apps, and hides it from everyone for its own programs, such as shells.
    private nonisolated static func list(_ options: String...) -> String {
        let list = Process(), output = Pipe()
        list.executableURL = URL(filePath: "/bin/ps")
        list.arguments = options
        list.standardOutput = output
        list.standardError = FileHandle.nullDevice
        guard (try? list.run()) != nil else { return "" }
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    public func start() throws {
        guard !isRunning else { return }
        // Writing to a helper that has just ended must not end Mantel.
        signal(SIGPIPE, SIG_IGN)
        isStopping = false
        let process = Process(), toHelper = Pipe(), fromHelper = Pipe()
        process.executableURL = program
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        process.standardInput = toHelper
        process.standardOutput = fromHelper

        let (chunks, more) = AsyncStream.makeStream(of: Data.self)
        fromHelper.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; more.finish() } else { more.yield(data) }
        }
        let (exits, exited) = AsyncStream.makeStream(of: Int32.self)
        process.terminationHandler = { exited.yield($0.terminationStatus); exited.finish() }
        try process.run()

        self.process = process
        input = toHelper.fileHandleForWriting
        reading = Task { [weak self] in
            var waiting = Data()
            for await chunk in chunks {
                waiting += chunk
                while let end = waiting.firstIndex(of: 10) {
                    let line = String(decoding: waiting[waiting.startIndex..<end], as: UTF8.self)
                    waiting = Data(waiting[(end + 1)...])
                    self?.onLine(line)
                }
            }
        }
        ending = Task { [weak self] in
            for await status in exits {
                guard let self else { return }
                input = nil
                if !isStopping { onExit(status) }
            }
        }
    }

    public func send(_ line: String) {
        guard isRunning else { return }
        try? input?.write(contentsOf: Data((line + "\n").utf8))
    }

    /// Asks it to end by closing its input, and ends it by force if that takes too long.
    public func stop(within limit: Duration = .seconds(3)) async {
        guard let process else { return }
        isStopping = true
        try? input?.close()
        input = nil
        let deadline = ContinuousClock.now + limit
        while process.isRunning, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            while process.isRunning { try? await Task.sleep(for: .milliseconds(10)) }
        }
        self.process = nil
    }
}
