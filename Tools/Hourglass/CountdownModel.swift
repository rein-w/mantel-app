import Foundation
import HourglassCore
import Observation

/// Tells the person that the simple timer has ended.
@MainActor
protocol CountdownAlerting: AnyObject {
    /// It has started, so an alert will be needed later.
    func prepare()
    func countdownEnded(_ id: UUID, title: String, message: String)
    func clearCountdown(_ id: UUID)
}

/// The one owner of the simple timer. It knows nothing of the Pomodoro.
@MainActor @Observable
final class CountdownModel {
    private(set) var state = Countdown()
    /// Refreshed only when the shown second changes.
    private(set) var clockText = Duration.zero.longClockText
    /// When it ends, or ended, by the clock on the wall. Nil while paused.
    private(set) var endDate: Date?
    /// The last lengths, the newest first.
    private(set) var recent = CountdownModel.firstLengths
    /// What is in the field. Kept here, so that looking elsewhere doesn't lose it.
    var typed = ""

    static let firstLengths: [Duration] = [.seconds(300), .seconds(600), .seconds(1800)]
    /// Later than this, the alert says how long ago it ended.
    static let late = 60.0

    @ObservationIgnored private let time: TimeSource
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private weak var alerter: (any CountdownAlerting)?
    /// A new one for every start.
    @ObservationIgnored private var id = UUID()
    @ObservationIgnored private var endedAt: ContinuousClock.Instant?
    @ObservationIgnored private var answeredAt: ContinuousClock.Instant?
    @ObservationIgnored private var isAsleep = false
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var clockWatcher: Task<Void, Never>?

    /// `file` is nil to keep nothing.
    init(file: URL?, time: TimeSource = .system, alerter: (any CountdownAlerting)? = nil) {
        self.file = file
        self.time = time
        self.alerter = alerter
    }

    var now: ContinuousClock.Instant { time.now() }
    var date: Date { time.date() }
    var canAdd: Bool { state.canAdd(at: now) }

    /// The time in the field, as it would be started now.
    func read(_ text: String) -> TypedTime? { TypedTime(text, now: date, calendar: .current) }

    // MARK: What the person does

    /// Starts what is in the field. False if it can't be read.
    @discardableResult
    func startTyped() -> Bool {
        guard state.isIdle, let entry = read(typed) else { return false }
        // “3pm” is not a length to offer again.
        if !entry.isClockTime { remember(entry.length) }
        start(entry.length, name: entry.name)
        return true
    }

    func start(recent length: Duration) {
        guard state.isIdle else { return }
        remember(length)
        start(length, name: "")
    }

    /// Pause, Resume or Done, whichever it is now.
    func pressMain() {
        if state.isFinished { return done() }
        change { $0.pauseOrResume(at: $1) }
    }

    func addMinute() { change { $0.add(at: $1) } }
    func stop() { change { countdown, _ in countdown.stop() } }
    func done() { change { countdown, _ in if countdown.isFinished { countdown.stop() } } }
    func again() {
        if settle() { return afterChange() }
        guard state.isFinished, !endedJustNow else { return }
        start(state.asked, name: state.name)
    }

    private func start(_ length: Duration, name: String) {
        guard !endedJustNow else { return }
        isAsleep = false
        alerter?.clearCountdown(id)
        id = UUID()
        typed = ""
        state.start(length, name: name, at: now)
        alerter?.prepare()
        afterChange()
    }

    /// A press this soon after the end was meant for the time that was still running.
    private var endedJustNow: Bool { endedAt.map { now < $0.advanced(by: TimerModel.lateness) } ?? false }

    /// The button that said Done now works the Pomodoro, which the second click of a double-click must not do.
    var answeredJustNow: Bool { answeredAt.map { now < $0.advanced(by: .milliseconds(500)) } ?? false }

    private func change(_ body: (inout Countdown, ContinuousClock.Instant) -> Void) {
        // A press shows that the Mac is awake, even if macOS never said so.
        isAsleep = false
        if settle() { return afterChange() }
        guard !endedJustNow else { return }
        let before = state
        body(&state, now)
        guard state != before else { return }
        if before.isFinished { alerter?.clearCountdown(id); answeredAt = now }
        afterChange()
    }

    private func remember(_ length: Duration) {
        recent = Array(([length] + recent.filter { $0 != length }).prefix(3))
    }

    // MARK: Sleep and the clock

    func systemWillSleep() {
        isAsleep = true
        ticker?.cancel()
        ticker = nil
    }

    func systemDidWake() {
        guard isAsleep else { return }
        isAsleep = false
        settle()
        afterChange()
    }

    /// Stops counting, for when Hourglass closes. What was saved stays.
    func close() {
        ticker?.cancel()
        clockWatcher?.cancel()
        ticker = nil
        isAsleep = true
    }

