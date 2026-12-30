import HourglassCore

/// Tells the person that a period has run out.
@MainActor
protocol Alerting: AnyObject {
    /// The timer has started, so an alert will be needed later.
    func prepare()
    func periodEnded(_ end: PeriodEnd)
    /// The person has moved on, so any alert still showing is out of date.
    func clear()
}
