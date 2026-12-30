import AppKit
import MantelCore
import Observation

/// What the panel, settings and welcome use to switch tools, and to bring old data across.
@Observable final class Switcher {
    let board: Switchboard, settings: SettingsFile, permissions: PermissionCenter
    /// Tools whose data is being copied now.
    private(set) var copying: Set<ToolID> = []
    /// Why copying didn't work.
    private(set) var copyProblems: [ToolID: String] = [:]

    @ObservationIgnored private let importer: Importer
    @ObservationIgnored private let source: (ToolID) -> ImportSource?
    @ObservationIgnored private let apps: any SeparateApps

    init(root: URL, settings: SettingsFile, crashes: CrashGuard, grace: Duration = .seconds(3), apps: any SeparateApps,
         source: @escaping (ToolID) -> ImportSource?, permissions: PermissionCenter, make: @escaping (ToolID) -> any Tool) {
        self.settings = settings
        self.apps = apps
        self.permissions = permissions
        self.source = source
        importer = Importer(root: root)
        board = Switchboard(settings: settings, crashes: crashes, grace: grace, make: make, isSeparateAppOpen: { apps.isOpen($0) },
                            hasOldData: { !settings.current.answeredImport.contains($0) && source($0) != nil }, isGranted: { permissions.isGranted($0) })
        permissions.onChange = { [weak self] in Task { await self?.board.recheck() } }
        permissions.remember = { settings.current.asked = $0 }
    }

    // MARK: Permissions

    /// Has the permissions that switched-on tools use watched, from now on.
    func followPermissions() {
        let used = withObservationTracking { Set(Need.allCases.filter { !board.users(of: $0).isEmpty }) } onChange: { [weak self] in
            Task { @MainActor in self?.followPermissions() }
        }
        permissions.follow(used)
    }

    /// What a running tool can't do for now, for want of a permission.
    func missing(_ id: ToolID) -> [(need: Need, text: String)] {
        guard board.state(id) == .on, let tool = board.tool(id) else { return [] }
        return Need.allCases.filter { tool.wants.contains($0) && permissions.isBlocked($0) }.compactMap { need in
            // Hourglass has macOS ask when the timer first starts.
            if id == .hourglass, permissions.answer(need) == .notAsked { return nil }
            return switch (id, need) {
            case (.satchel, _): (need, "Pasting for you needs \(need.name).")
            case (.lantern, .automation): (need, "Switching dark mode at sunset needs \(need.name).")
            case (.lantern, _): (need, "The bedtime reminder needs \(need.name).")
            default: (need, "\(need.name) are off, so a sound plays instead.")
            }
        }
    }

    struct PermissionLine: Equatable {
        enum State { case allowed, needed, notAsked, notUsed }
        var state: State, why: String
        var waiting: String? = nil
    }

    /// One permission in General.
    func row(_ need: Need) -> PermissionLine {
        let why = switch need {
        case .accessibility: "Oblong moves windows. Satchel pastes for you."
        case .screenRecording: "Grab reads only the area you select."
        case .notifications: "Hourglass and Lantern tell you when it’s time."
        case .automation: "Lantern switches dark mode at sunset."
        }
        let users = board.users(of: need)
        guard !users.isEmpty else { return .init(state: .notUsed, why: why) }
        let state: PermissionLine.State = switch permissions.answer(need) {
        case .allowed: .allowed
        case .refused: .needed
        case .notAsked, nil: .notAsked
        }
        let stuck = users.filter { board.state($0) == .needs(need) }.map(\.name)
        return .init(state: state, why: why, waiting: stuck.isEmpty ? nil : "\(stuck.formatted(.list(type: .and))) \(stuck.count == 1 ? "is" : "are") waiting for this.")
    }

    func set(_ id: ToolID, on: Bool) {
        guard on || board.tool(id)?.mayClose() ?? true else { return }
        Task { on ? await board.turnOn(id) : await board.turnOff(id) }
    }

    func tryAgain(_ id: ToolID) { set(id, on: true) }

    /// Asks the separate app to quit. The tool starts once it has.
    func quitSeparateApp(_ id: ToolID) { apps.quit(id) }

    func bringAcross(_ id: ToolID) async {
        guard !copying.contains(id), !apps.isOpen(id) else { return await board.recheck() }
        copyProblems[id] = nil
        copying.insert(id)
        defer { copying.remove(id) }
        let importer = importer, found = source(id)
        do {
            if let found { try await Task.detached { try importer.run(found) }.value }
            await answered(id)
        } catch { copyProblems[id] = error.localizedDescription }
    }

    func startFresh(_ id: ToolID) async {
        copyProblems[id] = nil
        await answered(id)
    }

    private func answered(_ id: ToolID) async {
        settings.current.answeredImport.insert(id)
        await board.recheck()
    }

    /// The line under a tool's name in the panel.
    func status(_ id: ToolID) -> (text: String, isProblem: Bool) {
        if copying.contains(id) { return ("Copying your data…", false) }
        return switch board.state(id) {
        case .off: ("Off", false)
        case .starting: ("Starting…", false)
        case .on: board.tool(id)?.warning.map { ($0, true) } ?? (board.tool(id)?.status ?? "", false)
        case .needs: ("Waiting for permission", true)
        case .separateAppOpen: ("The separate \(id.name) app is open", true)
        case .hasOldData: ("Bring your data across, or start fresh", true)
        case .failed(let reason): (reason, true)
        }
    }

    /// Whether Mantel's icon belongs in the menu bar. A hidden one comes back while a tool warns, as something could be lost, or has a sign to show there.
    var showsIcon: Bool {
        settings.current.showsMenuBarIcon || ToolID.allCases.contains { board.state($0) == .on && (board.tool($0)?.warning != nil || board.tool($0)?.menuBarSign != nil) }
    }

    /// A tool that doesn't work, or that has something the person should know.
    var needsAttention: ToolID? {
        ToolID.allCases.first {
            switch board.state($0) {
            case .needs, .failed, .separateAppOpen: true
            case .on: board.tool($0)?.warning != nil
            default: false
            }
        }
    }
}

/// The separate copies of the apps.
protocol SeparateApps: AnyObject {
    func isOpen(_ id: ToolID) -> Bool
    func quit(_ id: ToolID)
}

final class RunningApps: SeparateApps {
    private func find(_ id: ToolID) -> [NSRunningApplication] {
        // A helper inside Mantel may share an id with its separate app.
        let mine = Bundle.main.bundleURL.resolvingSymlinksInPath().path + "/"
        return id.separateAppIDs.flatMap(NSRunningApplication.runningApplications(withBundleIdentifier:))
            .filter { !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path.hasPrefix(mine) != true }
    }
    func isOpen(_ id: ToolID) -> Bool { !find(id).isEmpty }
    func quit(_ id: ToolID) { find(id).forEach { $0.terminate() } }
}
