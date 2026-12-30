import AppKit
import FamilyKit
import LanternCore
import LanternDisplay
import LanternSupport
import MantelCore
import Observation

/// Decides what the screen should show right now and keeps it that way.
@MainActor @Observable final class AppModel {
    enum Pause: Equatable {
        case until(Date)
        /// Ends when the next daytime phase starts.
        case untilWake(Date)
        var end: Date {
            switch self {
            case .until(let date), .untilWake(let date): date
            }
        }
    }

    var preferences: Preferences {
        didSet {
            guard preferences != oldValue else { return }
            scheduleSave()
            if preferences.shortcuts != oldValue.shortcuts { registerShortcuts() }
            if preferences.pausesInFullScreen != oldValue.pausesInFullScreen { noticeFrontApp() }
            if preferences.methods != oldValue.methods { screen?.methods = preferences.methods }
            // Follow a slider directly instead of easing towards every step of it.
            if previewPhase != nil, preferences.schedule != oldValue.schedule { extendPreview() } else { refresh() }
        }
    }

    private(set) var moment: Moment
    /// What the screen is showing, before per-display changes.
    private(set) var shown = Tone.neutral
    private(set) var pause: Pause?
    /// A temporary change from the popover, a shortcut or Shortcuts. Lasts until the next phase.
    private(set) var adjustment: (tone: Tone, until: Date)?
    private(set) var previewPhase: Phase?
    /// The pretend time while a whole day is being played.
    private(set) var dayPreviewDate: Date?
    private(set) var frontApp: (bundleID: String, name: String)?
    private(set) var displays: [DisplayInfo] = []
    private(set) var displayStatus: [String: DisplayStatus] = [:]
    private(set) var refusedShortcuts: Set<HotAction> = []
    private(set) var saveProblem: String?
    /// What the options that are on need from macOS.
    var wants: Set<Need> {
        var needs: Set<Need> = []
        if preferences.darkAtSunset { needs.insert(.automation) }
        if preferences.bedtimeReminder { needs.insert(.notifications) }
        return needs
    }
    /// The first thing an option can't do for now.
    var blocked: Need? { [.automation, .notifications].first { isBlocked($0) } }
    func isBlocked(_ need: Need) -> Bool { wants.contains(need) && permissions.isBlocked(need) }

    /// Nil when only drawing pictures of the interface.
    @ObservationIgnored private var screen: DisplayController?
    @ObservationIgnored private let file: PreferencesFile
    @ObservationIgnored private var isPeeking = false
    @ObservationIgnored private var isFullScreen = false
    @ObservationIgnored private var lastPhase: Phase?
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var fade: Task<Void, Never>?
    @ObservationIgnored private var fadeTarget: Tone?
    @ObservationIgnored private var preview: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var observers: [Task<Void, Never>] = []
    let permissions: PermissionCenter
    @ObservationIgnored private let setDark: @MainActor (Bool) -> Bool
    /// Says what a shortcut did.
    @ObservationIgnored var announce: (String, MessageKind) -> Void = { Pill.shared.show($0, $1) }

    /// How long a change made by hand takes, and how long a preview lasts from the press.
    static let quickFade = 1.4, previewLength = 6.3
    private static let activeKey = "screenIsTinted"
    @ObservationIgnored private let defaults: SavedChoices
    /// False in tests and the Dev build, where the real screen stays as it is.
    @ObservationIgnored private let tintsScreen: Bool

    init(file: PreferencesFile = PreferencesFile(), preferences: Preferences? = nil, permissions: PermissionCenter = PermissionCenter(),
         setDark: @escaping @MainActor (Bool) -> Bool = System.setDark,
         defaults: SavedChoices = SavedChoices(folder: nil), tintsScreen: Bool = true) {
        self.file = file
        self.defaults = defaults
        self.tintsScreen = tintsScreen
        self.permissions = permissions
        self.setDark = setDark
        let loaded = preferences ?? file.load()
        self.preferences = loaded
        moment = Schedule(loaded.schedule).moment(at: .now)
    }

    // MARK: Starting and stopping

    func start() {
        guard screen == nil else { return }
        // The last run ended without tidying up.
        if tintsScreen, defaults.bool(forKey: Self.activeKey) { ScreenRescue.reset() }
        let screen = tintsScreen ? DisplayController() : .pretend()
        self.screen = screen
        screen.methods = preferences.methods
        screen.onChange = { [weak self] in self?.displaysChanged() }
        displaysChanged()
        registerShortcuts()
        noticeFrontApp()

        let workspace = NSWorkspace.shared.notificationCenter
        listen(workspace, NSWorkspace.didActivateApplicationNotification) { if $0.noticeFrontApp() { $0.refresh() } }
        listen(workspace, NSWorkspace.activeSpaceDidChangeNotification) { model in
            // The full-screen animation has to finish before its window has its final size.
            try? await Task.sleep(for: .seconds(0.8))
            if model.noticeFrontApp() { model.refresh() }
        }
        listen(workspace, NSWorkspace.didWakeNotification) { $0.refresh() }
        listen(.default, .NSSystemClockDidChange) { $0.refresh() }
        listen(.default, .NSSystemTimeZoneDidChange) { $0.timeZoneChanged() }
        timeZoneChanged()
        refresh()
    }

