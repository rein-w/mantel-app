import CoreGraphics

/// Frames are in Cocoa coordinates: origin at the bottom left, y going up.
public struct Display: Equatable, Sendable {
    public var frame: CGRect
    /// The space windows can use, without the menu bar, Dock or Todo sidebar.
    public var usable: CGRect

    public init(frame: CGRect, usable: CGRect) {
        self.frame = frame
        self.usable = usable
    }
}

extension [Display] {
    /// Left to right, then bottom to top.
    var ordered: [Display] {
        sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
    }

    /// The display holding the whole window, or else the largest part of it.
    public func containing(_ frame: CGRect) -> Display? {
        let candidates = ordered
        if let whole = candidates.first(where: { $0.frame.contains(frame) }) { return whole }
        func overlap(_ display: Display) -> CGFloat {
            let shared = display.frame.intersection(frame)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        return candidates.filter { overlap($0) > 0 }.max { overlap($0) < overlap($1) }
    }

    func neighbours(of display: Display) -> (previous: Display, next: Display)? {
        let all = ordered
        guard all.count > 1, let index = all.firstIndex(of: display) else { return nil }
        return (all[(index + all.count - 1) % all.count], all[(index + 1) % all.count])
    }
}

extension CGRect {
    /// Converts between Cocoa and Accessibility coordinates; the same sum works both ways.
    public func flipped(primaryHeight: CGFloat) -> CGRect {
        CGRect(x: minX, y: primaryHeight - maxY, width: width, height: height)
    }

    /// Some apps settle a point or so away from where they were asked to go.
    func isClose(to other: CGRect, within tolerance: CGFloat = 2) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance
            && abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }

    /// Centred in another frame, keeping its size.
    func centred(in goal: CGRect) -> CGRect {
        var result = self
        result.origin.x = ((goal.width - width) / 2).rounded() + goal.minX
        result.origin.y = ((goal.height - height) / 2).rounded() + goal.minY
        return result
    }

    /// Moved back inside an area, with y going down. If it's too big to fit, its left and top edges stay visible.
    func pulledInside(_ area: CGRect) -> CGRect {
        var result = self
        result.origin.x = Swift.max(area.minX, Swift.min(minX, area.maxX - width))
        result.origin.y = Swift.max(area.minY, Swift.min(minY, area.maxY - height))
        return result
    }
}
