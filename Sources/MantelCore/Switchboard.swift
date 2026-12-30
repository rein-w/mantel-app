import Foundation
import Observation

public nonisolated enum ToolState: Equatable, Sendable {
    case off, starting, on
    /// Switched on, but waiting for a permission.
    case needs(Need)
    /// Switched on, but the separate app is open.
    case separateAppOpen
    /// Switched on for the first time, and the separate app left data that could be brought across.
    case hasOldData
    case failed(String)
}

/// Turns tools on and off. For each tool only one thing happens at a time, and the last wish wins.
@Observable public final class Switchboard {
    private var states: [ToolID: ToolState] = [:]
    private var live: [ToolID: any Tool] = [:]
    @ObservationIgnored private var working: [ToolID: Task<Void, Never>] = [:]
    @ObservationIgnored private var starting: [ToolID: Task<Void, any Error>] = [:]
    @ObservationIgnored private var isQuitting = false
    /// Failures in a row, and the next try after the latest one.
    @ObservationIgnored private var failures: [ToolID: Int] = [:]
    @ObservationIgnored private var startedAt: [ToolID: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var retries: [ToolID: Task<Void, Never>] = [:]

    private let settings: SettingsFile
    @ObservationIgnored private let crashes: CrashGuard
    @ObservationIgnored private let make: (ToolID) -> any Tool
    @ObservationIgnored private let isSeparateAppOpen: (ToolID) -> Bool
    @ObservationIgnored private let hasOldData: (ToolID) -> Bool
    @ObservationIgnored private let isGranted: (Need) -> Bool
    @ObservationIgnored private let grace: Duration
    @ObservationIgnored private let retryPause: Duration
    private static let maximumRetries = 3

    /// - Parameters:
    ///   - grace: how long after starting a crash still counts against the tool.
    ///   - retryPause: how long to wait before starting a tool that failed again.
    public init(settings: SettingsFile, crashes: CrashGuard, grace: Duration = .seconds(3), retryPause: Duration = .seconds(60), make: @escaping (ToolID) -> any Tool,
                isSeparateAppOpen: @escaping (ToolID) -> Bool, hasOldData: @escaping (ToolID) -> Bool = { _ in false },
                isGranted: @escaping (Need) -> Bool) {
        self.settings = settings
        self.crashes = crashes
        self.grace = grace
        self.retryPause = retryPause
        self.make = make
        self.isSeparateAppOpen = isSeparateAppOpen
        self.hasOldData = hasOldData
        self.isGranted = isGranted
        for tool in crashes.suspects { states[tool] = .failed("Mantel closed unexpectedly while starting it.") }
    }

    public func state(_ id: ToolID) -> ToolState { settings.current.enabled.contains(id) ? states[id] ?? .off : .off }
    public func isWanted(_ id: ToolID) -> Bool { settings.current.enabled.contains(id) }
    /// The running tool.
    public func tool(_ id: ToolID) -> (any Tool)? { live[id] }

    /// The switched-on tools that use a permission.
    public func users(of need: Need) -> [ToolID] {
        ToolID.allCases.filter { isWanted($0) && ($0.need == need || live[$0]?.wants.contains(need) == true) }
    }

    /// Also tries again after a failure.
    public func turnOn(_ id: ToolID) async {
        crashes.forgive(id)
        forgetFailures(id)
        if case .failed = states[id] { states[id] = .off }
        settings.current.enabled.insert(id)
        await settle(id)
    }

    public func turnOff(_ id: ToolID) async {
        settings.current.enabled.remove(id)
        forgetFailures(id)
        starting[id]?.cancel()
        states[id] = .off
        await settle(id)
    }

    /// Looks again at permissions and separate apps. Also starts everything at launch.
    ///
    /// Side by side, so a slow tool holds nobody up. After a crash, the tools that were starting go one at a time, so a second
    /// crash shows which one it was.
    public func recheck() async {
        let careful = crashes.unsure.filter { isWanted($0) && live[$0] == nil }
        await settle(ToolID.allCases.filter { !careful.contains($0) })
        for id in careful {
            while crashes.isStarting, !isQuitting { try? await Task.sleep(for: .milliseconds(10)) }
            await settle(id)
        }
    }

    /// Tries tools that have failed once more, now that the Mac has just woken.
    public func wokeUp() async {
        await together(ToolID.allCases) { [self] id in
            forgetFailures(id)
            await retry(id)
        }
    }

    /// Saves everything. False if a tool couldn't, and the person wants to keep it open.
    public func mayClose() -> Bool { live.keys.sorted { $0.rawValue < $1.rawValue }.allSatisfy { live[$0]?.mayClose() ?? true } }

    /// Before quitting. The choices stay as they are.
    public func stopAll() async {
        isQuitting = true
        crashes.quitting()
        retries.values.forEach { $0.cancel() }
        starting.values.forEach { $0.cancel() }
        // Before anything that can take a while, or be cut short.
        for id in ToolID.allCases { _ = live[id]?.save() }
        await settle(ToolID.allCases)
    }

    private func settle(_ ids: [ToolID]) async { await together(ids) { [self] in await settle($0) } }

    private func together(_ ids: [ToolID], _ work: @escaping (ToolID) async -> Void) async {
        let all = ids.map { id in Task { await work(id) } }
        for one in all { await one.value }
    }

    private func settle(_ id: ToolID) async {
        // The work already going on reads the latest wish before it ends.
        if let current = working[id] { return await current.value }
        let work = Task {
            while await step(id) {}
            working[id] = nil
        }
        working[id] = work
        await work.value
    }

    /// Does one thing towards the wish. False when there is nothing left to do.
    private func step(_ id: ToolID) async -> Bool {
        let wanted = isWanted(id) && !isQuitting
        let obstacle: ToolState? = if !wanted { .off }
            else if case .failed = states[id] { states[id] }
            else if isSeparateAppOpen(id) { .separateAppOpen }
            else if live[id] == nil, hasOldData(id) { .hasOldData }
            else if let need = id.need, !isGranted(need) { .needs(need) }
            else { nil }

        if let tool = live[id] {
            guard let obstacle else { states[id] = .on; return false }
            // Only the person may decide to lose something. The next look tries again.
            if wanted, !tool.save() { states[id] = .on; return false }
            live[id] = nil
            states[id] = obstacle
            tool.onFailure = { _ in }
            if !isWanted(id) { tool.turnedOff() }
            await tool.stop()
            return true
        }
        if let obstacle { states[id] = obstacle; return false }
        await start(id)
        return true
    }

    private func start(_ id: ToolID) async {
        states[id] = .starting
        crashes.begin(id)
        let tool = make(id), start = Task { try await tool.start() }
        starting[id] = start
        defer { starting[id] = nil }
        do {
            try await start.value
            live[id] = tool
            states[id] = .on
            startedAt[id] = .now
            // It has data of its own now, so there is no use offering the separate app’s later.
            if !settings.current.answeredImport.contains(id) { settings.current.answeredImport.insert(id) }
            tool.onFailure = { [weak self, weak tool] in self?.failed(id, tool, $0) }
            Task { [crashes, grace] in
                try? await Task.sleep(for: grace)
                crashes.finished(id)
            }
        } catch {
            await tool.stop()
            crashes.finished(id)
            // Not a failure: the wish changed.
            if start.isCancelled { states[id] = .off; return }
            states[id] = .failed(error.localizedDescription)
            retryLater(id)
        }
    }

    private func failed(_ id: ToolID, _ tool: (any Tool)?, _ reason: String) {
        guard let tool, live[id] === tool else { return }
        states[id] = .failed(reason)
        // One that worked for a while gets all its tries back.
        if let start = startedAt[id], ContinuousClock.now - start > retryPause * 10 { failures[id] = nil }
        retryLater(id)
        Task { await settle(id) }
    }

    // MARK: Trying again

    private func retryLater(_ id: ToolID) {
        failures[id, default: 0] += 1
        guard failures[id]! <= Self.maximumRetries else { return }
        retries[id]?.cancel()
        retries[id] = Task { [weak self, retryPause] in
            try? await Task.sleep(for: retryPause)
            guard !Task.isCancelled else { return }
            await self?.retry(id)
        }
    }

    /// Not for a tool that is off because Mantel crashed while starting it. That one waits for the person.
    private func retry(_ id: ToolID) async {
        guard isWanted(id), !isQuitting, !crashes.suspects.contains(id), case .failed = states[id] else { return }
        // Still putting itself away.
        await working[id]?.value
        guard case .failed = states[id] else { return }
        states[id] = .off
        await settle(id)
    }

    private func forgetFailures(_ id: ToolID) {
        failures[id] = nil
        retries.removeValue(forKey: id)?.cancel()
    }
}