    /// Puts the screen back to normal. Safe to call more than once.
    func stop() {
        clock?.cancel(); fade?.cancel(); preview?.cancel(); saving?.cancel()
        observers.forEach { $0.cancel() }
        observers = []
        ShortcutHub.shared.remove(.tool(.lantern))
        if screen != nil { save() }
        screen?.restore()
        screen = nil
        defaults.set(false, forKey: Self.activeKey)
    }

    private func listen(_ center: NotificationCenter, _ name: Notification.Name, _ body: @escaping @MainActor (AppModel) async -> Void) {
        observers.append(Task { [weak self] in
            for await _ in center.notifications(named: name).map({ _ in () }) {
                guard let self else { return }
                await body(self)
            }
        })
    }

    private func timeZoneChanged() {
        NSTimeZone.resetSystemTimeZone()
        if preferences.followsTimeZone { preferences.schedule.place = .matching(.current) }
        refresh()
    }

    private func displaysChanged() {
        guard let screen else { return }
        if displays != screen.displays { displays = screen.displays; refresh() }
        if displayStatus != screen.status { displayStatus = screen.status }
    }

    /// Returns true when the front app or full screen now calls for a different tone.
    @discardableResult private func noticeFrontApp() -> Bool {
        let before = conditions
        if let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier {
            frontApp = (id, app.localizedName ?? id)
        }
        isFullScreen = preferences.pausesInFullScreen && System.frontAppIsFullScreen()
        return conditions != before
    }

    // MARK: What to show

    /// False when only drawing pictures of the interface.
    var isLive: Bool { screen != nil }

    var isWorking: Bool { preferences.isOn }

    private var conditions: Conditions {
        var c = Conditions()
        c.isPaused = pause != nil || !isWorking || isPeeking
        c.isFullScreen = isFullScreen && preferences.pausesInFullScreen
        c.rule = preferences.rules.first { $0.bundleID == frontApp?.bundleID }?.effect
        return c
    }

    /// The tone wanted now, including rules, pauses and previews.
    private var wanted: Tone {
        if let previewPhase, !isPeeking { return preferences.schedule[previewPhase] }
        return conditions.adjust(adjustment?.tone ?? moment.tone)
    }

