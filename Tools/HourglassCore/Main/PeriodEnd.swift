import Foundation

/// A period that ran out by itself, and what is waiting next.
public struct PeriodEnd: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let finished: Period
    public let next: Period
    public let nextLength: Duration
    /// The next period has started without waiting for the person.
    public let nextStartsByItself: Bool

    public init(id: UUID = UUID(), finished: Period, next: Period, nextLength: Duration, nextStartsByItself: Bool = false) {
        self.id = id
        self.finished = finished
        self.next = next
        self.nextLength = nextLength
        self.nextStartsByItself = nextStartsByItself
    }

    public var title: String { finished == .session ? "Session finished" : "Break finished" }

    public var message: String {
        let minutes = nextLength.components.seconds / 60
        let name = switch next {
        case .session: "session"
        case .shortBreak: "break"
        case .longBreak: "long break"
        }
        if nextStartsByItself { return "Your \(minutes)-minute \(name) has started." }
        return next == .session ? "Ready for a \(minutes)-minute session." : "Time for a \(minutes)-minute \(name)."
    }

    /// The button that starts what is waiting, or nil when it has already started.
    public var startTitle: String? {
        if nextStartsByItself { return nil }
        return next == .session ? "Start Session" : "Start Break"
    }
}
