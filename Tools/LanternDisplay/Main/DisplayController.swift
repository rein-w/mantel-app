import AppKit

/// The only thing that changes how the screen looks. Everything goes through here so that there is
/// one place to restore from.
@MainActor public final class DisplayController {
    public private(set) var displays: [DisplayInfo] = []
    public private(set) var status: [String: DisplayStatus] = [:]
    /// How each display is tinted, by display id. Missing means `.colorTable`.
    public var methods: [String: DisplayMethod] = [:] {
        didSet { if methods != oldValue { render() } }
    }
    /// Called when `displays` or `status` changes.
    public var onChange: (() -> Void)?

    /// Present for a display only while our colour table may be on it.
    private struct Tinted {
        let baseline: ColorTable
        /// The last table that was confirmed, or nil if it needs writing again.
        var written: ColorTable?
    }

    private let hardware: any DisplayHardware
    private let overlays: any OverlayTinting
    private var wanted: [String: ChannelGain] = [:]
    private var tinted: [String: Tinted] = [:]
    private var pendingReapply: Task<Void, Never>?
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

    /// Reads which displays are connected and starts watching for changes. Does not alter the screen.
    public convenience init() {
        self.init(hardware: SystemDisplays(), overlays: OverlayWindows())
        observeSystem()
    }

    init(hardware: any DisplayHardware, overlays: any OverlayTinting) {
        self.hardware = hardware
        self.overlays = overlays
        displays = hardware.describeDisplays()
        status = Dictionary(displays.map { ($0.id, .off) }, uniquingKeysWith: { first, _ in first })
    }

    isolated deinit {
        pendingReapply?.cancel()
        observers.forEach { $0.center.removeObserver($0.token) }
    }

    /// Tints each display straight away. A display that is missing, or set to `.identity`, is left untouched.
    /// Too-dark values are raised to a readable level. A NaN or infinite value is ignored and that
    /// display keeps its current tint.
    public func apply(_ gains: [String: ChannelGain]) {
        let previous = wanted
        wanted = [:]
        for (id, gain) in gains { wanted[id] = gain.safe ?? previous[id] }
        render()
    }

    /// Finds the connected displays again and rewrites every tint. Use after waking or a display change.
    public func reapply() {
        let found = hardware.describeDisplays()
        let ids = Set(found.map(\.id))
        for id in displays.map(\.id) where !ids.contains(id) {
            overlays.remove(id)
            tinted[id] = nil
        }
        let changed = found != displays
        displays = found
        render(rewrite: true, displaysChanged: changed)
    }

    /// Puts everything back to normal and forgets the current tint.
    public func restore() {
        pendingReapply?.cancel()
        wanted = [:]
        tinted = [:]
        overlays.removeAll()
        ScreenRescue.reset(hardware)
        update(status: Dictionary(displays.map { ($0.id, .off) }, uniquingKeysWith: { first, _ in first }))
    }

    // MARK: - Applying

    private func render(rewrite: Bool = false, displaysChanged: Bool = false) {
        func gain(_ display: DisplayInfo) -> ChannelGain { wanted[display.id] ?? .identity }
        func usesTable(_ display: DisplayInfo) -> Bool {
            gain(display) != .identity && methods[display.id, default: .colorTable] == .colorTable
        }
        release(displays.filter { tinted[$0.id] != nil && !usesTable($0) })

        var next: [String: DisplayStatus] = [:]
        for display in displays {
            if usesTable(display) {
                overlays.remove(display.id)
                next[display.id] = writeTint(gain(display), to: display, rewrite: rewrite)
            } else if gain(display) != .identity {
                next[display.id] = overlays.show(OverlayTint(gain(display)), on: display) ? .usingOverlay : .notApplied
            } else {
                overlays.remove(display.id)
                next[display.id] = .off
            }
        }
        update(status: next, displaysChanged: displaysChanged)
    }

    private func writeTint(_ gain: ChannelGain, to display: DisplayInfo, rewrite: Bool) -> DisplayStatus {
        // The table fades to black for sleep. Leave it alone; waking calls `reapply()`.
        if hardware.isAsleep(display.displayID) { return status[display.id] ?? .off }

        let state = tinted[display.id] ?? Tinted(baseline: captureBaseline(display.displayID))
        let table = state.baseline.applying(gain)
        if !rewrite, state.written == table { return .working }

        // Read back what macOS holds. See `DisplayStatus.working` for why a match is not proof.
        let accepted = hardware.writeTable(table, to: display.displayID)
            && hardware.readTable(display.displayID)?.matches(table) == true
        tinted[display.id] = Tinted(baseline: state.baseline, written: accepted ? table : nil)
        return accepted ? .working : .notApplied
    }

    /// Only called while nothing of ours is on the display, so our own tint is never taken for normal.
    private func captureBaseline(_ display: CGDirectDisplayID) -> ColorTable {
        if let table = hardware.readTable(display), table.isPlausibleBaseline { return table }
        return .linear(count: hardware.tableSize(display))
    }

    /// Takes our colour table off these displays.
    private func release(_ released: [DisplayInfo]) {
        guard !released.isEmpty else { return }
        let baselines = released.compactMap { display in tinted[display.id].map { (display.displayID, $0.baseline) } }
        released.forEach { tinted[$0.id] = nil }
        if tinted.isEmpty {
            ScreenRescue.reset(hardware)
        } else {
            // A full reset would flash the displays that are still tinted.
            for (display, baseline) in baselines { _ = hardware.writeTable(baseline, to: display) }
        }
    }

    private func update(status next: [String: DisplayStatus], displaysChanged: Bool = false) {
        guard displaysChanged || next != status else { return }
        status = next
        onChange?()
    }

    // MARK: - Sleep, wake and display changes

    private func observeSystem() {
        let workspace = NSWorkspace.shared.notificationCenter
        observe(NSApplication.didChangeScreenParametersNotification, from: .default)
        observe(NSWorkspace.didWakeNotification, from: workspace)
        observe(NSWorkspace.screensDidWakeNotification, from: workspace)
        observe(NSWorkspace.sessionDidBecomeActiveNotification, from: workspace)
    }

    private func observe(_ name: Notification.Name, from center: NotificationCenter) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleReapply() }
        }
        observers.append((center, token))
    }

    /// These events arrive in bursts, so wait for a pause. The second pass catches macOS resetting
    /// the colours late, after its own wake-up fade.
    func scheduleReapply(after delays: [Duration] = [.milliseconds(300), .seconds(2)]) {
        pendingReapply?.cancel()
        pendingReapply = Task { [weak self] in
            for delay in delays {
                try? await Task.sleep(for: delay)
                if Task.isCancelled { return }
                self?.reapply()
            }
        }
    }
}
