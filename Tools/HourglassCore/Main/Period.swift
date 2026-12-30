/// The three kinds of period the timer moves through.
public enum Period: Sendable, Equatable, CaseIterable {
    case session, shortBreak, longBreak

    public var title: String {
        switch self {
        case .session: "Session"
        case .shortBreak: "Short Break"
        case .longBreak: "Long Break"
        }
    }
}

/// Which breaks follow a session.
public enum BreakMode: String, Sendable, Codable, CaseIterable {
    case shortAndLong, shortOnly, none
}

/// The rules the timer runs by.
public struct TimerSettings: Sendable, Equatable {
    public var session: Duration
    public var shortBreak: Duration
    public var longBreak: Duration
    public var sessionsPerCycle: Int
    public var breaks: BreakMode
    public var autoStartSessions: Bool
    public var autoStartBreaks: Bool
    /// At zero, keep counting up until the person finishes the period.
    public var manualFinish: Bool

    public init(
        session: Duration = .seconds(20 * 60),
        shortBreak: Duration = .seconds(60),
        longBreak: Duration = .seconds(15 * 60),
        sessionsPerCycle: Int = 4,
        breaks: BreakMode = .shortAndLong,
        autoStartSessions: Bool = false,
        autoStartBreaks: Bool = false,
        manualFinish: Bool = false
    ) {
        self.session = session
        self.shortBreak = shortBreak
        self.longBreak = longBreak
        self.sessionsPerCycle = sessionsPerCycle
        self.breaks = breaks
        self.autoStartSessions = autoStartSessions
        self.autoStartBreaks = autoStartBreaks
        self.manualFinish = manualFinish
    }

    public func startsByItself(_ period: Period) -> Bool {
        period == .session ? autoStartSessions : autoStartBreaks
    }

    public func length(of period: Period) -> Duration {
        switch period {
        case .session: session
        case .shortBreak: shortBreak
        case .longBreak: longBreak
        }
    }
}

extension Duration {
    /// Seconds left as shown to people: a part second counts as a whole one, so 00:00 is never shown early.
    public var displayedSeconds: Int64 {
        let (seconds, attoseconds) = components
        return max(0, attoseconds > 0 ? seconds + 1 : seconds)
    }

    /// `MM:SS`.
    public var clockText: String {
        let total = displayedSeconds
        func pad(_ value: Int64) -> String { value < 10 ? "0\(value)" : "\(value)" }
        return pad(total / 60) + ":" + pad(total % 60)
    }
}
