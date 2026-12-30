import CoreGraphics

/// Large pictures are read in overlapping tiles: Vision finds nothing in a 5K picture read whole.
public enum TilePlan {
    public static let maxTile = CGSize(width: 1700, height: 1000)
    public static let overlap: CGFloat = 120

    public static func tiles(for size: CGSize) -> [CGRect] {
        func cuts(_ length: CGFloat, _ most: CGFloat) -> [(start: CGFloat, length: CGFloat)] {
            if length <= most { return [(0, length)] }
            let count = ((length - overlap) / (most - overlap)).rounded(.up)
            let step = (length - most) / (count - 1)
            return (0..<Int(count)).map { ((CGFloat($0) * step).rounded(.down), most) }
        }
        return cuts(size.height, maxTile.height).flatMap { y in
            cuts(size.width, maxTile.width).map { x in CGRect(x: x.start, y: y.start, width: x.length, height: y.length) }
        }
    }

    /// Joins results from every tile. Input boxes are relative to their tile.
    public static func merge(_ results: [(tile: CGRect, lines: [TextLine])], imageSize: CGSize) -> [TextLine] {
        var whole: [TextLine] = [], cut: [TextLine] = []
        for (tile, lines) in results {
            for var line in lines {
                let touchesTop = tile.minY > 0 && line.box.minY <= 2
                let touchesBottom = tile.maxY < imageSize.height && line.box.maxY >= tile.height - 2
                line.box = line.box.offsetBy(dx: tile.minX, dy: tile.minY)
                if touchesTop || touchesBottom { cut.append(line) } else { whole.append(line) }
            }
        }
        // A line sliced by a tile's top or bottom edge is whole in the neighbouring tile.
        whole += cut.filter { c in !whole.contains { $0.box.intersects(c.box) } }

        var out: [TextLine] = []
        for line in whole.sorted(by: { $0.box.minX < $1.box.minX }) {
            if let i = out.firstIndex(where: { sameRow($0.box, line.box) && line.box.minX < $0.box.maxX }) {
                if line.box.maxX <= out[i].box.maxX + 4 { continue }
                if line.box.minX <= out[i].box.minX + 4 { out[i] = line; continue }
                if let text = join(out[i].text, line.text) {
                    out[i].text = text; out[i].box = out[i].box.union(line.box); out[i].confidence = min(out[i].confidence, line.confidence)
                    continue
                }
            }
            out.append(line)
        }
        return out
    }

    private static func sameRow(_ a: CGRect, _ b: CGRect) -> Bool {
        min(a.maxY, b.maxY) - max(a.minY, b.minY) > 0.5 * min(a.height, b.height)
    }

    /// Joins on the longest shared run, ignoring up to two damaged characters at each cut edge.
    static func join(_ left: String, _ right: String) -> String? {
        let l = Array(left), r = Array(right)
        var best: (shared: Int, text: String)?
        for dropLeft in 0...2 where l.count > dropLeft {
            for dropRight in 0...2 where r.count > dropRight {
                let a = l.dropLast(dropLeft), b = r.dropFirst(dropRight)
                let shared = stride(from: min(a.count, b.count), through: 2, by: -1).first { a.suffix($0).elementsEqual(b.prefix($0)) }
                if let shared, shared > best?.shared ?? 0 { best = (shared, String(a) + String(b.dropFirst(shared))) }
            }
        }
        return best?.text
    }
}
