import Foundation

/// Tells a shake from an ordinary drag: several quick strokes back and forth.
struct Shake {
    static let stroke: CGFloat = 40, turns = 3, within: TimeInterval = 0.8
    private struct Axis {
        var turnedAt: CGFloat?, far: CGFloat = 0, direction: CGFloat = 0, times: [TimeInterval] = []
        mutating func add(_ value: CGFloat, _ time: TimeInterval) -> Bool {
            guard let start = turnedAt else { turnedAt = value; far = value; return false }
            if direction == 0 {
                if abs(value - start) >= Shake.stroke { direction = value > start ? 1 : -1; far = value }
                return false
            }
            if (value - far) * direction > 0 { far = value; return false }
            guard abs(value - far) >= Shake.stroke else { return false }
            // Far enough back the other way to count as a turn.
            direction = -direction; far = value
            times = times.filter { time - $0 <= Shake.within } + [time]
            return times.count >= Shake.turns
        }
    }
    private var x = Axis(), y = Axis()
    mutating func add(_ point: CGPoint, at time: TimeInterval) -> Bool {
        let a = x.add(point.x, time), b = y.add(point.y, time)
        return a || b
    }
}
