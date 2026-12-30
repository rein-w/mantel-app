/// The simple timer's rules. Like `TimerState`, it has no clock of its own.
public struct Countdown: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case idle
        case running(endsAt: ContinuousClock.Instant)
        case paused(remaining: Duration)
        /// Until the person has seen it.
        case finished
    }

    public private(set) var phase = Phase.idle
    /// The full length, with every minute added since.
    public private(set) var length = Duration.zero
    /// The length it was started with, for starting it again.
    public private(set) var asked = Duration.zero
    public private(set) var name = ""

    public static let longest = Duration.seconds(86_400)
    public static let addition = Duration.seconds(60)

    public init() {}

    /// Picks up one that was saved.
    public init(name: String, length: Duration, asked: Duration, phase: Phase) {
        self.name = name
        self.length = length
        self.asked = asked
        self.phase = phase
    }

    public var isIdle: Bool { phase == .idle }
    public var isFinished: Bool { phase == .finished }
    public var isPaused: Bool { if case .paused = phase { true } else { false } }
    public var isRunning: Bool { if case .running = phase { true } else { false } }

    public func remaining(at now: ContinuousClock.Instant) -> Duration {
        switch phase {
        case .idle, .finished: .zero
        case .running(let endsAt): max(.zero, now.duration(to: endsAt))
        case .paused(let remaining): remaining
        }
    }

    /// How much is done, from 0 to 1.
    public func fraction(at now: ContinuousClock.Instant) -> Double {
        if isFinished { return 1 }
        return isIdle || length <= .zero ? 0 : min(1, max(0, 1 - remaining(at: now) / length))
    }

    public mutating func start(_ length: Duration, name: String, at now: ContinuousClock.Instant) {
        self = Countdown(name: name, length: length, asked: length, phase: .running(endsAt: now.advanced(by: length)))
    }

    public mutating func pauseOrResume(at now: ContinuousClock.Instant) {
        switch phase {
        case .running: phase = .paused(remaining: remaining(at: now))
        case .paused(let remaining): phase = .running(endsAt: now.advanced(by: remaining))
        case .idle, .finished: break
        }
    }

    public func canAdd(at now: ContinuousClock.Instant) -> Bool {
        (isRunning || isPaused) && remaining(at: now) + Self.addition <= Self.longest
    }

    public mutating func add(at now: ContinuousClock.Instant) {
        guard canAdd(at: now) else { return }
        switch phase {
        case .running(let endsAt): phase = .running(endsAt: endsAt.advanced(by: Self.addition))
        case .paused(let remaining): phase = .paused(remaining: remaining + Self.addition)
        case .idle, .finished: return
        }
        length += Self.addition
    }

    public mutating func stop() { self = Countdown() }

    /// Ends one that has reached zero, and gives the moment it did.
    public mutating func settle(at now: ContinuousClock.Instant) -> ContinuousClock.Instant? {
        guard case .running(let endsAt) = phase, now >= endsAt else { return nil }
        phase = .finished
        return endsAt
    }
}

extension Duration {
    /// `MM:SS`, and `H:MM:SS` from an hour.
    public var longClockText: String {
        let total = displayedSeconds
        guard total >= 3600 else { return clockText }
        func pad(_ value: Int64) -> String { value < 10 ? "0\(value)" : "\(value)" }
        return "\(total / 3600):\(pad(total / 60 % 60)):\(pad(total % 60))"
    }

    /// “1 h 30 min”, leaving out what is zero.
    public var lengthText: String {
        let total = displayedSeconds
        let parts = [(total / 3600, "h"), (total / 60 % 60, "min"), (total % 60, "s")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        return parts.isEmpty ? "0 s" : parts.joined(separator: " ")
    }
}
