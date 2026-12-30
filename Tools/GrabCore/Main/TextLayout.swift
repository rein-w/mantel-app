import CoreGraphics
import Foundation

/// Turns recognised lines and their positions into the text to copy.
public enum TextLayout {
    public static func text(lines: [TextLine], codes: [String], options: ReadOptions) -> String {
        let rows = rows(of: lines)
        let body = options.codeMode ? code(rows) : prose(rows, keepLineBreaks: options.keepLineBreaks)
        return ([body] + codes).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private typealias Row = [TextLine]
    private struct Piece { var text: String; var paragraph = false; var tableRow = false }

    /// Lines sharing at least half their height are one row, sorted left to right.
    private static func rows(of lines: [TextLine]) -> [Row] {
        var rows: [Row] = []
        for line in lines.sorted(by: { $0.box.midY < $1.box.midY }) {
            if let first = rows.last?.first,
               min(first.box.maxY, line.box.maxY) - max(first.box.minY, line.box.minY) >= 0.5 * min(first.box.height, line.box.height) {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX } }
    }

    // MARK: Code

    private static func code(_ rows: [Row]) -> String {
        let lines = rows.flatMap { $0 }
        let left = lines.map(\.box.minX).min() ?? 0
        let character = median(lines.filter { !$0.text.isEmpty }.map { $0.box.width / CGFloat($0.text.count) })
        return rows.map { row in
            let indent = character > 0 ? Int(((row[0].box.minX - left) / character).rounded()) : 0
            return String(repeating: " ", count: indent) + row.map(\.text).joined(separator: " ")
        }.joined(separator: "\n")
    }

    // MARK: Prose, columns and tables

    private static func prose(_ rows: [Row], keepLineBreaks: Bool) -> String {
        let height = median(rows.flatMap { $0 }.map(\.box.height))
        var pieces: [Piece] = [], lastCenter: CGFloat?
        for block in blocks(rows, gutter: height) {
            var new = Self.pieces(of: block, gutter: height)
            if let lastCenter, center(block[0]) - lastCenter > wideGap * height { new[0].paragraph = true }
            lastCenter = center(block.last!)
            pieces += new
        }
        var out = ""
        for (i, piece) in pieces.enumerated() {
            if i > 0 {
                if piece.paragraph { out += "\n\n" }
                else if keepLineBreaks || piece.tableRow || pieces[i - 1].tableRow { out += "\n" }
                else if !(isCJK(out.last) && isCJK(piece.text.first)) { out += " " }
            }
            out += piece.text
        }
        return out
    }

    /// Horizontal extents after merging anything closer together than a gutter.
    private static func spans(_ rows: [Row], gutter: CGFloat) -> [ClosedRange<CGFloat>] {
        var out: [ClosedRange<CGFloat>] = []
        for box in rows.flatMap({ $0 }).map(\.box).sorted(by: { $0.minX < $1.minX }) {
            if let last = out.last, box.minX - last.upperBound < gutter {
                out[out.count - 1] = last.lowerBound...max(last.upperBound, box.maxX)
            } else {
                out.append(box.minX...box.maxX)
            }
        }
        return out
    }

    /// Groups rows so that a line running across a gutter starts a new block.
    private static func blocks(_ rows: [Row], gutter: CGFloat) -> [[Row]] {
        var out: [[Row]] = []
        for row in rows {
            guard let block = out.last else { out.append([row]); continue }
            let isSplit = spans(block, gutter: gutter).count > 1 || spans([row], gutter: gutter).count > 1
            if isSplit && spans(block + [row], gutter: gutter).count == 1 { out.append([row]) } else { out[out.count - 1].append(row) }
        }
        return out
    }

    private static func pieces(of block: [Row], gutter: CGFloat) -> [Piece] {
        let columns = spans(block, gutter: gutter)
        let cells = block.map { row in columns.map { c in row.filter { c.contains($0.box.midX) } } }
        guard columns.count > 1, cells.filter({ $0.filter { !$0.isEmpty }.count > 1 }).count > 1 else { return lines(block, gutter: gutter) }

        let words = columns.indices.map { c in
            median(cells.map { $0[c] }.filter { !$0.isEmpty }.map { CGFloat(joined($0).split(separator: " ").count) })
        }
        if columns.count > 2 || words.contains(where: { $0 <= 2 }) {
            return cells.map { Piece(text: $0.map(joined).joined(separator: "\t"), tableRow: true) }
        }
        return columns.indices.flatMap { c in lines(cells.map { $0[c] }.filter { !$0.isEmpty }, gutter: gutter) }
    }

    /// Lines this many heights apart are separate paragraphs, however the rest is spaced.
    private static let wideGap: CGFloat = 2.2

    /// One piece per row. A paragraph starts where lines are clearly further apart than usual.
    private static func lines(_ rows: [Row], gutter height: CGFloat) -> [Piece] {
        let steps = zip(rows, rows.dropFirst()).map { center($1) - center($0) }
        let usual = steps.isEmpty ? 0 : steps.sorted()[steps.count / 4]
        return rows.enumerated().map { i, row in
            let step = i == 0 ? 0 : steps[i - 1]
            return Piece(text: joined(row), paragraph: step > wideGap * height || step > 1.4 * usual)
        }
    }

    private static func center(_ row: Row) -> CGFloat { median(row.map(\.box.midY)) }

    private static func joined(_ row: Row) -> String { row.map(\.text).joined(separator: " ") }

    private static func isCJK(_ c: Character?) -> Bool {
        guard let v = c?.unicodeScalars.first?.value else { return false }
        return (0x3000...0x30FF).contains(v) || (0x3400...0x9FFF).contains(v) || (0xF900...0xFAFF).contains(v) || (0xFF00...0xFFEF).contains(v)
    }
}
