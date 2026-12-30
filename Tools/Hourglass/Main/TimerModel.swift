import Foundation
import HourglassCore
import Observation

/// Where the model gets the time, so tests can supply their own.
struct TimeSource: Sendable {
    var now: @Sendable () -> ContinuousClock.Instant
    var sleep: @Sendable (_ until: ContinuousClock.Instant) async throws -> Void
    var date: @Sendable () -> Date = { Date() }

    /// Keeps counting while the Mac sleeps.
    static let system = TimeSource(
        now: { ContinuousClock.now },
        sleep: { try await Task.sleep(until: $0, tolerance: .milliseconds(20), clock: .continuous) }
    )
}

/// Keeps a history of periods.
@MainActor
protocol Recording: AnyObject {
    func record(_ activity: ActivityRecord)
}

/// The one owner of the timer. Everything that changes it goes through `send` or a method here.
@MainActor @Observable
final class TimerModel {
    private(set) var state: TimerState
    /// Time as shown, refreshed only when the displayed second changes. `+MM:SS` past zero.
    private(set) var clockText: String
    /// The ending whose next period is still waiting to be started. Shown until then.
    private(set) var waiting: PeriodEnd?

    /// Go back to the first session after 30 minutes without a period under way.
    @ObservationIgnored var resetsAfterInactivity = false { didSet { if oldValue != resetsAfterInactivity { restartInactivityTimer() } } }
    @ObservationIgnored var pausesOnSleep = false
    @ObservationIgnored var resumesOnWake = false

    @ObservationIgnored private let time: TimeSource
    @ObservationIgnored private let alerter: (any Alerting)?
    @ObservationIgnored private let recorder: (any Recording)?
    /// When the period under way was first started.
    @ObservationIgnored private var startedAt: Date?
    /// When a period last ran out. See `endedJustNow`.
    @ObservationIgnored private var endedAt: ContinuousClock.Instant?
    @ObservationIgnored private var pausedBySleep = false
    /// When the Mac went to sleep, until it wakes. Nothing ends in between, although the app may run now and then.
    @ObservationIgnored private var asleepSince: ContinuousClock.Instant?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var inactivityTimer: Task<Void, Never>?

    static let inactivityLimit = Duration.seconds(30 * 60)
    /// Periods skipped sooner than this are not worth keeping.
    static let shortestSkipKept = Duration.seconds(60)
    /// A press this soon after a period ran out was meant for that period.
    static let lateness = Duration.seconds(1)

    init(
        settings: TimerSettings = TimerSettings(), time: TimeSource = .system,
        alerter: (any Alerting)? = nil, recorder: (any Recording)? = nil
    ) {
        self.time = time
        self.alerter = alerter
        self.recorder = recorder
        state = TimerState(settings: settings)
        clockText = settings.length(of: .session).clockText
    }

    /// Whether anything is scheduled. False when idle or paused.
    var isTicking: Bool { ticker != nil }

    var isRunning: Bool { if case .running = state.phase { true } else { false } }
    var isOvertime: Bool { if case .overtime = state.phase { true } else { false } }

    func use(_ settings: TimerSettings) {
        guard settings != state.settings else { return }
        let before = state.period
        state.settings = settings
        // A waiting break that is no longer wanted has gone, and its alert with it.
        if state.period != before { waiting = nil; alerter?.clear() }
        renewWaiting()
        showTime()
    }

    @discardableResult
    func send(_ command: TimerCommand) -> Outcome {
        let now = time.now()
        // A press meant for a period that has just ended must not act on the next one.
        // If macOS never said that it woke, a command shows that it has.
        if endSleep(at: now) || settle(at: now) { afterChange(); return .periodHadEnded }

        let before = state
        let outcome = state.apply(command, at: now)
        guard outcome == .changed else { return outcome }
        if command == .resetCounter { renewWaiting() }
        if command != .resetCounter {
            pausedBySleep = false
            recordIfLeft(before, by: command, at: now)
            waiting = nil
            alerter?.clear()
        }
        if command != .resetCounter { noteStart(resumed: [.start, .toggle, .resume].contains(command) && before.isPaused) }
        afterChange()
        return outcome
    }

    /// Starts the period that followed a given ending, unless the person has already moved on.
    func startNext(after id: PeriodEnd.ID) {
        guard waiting?.id == id else { return }
        if isOvertime { send(.finish) }
        if state.phase == .idle { send(.start) }
    }

    var endedJustNow: Bool { endedAt.map { time.now() < $0.advanced(by: Self.lateness) } ?? false }

    /// What comes next, or its length, may have been changed while it was waiting.
    private func renewWaiting() {
        guard let old = waiting else { return }
        let next = isOvertime ? state.nextPeriod : state.period
        let new = PeriodEnd(id: old.id, finished: old.finished, next: next, nextLength: state.settings.length(of: next))
        if new != old { waiting = new }
    }

    func systemWillSleep() {
        if pausesOnSleep, isRunning {
            // Twice if a period ended at this very moment and the next one started by itself.
            if send(.pause) == .periodHadEnded, isRunning { send(.pause) }
            pausedBySleep = state.isPaused
        }
        asleepSince = time.now()
        ticker?.cancel()
        ticker = nil
    }