    /// Works out the current moment, moves the screen to it and sleeps until something changes.
    func refresh() {
        clock?.cancel()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = self?.step() else { return }
                try? await Task.sleep(for: .seconds(wait), tolerance: .seconds(wait / 10))
            }
        }
    }

    /// Returns how many seconds until the next look.
    private func step() -> Double {
        let now = Date.now
        moment = Schedule(preferences.schedule).moment(at: now)
        if let end = pause?.end, end <= now { pause = nil }
        if let end = adjustment?.until, end <= now { adjustment = nil }
        phaseMayHaveChanged()
        if dayPreviewDate == nil { show(wanted) }

        if moment.isFading, adjustment == nil { return max(1.0 / 30, preferences.schedule.fadeSeconds / 600) }
        let ends = [moment.next.date, pause?.end, adjustment?.until].compactMap { $0 }
        // Look at least every 10 minutes in case the clock was changed.
        return min(600, max(0.05, (ends.min() ?? now).timeIntervalSince(now) + 0.05))
    }

    private func phaseMayHaveChanged() {
        defer { lastPhase = moment.phase }
        guard screen != nil, let lastPhase, lastPhase != moment.phase, isWorking else { return }
        if preferences.darkAtSunset {
            if moment.phase == .day { switchAppearance(dark: false) }
            if lastPhase == .day { switchAppearance(dark: true) }
        }
        if preferences.bedtimeReminder, moment.phase == .bedtime, pause == nil { System.remindBedtime(wakeUp: moment.next.date) }
    }

    /// Never makes macOS ask: at sunset nobody expects a question.
    func switchAppearance(dark: Bool) {
        Task {
            if await permissions.check(.automation) { _ = setDark(dark) }
        }
    }

    private func show(_ tone: Tone, over seconds: Double = quickFade) {
        if fadeTarget == tone { return }
        let isSmallStep = abs(1e6 / tone.kelvin - 1e6 / shown.kelvin) < 3 && abs(tone.brightness - shown.brightness) < 0.02
        if isSmallStep, fadeTarget == nil { put(tone); return }
        fade?.cancel()
        fadeTarget = tone
        let from = shown, start = ContinuousClock.now
        fade = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let progress = min(1, start.duration(to: .now) / .seconds(seconds))
                put(from.mixed(with: tone, amount: 1 - pow(1 - progress, 3)))
                if progress >= 1 { fadeTarget = nil; return }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func put(_ tone: Tone) {
        shown = tone
        guard let screen else { return }
        var gains: [String: ChannelGain] = [:]
        for display in displays {
            let g = preferences.displays[display.id, default: DisplayPreference()].adjust(tone).gains
            gains[display.id] = ChannelGain(red: g.red, green: g.green, blue: g.blue)
        }
        screen.apply(gains)
        let isTinted = gains.values.contains { $0 != .identity }
        if defaults.bool(forKey: Self.activeKey) != isTinted {
            defaults.set(isTinted, forKey: Self.activeKey)
        }
    }

    // MARK: Things people do

    func setOn(_ on: Bool) {
        pause = nil
        preferences.isOn = on
        refresh()
    }

    func toggle() { setOn(!preferences.isOn || pause != nil) }

    func pause(minutes: Double) { endPreview(); pause = .until(.now + minutes * 60); refresh() }

    func pauseUntilWake() {
        let next = Schedule(preferences.schedule).starts(around: .now + 86400).first { $0.date > .now && $0.phase == .day }
        endPreview()
        pause = .untilWake(next?.date ?? .now + 12 * 3600)
        refresh()
    }

    func resume() { pause = nil; refresh() }

    /// Ends any pause, preview or temporary change.
    func followSchedule() { endPreview(); adjustment = nil; pause = nil; refresh() }

    /// The tone the sliders show: the temporary change, or the schedule.
    var current: Tone { adjustment?.tone ?? moment.tone }

    func adjust(_ tone: Tone) {
        stopDayPreview()
        adjustment = (tone, moment.next.date)
        pause = nil
        // Straight there: the slider itself is the animation.
        if conditions.adjust(tone) == tone { fade?.cancel(); fadeTarget = nil; put(tone) }
        refresh()
    }

    func clearAdjustment() { adjustment = nil; refresh() }

    func nudge(warmth: Double = 0, brightness: Double = 0) {
        let now = current
        adjust(Tone(kelvin: 1e6 / (1e6 / now.kelvin + warmth), brightness: now.brightness + brightness))
    }

    /// Turning these on is when macOS asks, so its question comes as no surprise.
    func setDarkAtSunset(_ on: Bool) async {
        preferences.darkAtSunset = on
        if on { await permissions.ask(.automation) }
    }

    func setBedtimeReminder(_ on: Bool) async {
        preferences.bedtimeReminder = on
        if on { await permissions.ask(.notifications) }
    }

    /// Notices a permission given or taken away, without asking for it.
    func checkPermissions() async { for need in wants { await permissions.check(need) } }

    func rule(for bundleID: String) -> AppRule.Effect? { preferences.rules.first { $0.bundleID == bundleID }?.effect }

    func setRule(_ effect: AppRule.Effect?, bundleID: String, name: String) {
        var rules = preferences.rules.filter { $0.bundleID != bundleID }
        if let effect { rules.append(AppRule(bundleID: bundleID, name: name, effect: effect)) }
        preferences.rules = rules.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    /// Puts the screen back and turns Lantern off, whatever is going on.
    func restoreScreen() {
        endPreview()
        fade?.cancel(); fadeTarget = nil
        shown = .neutral
        adjustment = nil
        screen?.restore()
        setOn(false)
    }

    // MARK: Previews

    /// Shows a phase on the whole screen for a few seconds.
    func preview(_ phase: Phase) {
        guard isWorking else { return }
        stopDayPreview()
        previewPhase = phase
        show(wanted)
        startPreviewTimer()
    }

    private func extendPreview() {
        fade?.cancel(); fadeTarget = nil
        put(wanted)
        startPreviewTimer()
    }

    private func startPreviewTimer() {
        preview?.cancel()
        preview = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.previewLength), tolerance: .zero)
            if !Task.isCancelled { self?.endPreview() }
        }
    }

    func endPreview() {
        preview?.cancel()
        let wasShowing = previewPhase != nil || dayPreviewDate != nil
        previewPhase = nil
        dayPreviewDate = nil
        if wasShowing { refresh() }
    }

    /// Plays the next 24 hours in 12 seconds.
    func previewDay() {
        guard isWorking else { return }
        endPreview()
        fade?.cancel(); fadeTarget = nil
        let schedule = Schedule(preferences.schedule), begin = Date.now, start = ContinuousClock.now
        dayPreviewDate = begin
        preview = Task { [weak self] in
            var near = schedule.starts(around: begin), nearDate = begin
            while !Task.isCancelled {
                let progress = start.duration(to: .now) / .seconds(12)
                guard let self, progress < 1 else { break }
                let date = begin + progress * 86400
                if date.timeIntervalSince(nearDate) > 3600 { near = schedule.starts(around: date); nearDate = date }
                dayPreviewDate = date
                put(schedule.moment(at: date, in: near).tone)
                try? await Task.sleep(for: .milliseconds(16))
            }
            if !Task.isCancelled { self?.endPreview() }
        }
    }

    func toggleDayPreview() { dayPreviewDate == nil ? previewDay() : endPreview() }

    private func stopDayPreview() { if dayPreviewDate != nil { endPreview() } }

    // MARK: Shortcuts

    private func registerShortcuts() {
        guard screen != nil else { return }
        let entries = HotAction.allCases.compactMap { action -> ShortcutHub.Entry? in
            guard let combo = preferences.shortcuts[action.rawValue], combo.isValid else { return nil }
            return .init(combo.keys, title: action.title, onRelease: action == .trueColours ? { [weak self] in self?.peek(false) } : nil) { [weak self] in
                self?.perform(action)
            }
        }
        ShortcutHub.shared.set(entries, for: .tool(.lantern))
    }

    func perform(_ action: HotAction) {
        switch action {
        case .toggle:
            toggle()
            announce(preferences.isOn ? "Lantern is on" : "Lantern is off", .success)
        case .trueColours:
            if wanted == .neutral { announce("Already showing true colours", .info) }
            peek(true)
        case .warmer: nudgeAloud(warmth: 20, limit: "Already at its warmest")
        case .cooler: nudgeAloud(warmth: -20, limit: "Already at its coolest")
        case .dimmer: nudgeAloud(brightness: -0.05, limit: "Already at its dimmest")
        case .brighter: nudgeAloud(brightness: 0.05, limit: "Already at full brightness")
        case .restore:
            restoreScreen()
            announce("Screen restored. Lantern is off.", .success)
        }
    }

    /// A shortcut has no slider to look at, so it says what changed or why nothing did.
    private func nudgeAloud(warmth: Double = 0, brightness: Double = 0, limit: String) {
        guard isWorking else { return announce(preferences.isOn ? statusText : "Lantern is off", .info) }
        func value() -> String { warmth == 0 ? "Dimming \(current.dimmingText)" : "\(current.kelvinText) · \(current.name)" }
        let before = value()
        nudge(warmth: warmth, brightness: brightness)
        if value() == before { announce(limit, .info) } else if conditions.isFullScreen || conditions.rule == .off {
            announce(statusText, .info)
        } else { announce(value(), .success) }
    }

    private func peek(_ on: Bool) {
        guard isPeeking != on else { return }
        isPeeking = on
        if on { stopDayPreview() }
        show(wanted, over: 0.15)
        refresh()
    }

    // MARK: Saving

    private func scheduleSave() {
        guard screen != nil else { return }
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.5))
            if !Task.isCancelled { self?.save() }
        }
    }

    func save() {
        do { try file.save(preferences); saveProblem = nil } catch { saveProblem = error.localizedDescription }
    }

    // MARK: Pictures

    /// Puts the model in a state worth drawing. Only for pictures and tests, which have no screen.
    func pose(frontApp: (String, String)? = nil, displays: [DisplayInfo] = [], refused: Set<HotAction> = [], saveProblem: String? = nil) {
        guard screen == nil else { return }
        self.frontApp = frontApp.map { (bundleID: $0.0, name: $0.1) }
        self.displays = displays
        displayStatus = Dictionary(uniqueKeysWithValues: displays.map { ($0.id, .working) })
        refusedShortcuts = refused
        self.saveProblem = saveProblem
        shown = wanted
    }

    // MARK: Words

    var statusText: String {
        if !preferences.isOn { return "Off" }
        if let previewPhase { return "Previewing \(previewPhase.title). It will reset by itself." }
        if let date = dayPreviewDate { return "Previewing \(date.formatted(date: .omitted, time: .shortened))" }
        if let pause { return "Paused until \(pause.end.formatted(date: .omitted, time: .shortened))" }
        if conditions.isFullScreen { return "Paused for full screen" }
        if let effect = conditions.rule, let name = frontApp?.name {
            return effect == .off ? "Off for \(name)" : "Gentler for \(name)"
        }
        let next = moment.next
        return "\(next.phase == .day ? "Wake" : next.phase.title) \(next.date.formatted(.relative(presentation: .numeric)))"
    }
}
