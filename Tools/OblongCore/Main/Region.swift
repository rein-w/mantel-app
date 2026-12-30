import CoreGraphics

/// Part of a display, measured in twelfths from its top left corner. Twelfths divide evenly
/// into halves, thirds, fourths and sixths, so every position is a few whole numbers.
public struct Region: Hashable, Codable, Sendable {
    public var left, right, top, bottom: Int

    public init(x: Range<Int> = 0..<12, y: Range<Int> = 0..<12) {
        (left, right, top, bottom) = (x.lowerBound, x.upperBound, y.lowerBound, y.upperBound)
    }

    public static let full = Region()

    /// Neighbouring regions share an edge exactly, so tiled windows leave no hairline gaps.
    public func frame(in area: CGRect, gap: CGFloat = 0) -> CGRect {
        func offset(_ twelfths: Int, _ length: CGFloat) -> CGFloat {
            twelfths == 12 ? length : (length * CGFloat(twelfths) / 12).rounded(.down)
        }
        let minX = area.minX + offset(left, area.width) + (left == 0 ? gap : gap / 2)
        let maxX = area.minX + offset(right, area.width) - (right == 12 ? gap : gap / 2)
        let maxY = area.maxY - offset(top, area.height) - (top == 0 ? gap : gap / 2)
        let minY = area.maxY - offset(bottom, area.height) + (bottom == 12 ? gap : gap / 2)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

extension Action {
    /// The fixed region for this action, or nil if the result depends on the window.
    public func region(portrait: Bool) -> Region? {
        func strip(_ range: Range<Int>) -> Region { portrait ? Region(y: range) : Region(x: range) }
        return switch self {
        case .leftHalf: Region(x: 0..<6)
        case .rightHalf: Region(x: 6..<12)
        case .centerHalf: strip(3..<9)
        case .topHalf: Region(y: 0..<6)
        case .bottomHalf: Region(y: 6..<12)
        case .topLeft: Region(x: 0..<6, y: 0..<6)
        case .topRight: Region(x: 6..<12, y: 0..<6)
        case .bottomLeft: Region(x: 0..<6, y: 6..<12)
        case .bottomRight: Region(x: 6..<12, y: 6..<12)
        case .firstThird: strip(0..<4)
        case .centerThird: strip(4..<8)
        case .lastThird: strip(8..<12)
        case .firstTwoThirds: strip(0..<8)
        case .lastTwoThirds: strip(4..<12)
        case .maximize: .full
        case .firstFourth: strip(0..<3)
        case .secondFourth: strip(3..<6)
        case .thirdFourth: strip(6..<9)
        case .lastFourth: strip(9..<12)
        case .firstThreeFourths: strip(0..<9)
        case .lastThreeFourths: strip(3..<12)
        // Portrait displays hold sixths two across and three down; the centre pair is the middle row.
        case .topLeftSixth: portrait ? Region(x: 0..<6, y: 0..<4) : Region(x: 0..<4, y: 0..<6)
        case .topRightSixth: portrait ? Region(x: 6..<12, y: 0..<4) : Region(x: 8..<12, y: 0..<6)
        case .topCenterSixth: portrait ? Region(x: 0..<6, y: 4..<8) : Region(x: 4..<8, y: 0..<6)
        case .bottomCenterSixth: portrait ? Region(x: 6..<12, y: 4..<8) : Region(x: 4..<8, y: 6..<12)
        case .bottomLeftSixth: portrait ? Region(x: 0..<6, y: 8..<12) : Region(x: 0..<4, y: 6..<12)
        case .bottomRightSixth: portrait ? Region(x: 6..<12, y: 8..<12) : Region(x: 8..<12, y: 6..<12)
        case .almostMaximize, .maximizeHeight, .smaller, .larger, .center, .restore, .nextDisplay, .previousDisplay,
             .moveLeft, .moveRight, .moveUp, .moveDown: nil
        }
    }

    /// Halves and corners at another width or height, for the cycling repeat modes.
    func resized(to size: Int, portrait: Bool) -> Region? {
        switch self {
        case .leftHalf: Region(x: 0..<size)
        case .rightHalf: Region(x: 12 - size..<12)
        case .topHalf: Region(y: 0..<size)
        case .bottomHalf: Region(y: 12 - size..<12)
        case .topLeft: Region(x: 0..<size, y: 0..<6)
        case .topRight: Region(x: 12 - size..<12, y: 0..<6)
        case .bottomLeft: Region(x: 0..<size, y: 6..<12)
        case .bottomRight: Region(x: 12 - size..<12, y: 6..<12)
        case .centerHalf:
            portrait ? Region(y: 6 - size / 2..<6 + size / 2) : Region(x: 6 - size / 2..<6 + size / 2)
        default: nil
        }
    }

    /// Where a third, fourth or sixth goes when the window is already in one of them.
    func next(after previous: Placement, portrait: Bool) -> Region? {
        func region(_ action: Action) -> Region { action.region(portrait: portrait)! }
        guard let own = self.region(portrait: portrait) else { return nil }
        guard let seen = previous.region else { return own }

        /// The region following the current one, or this action's own if it isn't in the list.
        func advance(_ regions: [Region]) -> Region {
            guard let index = regions.firstIndex(of: seen) else { return own }
            return regions[(index + 1) % regions.count]
        }
        /// Cycles through a row. Coming from the opposite action, it skips the end it already sits on.
        func along(_ row: [Action], opposite: Action) -> Region {
            if previous.action == self { return advance(row.map(region)) }
            return previous.action == opposite && seen == own ? region(row[1]) : own
        }
        func reading(backwards: Bool) -> Region {
            guard previous.action == self || seen == own else { return own }
            let order: [Action] = portrait
                ? [.topLeftSixth, .topRightSixth, .topCenterSixth, .bottomCenterSixth, .bottomLeftSixth, .bottomRightSixth]
                : [.topLeftSixth, .topCenterSixth, .topRightSixth, .bottomLeftSixth, .bottomCenterSixth, .bottomRightSixth]
            return advance((backwards ? order.reversed() : order).map(region))
        }

        switch self {
        case .firstThird: return along([.firstThird, .centerThird, .lastThird], opposite: .lastThird)
        case .lastThird: return along([.lastThird, .centerThird, .firstThird], opposite: .firstThird)
        case .firstFourth: return along([.firstFourth, .secondFourth, .thirdFourth, .lastFourth], opposite: .lastFourth)
        case .lastFourth: return along([.lastFourth, .thirdFourth, .secondFourth, .firstFourth], opposite: .firstFourth)
        case .firstTwoThirds: return seen == own ? region(.lastTwoThirds) : own
        case .lastTwoThirds: return seen == own ? region(.firstTwoThirds) : own
        case .firstThreeFourths: return seen == own ? region(.lastThreeFourths) : own
        case .lastThreeFourths: return seen == own ? region(.firstThreeFourths) : own
        case .secondFourth:
            return previous.action == self ? advance([own, region(.lastThreeFourths), region(.centerHalf)]) : own
        case .thirdFourth:
            return previous.action == self ? advance([own, region(.firstThreeFourths), region(.centerHalf)]) : own
        case .topLeftSixth, .bottomLeftSixth: return reading(backwards: false)
        case .topRightSixth, .bottomRightSixth: return reading(backwards: true)
        case .topCenterSixth:
            return advance(portrait
                ? [own, Region(x: 0..<6, y: 4..<12), Region(x: 0..<6, y: 0..<8)]
                : [own, Region(x: 4..<12, y: 0..<6), Region(x: 0..<8, y: 0..<6)])
        case .bottomCenterSixth:
            return advance(portrait
                ? [own, Region(x: 6..<12, y: 4..<12), Region(x: 6..<12, y: 0..<8)]
                : [own, Region(x: 4..<12, y: 6..<12), Region(x: 0..<8, y: 6..<12)])
        default: return own
        }
    }
}