    func systemDidWake() {
        guard asleepSince != nil else { return }
        _ = endSleep(at: time.now())
        afterChange()
        guard pausedBySleep else { return }
        pausedBySleep = false
        if resumesOnWake { send(.resume) }
    }

    /// A session past zero was done, so quitting keeps it. One part way through is dropped, as with Stop.
    func appWillQuit() {
        if endSleep(at: time.now()) || settle(at: time.now()) { showTime() }
        if isOvertime { send(.stop) }
    }

    // MARK: Changes

    /// Ends a period that ran out while asleep, once. False if none had.
    private func endSleep(at now: ContinuousClock.Instant) -> Bool {
        guard let slept = asleepSince else { return false }
        asleepSince = nil
        let ended = settle(at: now)
        state.leaveOutSleep(from: slept, to: now)
        return ended
    }

    /// Ends a period that has run out, tells the person and records it. False if none had.
    private func settle(at now: ContinuousClock.Instant) -> Bool {
        let before = state
        guard state.settle(at: now) else { return false }
        let next = before.nextPeriod
        let end = PeriodEnd(
            finished: before.period, next: next, nextLength: before.settings.length(of: next),
            nextStartsByItself: isRunning
        )
        if !isOvertime, case .running(let endsAt) = before.phase { recordCompleted(before, at: endsAt, now: now) }
        noteStart()
        waiting = end.nextStartsByItself ? nil : end
        endedAt = now
        alerter?.clear()
        alerter?.periodEnded(end)
        return true
    }

    private func recordIfLeft(_ before: TimerState, by command: TimerCommand, at now: ContinuousClock.Instant) {
        if case .overtime = before.phase {
            // The full length was done, so it counts however the person leaves it.
            recordCompleted(before, at: now, now: now)
        } else if command == .skip, before.elapsed(at: now) >= Self.shortestSkipKept {
            record(before, at: now, now: now, wasSkipped: true)
        }
    }

    private func recordCompleted(_ before: TimerState, at end: ContinuousClock.Instant, now: ContinuousClock.Instant) {
        record(before, at: end, now: now, wasSkipped: false)
    }

    private func record(_ before: TimerState, at end: ContinuousClock.Instant, now: ContinuousClock.Instant, wasSkipped: Bool) {
        guard let startedAt else { return }
        let ago = end.duration(to: now)
        recorder?.record(ActivityRecord(
            period: before.period, plannedLength: before.plannedLength, elapsed: before.elapsed(at: end),
            startedAt: startedAt, endedAt: time.date().addingTimeInterval(-(ago / .seconds(1))), wasSkipped: wasSkipped
        ))
    }

    /// Notes the wall-clock start of a period, and asks for alerts to be ready.
    private func noteStart(resumed: Bool = false) {
        guard isRunning else {
            if state.phase == .idle { startedAt = nil }
            return
        }
        if !resumed { startedAt = time.date() }
        alerter?.prepare()
    }

    private func afterChange() {
        showTime()
        restartTicker()
        restartInactivityTimer()
    }

    // MARK: Display

    private func showTime() {
        let now = time.now()
        let text = isOvertime
            ? "+" + Duration.seconds(state.overtime(at: now).components.seconds).clockText
            : state.remaining(at: now).clockText
        if text != clockText { clockText = text }
    }

    private func restartTicker() {
        ticker?.cancel()
        ticker = nil
        guard asleepSince == nil, nextDisplayChange() != nil else { return }
        ticker = Task { [weak self, time] in
            while !Task.isCancelled {
                // Refresh before working out the next change, so a late start cannot miss a second.
                self?.tick()
                guard let next = self?.nextDisplayChange() else { break }
                do { try await time.sleep(next) } catch { return }
            }
            if Task.isCancelled { return }
            self?.ticker = nil
        }
    }

    private func tick() {
        if settle(at: time.now()) { restartInactivityTimer() }
        showTime()
    }

    /// When the shown second next changes, or nil if nothing is counting.
    private func nextDisplayChange() -> ContinuousClock.Instant? {
        switch state.phase {
        case .running(let endsAt):
            let shown = state.remaining(at: time.now()).displayedSeconds
            return endsAt.advanced(by: .seconds(-max(0, shown - 1)))
        case .overtime(let since):
            return since.advanced(by: .seconds(state.overtime(at: time.now()).components.seconds + 1))
        case .idle, .paused:
            return nil
        }
    }

    // MARK: Inactivity

    private func restartInactivityTimer() {
        inactivityTimer?.cancel()
        inactivityTimer = nil
        guard resetsAfterInactivity, state.phase == .idle, state.period != .session || state.sessionNumber != 1 else { return }
        let deadline = time.now().advanced(by: Self.inactivityLimit)
        inactivityTimer = Task { [weak self, time] in
            do { try await time.sleep(deadline) } catch { return }
            guard !Task.isCancelled, let self else { return }
            state.resetWhenInactive()
            waiting = nil
            alerter?.clear()
            showTime()
        }
    }
}
