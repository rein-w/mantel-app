import AppKit
import Combine
import FamilyKit
import HourglassCore
import SwiftUI

struct StatisticsView: View {
    let app: AppModel
    private let calendar: Calendar
    @State private var position: StatisticsPosition
    @State private var export: StatisticsCSV?
    @State private var isExporting = false
    @State private var isConfirmingReset = false
    /// Counted once per click, because the alert's text is worked out on every redraw.
    @State private var countToReset = 0
    @State private var exportError: String?
    @Environment(\.accessibilityDifferentiateWithoutColor) private var usesPattern

    init(app: AppModel, calendar: Calendar = .autoupdatingCurrent, position: StatisticsPosition = StatisticsPosition(now: Date())) {
        self.app = app
        self.calendar = calendar
        _position = State(initialValue: position)
    }

    private var store: StatisticsStore { app.statistics }

    var body: some View {
        @Bindable var preferences = app.preferences
        let report = store.report(
            position.span, containing: position.date, completedOnly: preferences.current.showCompletedOnly, calendar: calendar)
        let hasHistory = store.hasHistory

        VStack(alignment: .leading, spacing: Space.l) {
            if let problem = store.problem {
                NoticeBar(problem.message, kind: .failure) {
                    if problem == .cannotOpen, let file = store.file {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    }
                }
            }
            navigation
            if report.isEmpty {
                emptyState(report, hasHistory: hasHistory)
            } else {
                totals(report.totals)
                StatisticsChart(report: report, calendar: calendar)
                    .id(report.interval)
                    .frame(minHeight: 140)
            }
            HStack(spacing: Space.s) {
                Toggle("Completed only", isOn: $preferences.current.showCompletedOnly)
                    .toggleStyle(.switch)
                    .help("Leave out sessions and breaks you skipped")
                Spacer()
                Button("Export…") {
                    export = store.csv()
                    isExporting = true
                }
                .controlSize(.large)
                .help("Save every session and break as a CSV file")
                DeleteButton("Delete Statistics…") {
                    countToReset = store.count
                    isConfirmingReset = true
                }
                // Its crimson does not dim by itself.
                .opacity(hasHistory ? 1 : 0.5)
            }
            .disabled(!hasHistory)
        }
        .padding(Space.xl)
        .frame(minWidth: 560, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity)
        .familyTint()
        .onReceive(Self.dateChanges) { _ in position.now = Date() }
        .fileExporter(
            isPresented: $isExporting, document: export, contentType: .commaSeparatedText,
            defaultFilename: "Hourglass statistics"
        ) { result in
            export = nil
            if case .failure(let error) = result { exportError = error.localizedDescription }
        }
        .alert("Couldn’t export your statistics", isPresented: Binding { exportError != nil } set: { if !$0 { exportError = nil } }) {
        } message: {
            Text(exportError ?? "")
        }
        .sheet(isPresented: $isConfirmingReset) {
            DeleteStatisticsSheet(
                warning: StatisticsText.resetWarning(count: countToReset, fileIsUnreadable: store.problem == .cannotOpen),
                delete: store.reset
            )
        }
    }

    /// The clock and time zone can also move the day, and may do so while the window is open.
    private static let dateChanges = Publishers.MergeMany(
        [.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange, NSLocale.currentLocaleDidChangeNotification,
         NSWindow.didBecomeKeyNotification]
            .map { NotificationCenter.default.publisher(for: $0) }
    ).receive(on: DispatchQueue.main)

    private var navigation: some View {
        HStack(spacing: Space.m) {
            Text(StatisticsText.title(position.interval(calendar), span: position.span, calendar: calendar))
                .font(.title2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Picker("Show", selection: $position.span) {
                Text("Day").tag(StatisticsSpan.day)
                Text("Week").tag(StatisticsSpan.week)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            HStack(spacing: Space.s) {
                Button("Previous \(position.span.rawValue)", systemImage: "chevron.left") { position.goBack(calendar) }
                    .labelStyle(.iconOnly)
                    .help("Previous \(position.span.rawValue) ⌘[")
                    .keyboardShortcut("[")
                Button("Today") { position.goToToday() }
                    .disabled(position.isCurrent(calendar))
                    .keyboardShortcut("t")
                Button("Next \(position.span.rawValue)", systemImage: "chevron.right") { position.goForward(calendar) }
                    .labelStyle(.iconOnly)
                    .help("Next \(position.span.rawValue) ⌘]")
                    .disabled(position.isCurrent(calendar))
                    .keyboardShortcut("]")
            }
        }
    }

    /// The first two also name the colours in the chart.
    private func totals(_ totals: StatisticsReport.Totals) -> some View {
        let locale = calendar.locale ?? .autoupdatingCurrent
        return HStack(alignment: .top, spacing: Space.xxl) {
            Total(name: "Focus", value: StatisticsText.duration(totals.focus),
                  spoken: StatisticsText.spokenDuration(totals.focus, locale: locale), style: AnyShapeStyle(SeriesStyle.focus))
            Total(name: "Breaks", value: StatisticsText.duration(totals.breaks),
                  spoken: StatisticsText.spokenDuration(totals.breaks, locale: locale), style: SeriesStyle.breaks(patterned: usesPattern))
            Total(name: "Sessions completed", value: "\(totals.sessionsCompleted)", spoken: "\(totals.sessionsCompleted)", style: nil)
        }
    }

    @ViewBuilder
    private func emptyState(_ report: StatisticsReport, hasHistory: Bool) -> some View {
        let message = StatisticsText.emptyMessage(
            span: position.span, isCurrent: position.isCurrent(calendar), allSkipped: report.hiddenCount > 0)
        if report.hiddenCount > 0 {
            EmptyState(message, button: "Show Skipped") { app.preferences.current.showCompletedOnly = false }
        } else if hasHistory {
            EmptyState(message)
        } else {
            EmptyState("Your focus and break time appears here after your first session.", picture: "AppIcon")
        }
    }
}

/// The last step before deleting for good. Return does nothing here, so it cannot happen by accident.
struct DeleteStatisticsSheet: View {
    let warning: String
    let delete: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Delete your statistics?").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(warning).fixedSize(horizontal: false, vertical: true)
            }
            ButtonRow {
                NeutralButton("Cancel", cancels: true) { dismiss() }
                DeleteButton("Delete Statistics", confirms: true) {
                    dismiss()
                    delete()
                }
            }
        }
        .padding(Space.xl)
        .frame(width: Measure.sheetWidth)
        .familyTint()
    }
}

private struct Total: View {
    let name: String
    let value: String
    let spoken: String
    let style: AnyShapeStyle?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.s) {
                if let style { RoundedRectangle(cornerRadius: 2).fill(style).frame(width: 10, height: 10) }
                Text(name).foregroundStyle(.secondary)
            }
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(spoken)
    }
}
