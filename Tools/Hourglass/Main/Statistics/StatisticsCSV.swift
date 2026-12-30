import Foundation
import HourglassCore
import SwiftUI
import UniformTypeIdentifiers

/// Recorded periods as a spreadsheet file.
struct StatisticsCSV: FileDocument {
    static let readableContentTypes = [UTType.commaSeparatedText]
    let text: String

    init(_ entries: [PeriodEntry], timeZone: TimeZone) { text = Self.text(entries, timeZone: timeZone) }

    init(configuration: ReadConfiguration) throws { throw CocoaError(.featureUnsupported) }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }

    static func text(_ entries: [PeriodEntry], timeZone: TimeZone) -> String {
        let time = Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: timeZone)
        let rows = entries.map { entry in
            [
                entry.start.formatted(time), entry.end.formatted(time), entry.kind.title,
                minutes(entry.planned), minutes(entry.elapsed), entry.wasSkipped ? "yes" : "no",
            ]
        }
        let header = ["Start", "End", "Kind", "Planned minutes", "Elapsed minutes", "Skipped"]
        // CRLF is the line ending the CSV standard names, and the one Excel writes.
        return ([header] + rows).map { $0.map(field).joined(separator: ",") + "\r\n" }.joined()
    }

    static func field(_ value: String) -> String {
        guard value.unicodeScalars.contains(where: { ",\"\r\n".unicodeScalars.contains($0) }) else { return value }
        return "\"" + value.replacing("\"", with: "\"\"") + "\""
    }

    /// Up to two decimals, with a point whatever the person's region uses.
    private static func minutes(_ duration: Duration) -> String {
        (duration / .seconds(60)).formatted(
            .number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }
}
