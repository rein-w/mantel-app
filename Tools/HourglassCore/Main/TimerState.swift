public enum TimerCommand: String, Sendable, CaseIterable {
    case start, toggle, pause, resume, stop, restart, skip, finish, resetCounter
}

public enum Outcome: Sendable, Equatable {
    case changed
    /// The command does nothing in the current state.
    case nothingToDo
    /// The period had already run out, so the command was not passed on to the next one.
    case periodHadEnded
}

/// The timer's rules. It has no clock of its own: every call is given the current time.
public struct TimerState: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case idle
        case running(endsAt: ContinuousClock.Instant)
        case paused(remaining: Duration)
        /// Past zero, counting up until the person finishes. Only with `manualFinish`.
        case overtime(since: ContinuousClock.Instant)
    }

    /// May change at any time. A period already under way keeps its kind and length.
    public var settings: TimerSettings { didSet { dropBreakNoLongerWanted() } }
    public private(set) var period: Period = .session
    /// The current session in the cycle, from 1. During a break, the session just finished,
    /// or 0 if the counter was reset during that break.
    public private(set) var sessionNumber = 1
    public private(set) var phase: Phase = .idle
    /// The full length of the period under way.
    public private(set) var plannedLength: Duration

    public init(settings: TimerSettings = TimerSettings()) {
        self.settings = settings
        plannedLength = settings.length(of: .session)
    }

    public var isPaused: Bool { if case .paused = phase { true } else { false } }

    public func remaining(at now: ContinuousClock.Instant) -> Duration {
        switch phase {
        case .idle: settings.length(of: period)
        case .running(let endsAt): max(.zero, now.duration(to: endsAt))
        case .paused(let remaining): remaining
        case .overtime: .zero
        }
    }

    /// Time past zero.
    public func overtime(at now: ContinuousClock.Instant) -> Duration {
        guard case .overtime(let since) = phase else { return .zero }
        return max(.zero, since.duration(to: now))
    }

    /// Time spent in this period, not counting pauses.
    public func elapsed(at now: ContinuousClock.Instant) -> Duration {
        phase == .idle ? .zero : plannedLength - remaining(at: now) + overtime(at: now)
    }

    /// What follows the current period.
    public var nextPeriod: Period {
        guard period == .session, settings.breaks != .none else { return .session }
        return isLastInCycle && settings.breaks == .shortAndLong ? .longBreak : .shortBreak
    }

    /// Ends a running period that has reached zero, however long ago that was. Only one period ends.
    @discardableResult
    public mutating func settle(at now: ContinuousClock.Instant) -> Bool {
        guard case .running(let endsAt) = phase, now >= endsAt else { return false }
        if settings.manualFinish {
            phase = .overtime(since: endsAt)
        } else {
            moveToNextPeriod(at: now, mayStart: true)
        }
        return true
    }

    public mutating func apply(_ command: TimerCommand, at now: ContinuousClock.Instant) -> Outcome {
        // A press meant for a period that has just ended must not start or skip the next one.
        if settle(at: now) { return .periodHadEnded }

        switch (command, phase) {
        case (.start, .idle), (.toggle, .idle),
             (.restart, .running), (.restart, .paused), (.restart, .overtime):
            plannedLength = settings.length(of: period)
            run(for: plannedLength, from: now)
        case (.start, .paused(let remaining)), (.toggle, .paused(let remaining)), (.resume, .paused(let remaining)):
            run(for: remaining, from: now)
        case (.toggle, .running), (.pause, .running):
            phase = .paused(remaining: remaining(at: now))
        case (.stop, .running), (.stop, .paused), (.stop, .overtime):
            phase = .idle
        case (.finish, .overtime), (.start, .overtime), (.toggle, .overtime):
            moveToNextPeriod(at: now, mayStart: true)
        case (.skip, _):
            // Skipping an idle period never starts anything.
            moveToNextPeriod(at: now, mayStart: phase != .idle)
        case (.resetCounter, _):
            let first = period == .session ? 1 : 0
            if sessionNumber == first { return .nothingToDo }
            sessionNumber = first
        case (.start, .running),
             (.pause, .idle), (.pause, .paused), (.pause, .overtime),
             (.resume, .idle), (.resume, .running), (.resume, .overtime),
             (.stop, .idle), (.restart, .idle),
             (.finish, .idle), (.finish, .running), (.finish, .paused):
            return .nothingToDo
        }
        return .changed
    }

    /// Goes back to an idle first session. Does nothing while a period is under way.
    public mutating func resetWhenInactive() {
        guard phase == .idle else { return }
        period = .session
        sessionNumber = 1
    }

    /// Leaves time the Mac spent asleep out of the count past zero.
    public mutating func leaveOutSleep(from asleep: ContinuousClock.Instant, to awake: ContinuousClock.Instant) {
        guard case .overtime(let since) = phase else { return }
        phase = .overtime(since: since.advanced(by: max(.zero, max(asleep, since).duration(to: awake))))
    }

    private mutating func dropBreakNoLongerWanted() {
        guard phase == .idle else { return }
        switch (period, settings.breaks) {
        case (.shortBreak, .none), (.longBreak, .none): goToNextPeriod()
        case (.longBreak, .shortOnly): period = .shortBreak
        default: break
        }
    }

    private var isLastInCycle: Bool { sessionNumber >= settings.sessionsPerCycle }

    private mutating func run(for length: Duration, from now: ContinuousClock.Instant) {
        phase = .running(endsAt: now.advanced(by: length))
    }

    private mutating func moveToNextPeriod(at now: ContinuousClock.Instant, mayStart: Bool) {
        goToNextPeriod()
        if mayStart, settings.startsByItself(period) {
            plannedLength = settings.length(of: period)
            run(for: plannedLength, from: now)
        }
    }

    private mutating func goToNextPeriod() {
        let next = nextPeriod
        // A long break ends the cycle, even if the cycle was made longer in the meantime.
        if next == .session { sessionNumber = isLastInCycle || period == .longBreak ? 1 : sessionNumber + 1 }
        period = next
        phase = .idle
    }
}
