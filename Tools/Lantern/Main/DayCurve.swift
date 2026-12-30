import LanternCore
import SwiftUI

/// The day as a line, from midnight to midnight: high is normal light, low is warm.
struct DayCurve: View {
    var settings: ScheduleSettings
    var now: Date
    var calendar = Calendar.current

    private struct Sample { var x: Double; var tone: Tone }

    var body: some View {
        let schedule = Schedule(settings, calendar: calendar)
        let start = calendar.startOfDay(for: now)
        let length = (calendar.date(byAdding: .day, value: 1, to: start) ?? start + 86400).timeIntervalSince(start)
        let starts = schedule.starts(around: start + length / 2)
        let samples = (0...160).map { i in
            Sample(x: Double(i) / 160, tone: schedule.moment(at: start + length * Double(i) / 160, in: starts).tone)
        }
        let marks = starts.map { (x: $0.date.timeIntervalSince(start) / length, start: $0) }.filter { (0..<1).contains($0.x) }
        let nowX = now.timeIntervalSince(start) / length
        let nowTone = schedule.moment(at: now, in: starts).tone

        Canvas { context, size in
            let area = CGRect(x: 0, y: 8, width: size.width, height: size.height - 28)
            func point(_ x: Double, _ tone: Tone) -> CGPoint {
                CGPoint(x: area.minX + x * area.width, y: area.minY + Self.height(tone) * area.height)
            }
            var line = Path()
            line.addLines(samples.map { point($0.x, $0.tone) })
            var fill = line
            fill.addLine(to: CGPoint(x: area.maxX, y: area.maxY))
            fill.addLine(to: CGPoint(x: area.minX, y: area.maxY))
            fill.closeSubpath()
            let stops = stride(from: 0, to: samples.count, by: 4).map {
                Gradient.Stop(color: Self.tint(samples[$0].tone), location: samples[$0].x)
            }
            let across = GraphicsContext.Shading.linearGradient(
                Gradient(stops: stops), startPoint: CGPoint(x: area.minX, y: 0), endPoint: CGPoint(x: area.maxX, y: 0))
            context.opacity = 0.28
            context.fill(fill, with: across)
            context.opacity = 1
            context.stroke(line, with: across, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))

            var lastEdge = -Double.infinity
            for mark in marks {
                let x = area.minX + mark.x * area.width
                var tick = Path()
                tick.move(to: CGPoint(x: x, y: area.maxY)); tick.addLine(to: CGPoint(x: x, y: area.maxY + 4))
                context.stroke(tick, with: .color(.secondary), lineWidth: 1)
                let label = context.resolve(Text(Self.label(mark.start.phase)).font(.caption2).foregroundStyle(.secondary))
                let width = label.measure(in: size).width
                let left = min(max(x - width / 2, 0), size.width - width)
                guard left > lastEdge + 4 else { continue }
                context.draw(label, at: CGPoint(x: left, y: size.height), anchor: .bottomLeading)
                lastEdge = left + width
            }

            let dot = point(nowX, nowTone)
            context.fill(Path(ellipseIn: CGRect(x: dot.x - 6, y: dot.y - 6, width: 12, height: 12)), with: .color(.white))
            context.fill(Path(ellipseIn: CGRect(x: dot.x - 4, y: dot.y - 4, width: 8, height: 8)), with: .color(Self.tint(nowTone)))
        }
        .accessibilityElement()
        .accessibilityLabel("Today")
        .accessibilityValue(marks.map {
            "\(Self.label($0.start.phase)) at \($0.start.date.formatted(date: .omitted, time: .shortened))"
        }.joined(separator: ", "))
    }

    /// 0 at the top for normal light, 1 at the bottom for the warmest and dimmest.
    private nonisolated static func height(_ tone: Tone) -> Double {
        let warmth = (1e6 / tone.kelvin - 1e6 / 6500) / (1e6 / 1500 - 1e6 / 6500)
        return min(0.96, warmth * 0.8 + (1 - tone.brightness) * 0.3)
    }

    /// Normal light is white, which would vanish on a light panel, so the line is a little stronger.
    private static func tint(_ tone: Tone) -> Color {
        let warmth = min(1, max(0, (1e6 / tone.kelvin - 154) / 400))
        return Color(hue: 0.125 - 0.075 * warmth, saturation: 0.55 + 0.35 * warmth, brightness: 0.98)
    }

    private static func label(_ phase: Phase) -> String {
        switch phase {
        case .day: "Wake"
        case .sunset: "Sunset"
        case .bedtime: "Bed"
        }
    }
}
