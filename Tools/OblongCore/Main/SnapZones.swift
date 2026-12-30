import CoreGraphics

public struct SnapTarget: Equatable, Sendable {
    public let action: Action
    public let display: Display
}

/// The strips along each display's edges that place a window dropped there.
public enum SnapZones {
    private static let edge: CGFloat = 5
    private static let corner: CGFloat = 25
    /// Near its ends, a side edge gives the top or bottom half.
    private static let sideEnd: CGFloat = 150

    public static func target(at point: CGPoint, among displays: [Display], previous: SnapTarget?) -> SnapTarget? {
        for display in displays {
            if let action = action(at: point, in: display.frame, previous: previous?.action) {
                return SnapTarget(action: action, display: display)
            }
        }
        return nil
    }

    private static func action(at point: CGPoint, in frame: CGRect, previous: Action?) -> Action? {
        // The cursor can sit exactly on the far edge, which CGRect.contains leaves out.
        guard point.x >= frame.minX, point.x <= frame.maxX, point.y >= frame.minY, point.y <= frame.maxY else { return nil }
        let fromLeft = point.x - frame.minX, fromRight = frame.maxX - point.x
        let fromTop = frame.maxY - point.y, fromBottom = point.y - frame.minY
        let landscape = frame.width > frame.height

        for (distance, top, bottom, half) in [(fromLeft, Action.topLeft, Action.bottomLeft, Action.leftHalf),
                                              (fromRight, .topRight, .bottomRight, .rightHalf)] {
            if distance < corner {
                if fromTop <= corner { return top }
                if fromBottom <= corner { return bottom }
            }
            if distance < edge {
                if fromBottom <= sideEnd { return .bottomHalf }
                if fromTop <= sideEnd { return .topHalf }
                return landscape ? half : third(fromTop, of: frame.height, previous: previous)
            }
        }
        if fromTop < edge { return .maximize }
        if fromBottom < edge {
            if landscape { return third(fromLeft, of: frame.width, previous: previous) }
            return fromLeft < frame.width / 2 ? .leftHalf : .rightHalf
        }
        return nil
    }

    /// Sliding from an outer third into the middle selects both of them.
    private static func third(_ distance: CGFloat, of length: CGFloat, previous: Action?) -> Action {
        let size = (length / 3).rounded(.down)
        if distance <= size { return .firstThird }
        if distance > length - size { return .lastThird }
        return switch previous {
        case .firstThird, .firstTwoThirds: .firstTwoThirds
        case .lastThird, .lastTwoThirds: .lastTwoThirds
        default: .centerThird
        }
    }
}