    /// For when Hourglass is switched off: nothing is left to go on.
    func forget() {
        state.stop()
        endedAt = nil
        afterChange()
    }

    /// The Mac's clock was set, so the same moment now has another name.
    private func watchClock() {
        guard clockWatcher == nil else { return }
        clockWatcher = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .NSSystemClockDidChange).map({ _ in () }) { self?.clockWasSet() }
        }
    }

    func clockWasSet() { if state.isRunning { afterChange() } }

    // MARK: Changes

    /// Ends it if its time is up, once, and says so.
    @discardableResult
    private func settle() -> Bool {
        let now = now
        guard !isAsleep, let end = state.settle(at: now) else { return false }
        endedAt = now
        let ago = end.duration(to: now) / .seconds(1)
        endDate = (date - ago).wholeSecond
        tell(ago: ago)
        return true
    }

    private func tell(ago: Double) {
        alerter?.countdownEnded(id, title: words.done, message: ago < Self.late ? words.ended(endDate) : words.endedAgo(ago))
    }

    private func afterChange() {
        switch state.phase {
        case .running: endDate = (date + state.remaining(at: now) / .seconds(1)).wholeSecond
        case .idle, .paused: endDate = nil
        case .finished: break
        }
        showTime()
        restartTicker()
        save()
    }

    private func showTime() {
        let text = state.remaining(at: now).longClockText
        if text != clockText { clockText = text }
    }

    private func restartTicker() {
        ticker?.cancel()
        ticker = nil
        guard !isAsleep, state.isRunning else { return }
        ticker = Task { [weak self, time] in
            while !Task.isCancelled {
                // Refresh before working out the next change, so a late start cannot miss a second.
                self?.tick()
                guard let next = self?.nextDisplayChange() else { return }
                do { try await time.sleep(next) } catch { return }
            }
        }
    }

    private func tick() {
        // The ticker sees by itself that there is nothing left to count.
        if settle() { save() }
        showTime()
    }

    private func nextDisplayChange() -> ContinuousClock.Instant? {
        guard case .running(let endsAt) = state.phase else { return nil }
        return endsAt.advanced(by: .seconds(-max(0, state.remaining(at: now).displayedSeconds - 1)))
    }

    // MARK: Saving

    private struct Saved: Codable {
        struct Timer: Codable {
            var name: String, length: Double, asked: Double
            /// One of these three.
            var endsAt: Date?, remaining: Double?, endedAt: Date?
        }
        var timer: Timer?
        var recent: [Double]?
    }

    private func save() {
        guard let file else { return }
        var saved = Saved(recent: recent.map { $0 / .seconds(1) })
        if !state.isIdle {
            saved.timer = .init(name: state.name, length: state.length / .seconds(1), asked: state.asked / .seconds(1),
                                endsAt: state.isRunning ? endDate : nil, remaining: state.isPaused ? state.remaining(at: now) / .seconds(1) : nil,
                                endedAt: state.isFinished ? endDate : nil)
        }
        do { try JSONEncoder().encode(saved).write(to: file, options: .atomic) } catch { NSLog("Hourglass: couldn’t save the timer: %@", error.localizedDescription) }
    }

    /// Picks up where the last one left off. If that ended meanwhile, says so once.
    func open() {
        watchClock()
        guard let file, let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        // A little over 24 hours, for a time of day when the clocks go back.
        func length(_ seconds: Double?) -> Duration? { seconds.flatMap { $0 > 0 && $0 < 100_000 ? .seconds($0) : nil } }
        let lengths = (saved.recent ?? []).compactMap(length)
        if !lengths.isEmpty { recent = Array(lengths.prefix(3)) }
        guard let timer = saved.timer, let full = length(timer.length), let asked = length(timer.asked) else { return }
        func pickUp(_ phase: Countdown.Phase) { state = Countdown(name: timer.name, length: full, asked: asked, phase: phase) }
        if let endsAt = timer.endsAt {
            let left = endsAt.timeIntervalSince(date)
            // The clock may have been set back while Mantel was closed.
            pickUp(.running(endsAt: now.advanced(by: .seconds(min(left, timer.length)))))
            if !settle() { alerter?.prepare() }
        } else if let left = length(timer.remaining) {
            pickUp(.paused(remaining: min(left, full)))
        } else if let endedAt = timer.endedAt {
            pickUp(.finished)
            endDate = endedAt
        }
        afterChange()
    }
}

private extension Date {
    /// Without the part second, which would make 3:00 pm look like 2:59 pm.
    var wholeSecond: Date { Date(timeIntervalSinceReferenceDate: timeIntervalSinceReferenceDate.rounded()) }
}
