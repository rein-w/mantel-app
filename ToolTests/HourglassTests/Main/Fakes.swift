import Foundation
import HourglassCore
import Synchronization
@testable import Hourglass

/// A clock that moves only when told to.
final class FakeTime: Sendable {
    let start = Date(timeIntervalSinceReferenceDate: 0)
    private let origin: ContinuousClock.Instant
    private let current: Mutex<ContinuousClock.Instant>
    private let sleepers = Mutex(0)

    /// `ago` starts it in the past, for views that also read the real clock.
    init(ago: Double = 0) {
        origin = ContinuousClock.now.advanced(by: .seconds(-ago))
        current = Mutex(origin)
    }

    /// Wake-ups currently waiting.
    var sleeping: Int { sleepers.withLock { $0 } }

    var source: TimeSource {
        TimeSource(
            now: { self.current.withLock { $0 } },
            sleep: { until in
                self.sleepers.withLock { $0 += 1 }
                defer { self.sleepers.withLock { $0 -= 1 } }
                while self.current.withLock({ $0 }) < until {
                    try Task.checkCancellation()
                    await Task.yield()
                }
            },
            date: { self.start.addingTimeInterval(self.current.withLock { self.origin.duration(to: $0) } / .seconds(1)) }
        )
    }

    func advance(_ seconds: Double) { current.withLock { $0 = $0.advanced(by: .seconds(seconds)) } }
}

@MainActor
final class FakeAlerter: Alerting {
    private(set) var prepared = 0
    private(set) var ends: [PeriodEnd] = []
    private(set) var cleared = 0

    func prepare() { prepared += 1 }
    func periodEnded(_ end: PeriodEnd) { ends.append(end) }
    func clear() { cleared += 1 }
}

@MainActor
final class FakeRecorder: Recording {
    private(set) var records: [ActivityRecord] = []
    func record(_ activity: ActivityRecord) { records.append(activity) }
}

@MainActor
func eventually(_ condition: () -> Bool) async {
    for _ in 0..<100_000 where !condition() { await Task.yield() }
}
