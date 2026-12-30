import Foundation
import MantelCore
import Observation

/// The time of day, and a clock that goes on while the Mac sleeps.
struct Time {
    var now: () -> ContinuousClock.Instant = { .now }
    var date: () -> Date = { .now }
    var sleep: (ContinuousClock.Instant) async throws -> Void = { try await Task.sleep(until: $0, clock: .continuous) }
}

/// Keeps the Mac awake until it is stopped, or for a set time. It never starts by itself.
@Observable final class Kettle {
    /// Why it isn't on.
    enum Note { case stoppedByBattery, batteryIsLow, refused }

    /// Minutes.
    static let lengths = [30, 60, 120, 240]
    static let lowBattery = 20
    private static let day = Duration.seconds(86_400), halfHour = Duration.seconds(1800)

    private(set) var isOn = false
    /// The time of day at which it ends, or nil without an end time and while it is off.
    private(set) var end: Date?
    /// Whether a low battery may end it, as no charger is connected. Kept up to date while on.
    private(set) var isOnBattery = false
    private(set) var note: Note?
    /// When `end` was last worked out, so that words such as “tomorrow” can be right.
    private(set) var date: Date
    var keepsScreen: Bool {
        didSet {
            guard keepsScreen != oldValue else { return }
            choices.set(keepsScreen, forKey: "keepsScreen")
            if isOn { ask() }
        }
    }

    @ObservationIgnored private let mac: Mac
    @ObservationIgnored private let clock: Time
    @ObservationIgnored private let choices: SavedChoices
    @ObservationIgnored private var until: ContinuousClock.Instant?
    @ObservationIgnored private var wait: Task<Void, Never>?
    @ObservationIgnored private var letGo: (() -> Void)?
    @ObservationIgnored private var stopWatching: (() -> Void)?
    @ObservationIgnored private var isLocked = false

    init(mac: Mac, clock: Time, choices: SavedChoices) {
        self.mac = mac
        self.clock = clock
        self.choices = choices
        keepsScreen = choices.object(forKey: "keepsScreen") as? Bool ?? true
        date = clock.date()
    }

    isolated deinit { letGo?() }

    /// Seconds. None without an end time.
    var left: Double { until.map { max(0, (clock.now().duration(to: $0)) / .seconds(1)) } ?? 0 }
    /// Never more than 24 hours ahead.
    var canAdd: Bool { end != nil && left <= (Self.day - Self.halfHour) / .seconds(1) }
    var hasBattery: Bool { mac.battery() != nil }
    var sleepIsOff: Bool { mac.sleepIsOff() }

    /// Without minutes it goes on until it is stopped. Also changes from one to the other while on.
    func start(_ minutes: Int?) {
        guard !batteryIsLow else { return end(with: .batteryIsLow) }
        run(until: minutes.map { clock.now() + .seconds($0 * 60) })
    }

    func addHalfHour() {
        guard canAdd, let until else { return }
        run(until: until + Self.halfHour)
    }

    func stop() { end(with: nil) }

    /// Lets go of everything, also of waiting for the charger.
    func close() { end(with: nil) }

    // MARK: Inside

    private var batteryIsLow: Bool { mac.battery().map { !$0.isCharging && $0.percent <= Self.lowBattery } ?? false }

    private func run(until new: ContinuousClock.Instant?) {
        until = new
        note = nil
        guard ask() else { return }
        isOn = true
        showEnd()
        lookAtBattery()
        watch()
        wait?.cancel()
        wait = nil
        guard let new else { return }
        wait = Task { [weak self, clock] in
            // Again if it wakes a moment early, or nothing would ever end it.
            repeat { do { try await clock.sleep(new) } catch { return } } while clock.now() < new
            self?.settle()
        }
    }

    /// Asks macOS for the time that is left. The new request is there before the old one goes, so the Mac can't fall asleep in between.
    @discardableResult private func ask() -> Bool {
        let new = mac.hold(keepsScreen && !isLocked, until == nil ? nil : left.rounded(.up) + 5)
        letGo?()
        letGo = new
        if new == nil { end(with: .refused) }
        return new != nil
    }

    /// True if the time was up.
    @discardableResult private func settle() -> Bool {
        guard isOn, until != nil, left <= 0 else { return false }
        end(with: nil)
        return true
    }

    private func end(with why: Note?) {
        wait?.cancel()
        wait = nil
        letGo?()
        letGo = nil
        until = nil
        isLocked = false
        if end != nil { end = nil }
        if isOn { isOn = false }
        note = why
        // The words about the battery stay until the charger is there.
        if why == .stoppedByBattery || why == .batteryIsLow { watch() } else {
            stopWatching?()
            stopWatching = nil
        }
    }

    private func lookAtBattery() {
        let now = mac.battery().map { !$0.isCharging } ?? false
        if now != isOnBattery { isOnBattery = now }
    }

    private func showEnd() {
        guard until != nil else { end = nil; return }
        date = clock.date()
        // Without the part second, which would make 3:30 pm look like 3:29 pm.
        end = Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate + left).rounded())
    }

    private func watch() {
        guard stopWatching == nil else { return }
        stopWatching = mac.watch { [weak self] in self?.changed($0) }
    }

    private func changed(_ change: MacChange) {
        guard isOn else {
            // Waiting for the charger.
            if !batteryIsLow { end(with: nil) }
            return
        }
        // Whatever happened, the time may be up and the battery low.
        if settle() { return }
        if batteryIsLow { return end(with: .stoppedByBattery) }
        lookAtBattery()
        switch change {
        case .wokeUp: ask()
        case .locked, .unlocked:
            isLocked = change == .locked
            ask()
        case .clock: showEnd()
        case .power: break
        }
    }
}

/// What is said about it, in one place.
struct KettleWords {
    static let job = "Keep the Mac awake"
    static let endless = "Awake until you turn it off"
    /// The battery comes first then, so the row says that instead.
    static let endlessOnBattery = "Awake until \(Kettle.lowBattery)% battery"

    var date: Date, calendar = Calendar.current, locale = Locale.current

    init(date: Date) { self.date = date }

    /// The row has little room, so it leaves a word out when “tomorrow” is needed.
    func until(_ end: Date, inRow: Bool = false) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar)
        style.timeZone = calendar.timeZone
        let time = end.formatted(style)
        if calendar.isDate(end, inSameDayAs: date) { return "Awake until \(time)" }
        return "\(inRow ? "Until" : "Awake until") \(time) tomorrow"
    }

    static func length(_ minutes: Int) -> String { minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h" }
    static func spokenLength(_ minutes: Int) -> String { minutes < 60 ? "\(minutes) minutes" : minutes == 60 ? "1 hour" : "\(minutes / 60) hours" }

    /// “1:59:40”.
    static func left(_ seconds: Double) -> String {
        let all = Int(seconds.rounded(.up)), under = String(format: "%02d", all % 60)
        return all < 3600 ? "\(all / 60):\(under)" : "\(all / 3600):\(String(format: "%02d", all / 60 % 60)):\(under)"
    }

    /// Short enough for the row.
    static func short(_ note: Kettle.Note) -> String {
        switch note {
        case .stoppedByBattery: "Stopped, battery at \(Kettle.lowBattery)%"
        case .batteryIsLow: "Battery low, plug in first"
        case .refused: "macOS didn’t allow it"
        }
    }
}
