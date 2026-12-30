import Charts
import FamilyKit
import HourglassCore
import SwiftUI

/// Focus and break time, stacked, for each hour or day.
struct StatisticsChart: View {
    let report: StatisticsReport
    let calendar: Calendar
    @State private var hovered: Int?
    @Environment(\.accessibilityDifferentiateWithoutColor) private var usesPattern

    var body: some View {
        let steps = StatisticsText.axisMinutes(upTo: report.bars.map(\.totals.all).max() ?? .zero)
        let top = steps.last ?? 60
        // Bars are placed by their order rather than by date, so an hour that happens twice gets two.
        Chart {
            ForEach(report.bars) { bar in
                if bar.totals.focus > .zero {
                    mark(bar, "Focus", bar.totals.focus, AnyShapeStyle(SeriesStyle.focus))
                }
                if bar.totals.breaks > .zero {
                    mark(bar, "Breaks", bar.totals.breaks, SeriesStyle.breaks(patterned: usesPattern))
                }
            }
        }
        .chartXScale(domain: report.bars.map { String($0.id) })
        .chartYScale(domain: 0...top)
        .chartXAxis {
            AxisMarks { value in
                AxisValueLabel {
                    if let index = value.as(String.self).flatMap(Int.init), isLabelled(report.bars[index]) {
                        Text(StatisticsText.axisLabel(report.bars[index].interval, span: report.span, calendar: calendar))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(values: steps) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let minutes = value.as(Int.self) { Text(StatisticsText.duration(.seconds(60 * minutes))) }
                }
            }
        }
        .chartOverlay { chart in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(.rect)
                    .onContinuousHover { hover in hovered = bar(at: hover, chart, geometry) }
                    .accessibilityHidden(true)
                if let hovered, report.bars.indices.contains(hovered) { detail(report.bars[hovered], chart, geometry) }
            }
        }
    }

    private func mark(_ bar: StatisticsReport.Bar, _ series: String, _ time: Duration, _ style: AnyShapeStyle) -> some ChartContent {
        BarMark(
            x: .value("Time", String(bar.id)), y: .value("Minutes", time / .seconds(60)),
            width: report.span == .day ? .ratio(0.7) : .fixed(24)
        )
        .foregroundStyle(style)
        .cornerRadius(2)
        .opacity(hovered == nil || hovered == bar.id ? 1 : 0.5)
        .accessibilityLabel("\(StatisticsText.barTitle(bar.interval, span: report.span, calendar: calendar)), \(series)")
        .accessibilityValue(StatisticsText.spokenDuration(time, locale: calendar.locale ?? .autoupdatingCurrent))
    }

    /// Every day, or every third hour.
    private func isLabelled(_ bar: StatisticsReport.Bar) -> Bool {
        report.span == .week || calendar.component(.hour, from: bar.interval.start) % 3 == 0
    }

    /// Beside the bar, on the side with more room, so the bar itself stays in view.
    @ViewBuilder
    private func detail(_ bar: StatisticsReport.Bar, _ chart: ChartProxy, _ geometry: GeometryProxy) -> some View {
        if let plot = chart.plotFrame, let position = chart.position(forX: String(bar.id)) {
            let x = geometry[plot].minX + position
            let isOnRight = x < geometry.size.width / 2
            BarDetail(bar: bar, span: report.span, calendar: calendar)
                .frame(width: max(0, (isOnRight ? geometry.size.width - x : x) - 20), alignment: isOnRight ? .leading : .trailing)
                .offset(x: isOnRight ? x + 20 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func bar(at hover: HoverPhase, _ chart: ChartProxy, _ geometry: GeometryProxy) -> Int? {
        guard case .active(let point) = hover, let plot = chart.plotFrame,
              let index = chart.value(atX: point.x - geometry[plot].minX, as: String.self).flatMap(Int.init) else { return nil }
        return report.bars.indices.contains(index) && report.bars[index].totals.all > .zero ? index : nil
    }
}

/// The exact figures of the bar under the pointer.
private struct BarDetail: View {
    let bar: StatisticsReport.Bar
    let span: StatisticsSpan
    let calendar: Calendar

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(StatisticsText.barTitle(bar.interval, span: span, calendar: calendar)).foregroundStyle(.secondary)
            Text("Focus: \(StatisticsText.duration(bar.totals.focus))")
            Text("Breaks: \(StatisticsText.duration(bar.totals.breaks))")
            Text("\(StatisticsText.sessions(bar.totals.sessionsCompleted)) completed")
        }
        .font(.subheadline)
        .fixedSize()
        .padding(8)
        .background(.background, in: .rect(cornerRadius: Corner.small))
        .overlay { RoundedRectangle(cornerRadius: Corner.small).strokeBorder(.separator) }
    }
}

/// How focus and breaks look, in the chart and beside the totals that name them.
enum SeriesStyle {
    static let focus = Palette.highlight.color

    /// Striped when the person asks the system not to rely on colour.
    static func breaks(patterned: Bool) -> AnyShapeStyle {
        guard patterned else { return AnyShapeStyle(Palette.breaks.color) }
        let stripes = Image(size: CGSize(width: 6, height: 6)) { context in
            context.fill(Path(CGRect(x: 0, y: 0, width: 6, height: 4)), with: .color(Palette.breaks.color))
        }
        return AnyShapeStyle(ImagePaint(image: stripes))
    }
}
