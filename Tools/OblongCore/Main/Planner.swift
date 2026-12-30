import CoreGraphics

public enum RepeatMode: Int, Codable, CaseIterable, Sendable {
    case cycleSizes = 0, adjacentDisplay = 1, nothing = 2, adjacentDisplayAndCycle = 3, cycleDisplays = 4

    var cyclesSizes: Bool { self == .cycleSizes || self == .adjacentDisplayAndCycle }
    var crossesDisplays: Bool { self == .adjacentDisplay || self == .adjacentDisplayAndCycle }
}

/// What Oblong last did to a window.
public struct Placement: Equatable, Sendable {
    public var action: Action
    /// Set for thirds, fourths and sixths, whose next step depends on where the window is.
    public var region: Region?
    public var count: Int
}

public struct Plan: Equatable, Sendable {
    public var frame: CGRect
    public var display: Display
    public var placement: Placement
}

/// Works out where a window should go. It never talks to macOS, so it can be tested alone.
public struct Planner: Sendable {
    public var repeatMode: RepeatMode
    public var gap: CGFloat

    private static let sizeStep: CGFloat = 30
    private static let smallestShare: CGFloat = 0.25
    private static let almostMaximizeShare: CGFloat = 0.9

    public init(repeatMode: RepeatMode, gap: CGFloat = 0) {
        self.repeatMode = repeatMode
        self.gap = gap
    }

    /// `previous` is nil if the window has moved since Oblong last placed it.
    /// Returns nil when there is nowhere to go, such as the next display with only one connected.
    public func plan(_ action: Action, window: CGRect, on display: Display, among displays: [Display],
                     previous: Placement?) -> Plan? {
        var action = action, display = display, previous = previous
        let repeated = previous?.action == action
        let neighbours = displays.neighbours(of: display)

        if let neighbours {
            switch action {
            case .leftHalf where repeated && repeatMode.crossesDisplays: (action, display) = (.rightHalf, neighbours.previous)
            case .rightHalf where repeated && repeatMode.crossesDisplays: (action, display) = (.leftHalf, neighbours.next)
            case .moveLeft where repeated && repeatMode.crossesDisplays: (action, display) = (.moveRight, neighbours.previous)
            case .moveRight where repeated && repeatMode.crossesDisplays: (action, display) = (.moveLeft, neighbours.next)
            case .nextDisplay: display = neighbours.next
            case .previousDisplay: display = neighbours.previous
            default:
                let fillsDisplay = action == .maximize && window.size == display.usable.size
                if repeatMode == .cycleDisplays, repeated || fillsDisplay {
                    display = neighbours.next
                    previous = nil
                }
            }
        } else if action == .nextDisplay || action == .previousDisplay {
            return nil
        }

        let area = display.usable
        let portrait = area.width <= area.height
        func finish(_ frame: CGRect, as action: Action, region: Region? = nil) -> Plan {
            let count = previous?.action == action ? previous!.count + 1 : 1
            return Plan(frame: frame, display: display, placement: Placement(action: action, region: region, count: count))
        }

        switch action {
        case .leftHalf, .rightHalf, .topHalf, .bottomHalf, .centerHalf, .topLeft, .topRight, .bottomLeft, .bottomRight:
            let sideways = action == .leftHalf || action == .rightHalf
            let cycles = sideways ? repeatMode == .cycleSizes : repeatMode.cyclesSizes
            let size = cycles && repeated ? [6, 8, 4][previous!.count % 3] : 6
            return finish(action.resized(to: size, portrait: portrait)!.frame(in: area, gap: gap), as: action)
        case .maximize:
            return finish(Region.full.frame(in: area, gap: gap), as: .maximize)
        case .almostMaximize:
            let size = CGSize(width: (area.width * Self.almostMaximizeShare).rounded(),
                              height: (area.height * Self.almostMaximizeShare).rounded())
            return finish(centred(CGRect(origin: .zero, size: size), in: area), as: action)
        case .maximizeHeight:
            let frame = CGRect(x: window.minX, y: area.minY + gap, width: window.width, height: area.height - gap * 2)
            return finish(frame, as: action)
        case .smaller, .larger:
            return finish(resized(window, by: action == .larger ? Self.sizeStep : -Self.sizeStep, in: area), as: action)
        case .center, .nextDisplay, .previousDisplay:
            let wasMaximized = action != .center && previous?.action == .maximize
            if wasMaximized || (window.width > area.width && window.height > area.height) {
                return finish(Region.full.frame(in: area, gap: gap), as: .maximize)
            }
            return finish(centred(window, in: area), as: action)
        case .moveLeft, .moveRight, .moveUp, .moveDown:
            return finish(moved(window, action, in: area), as: action)
        case .restore:
            return nil
        default:
            let region = repeatMode == .nothing || previous == nil
                ? action.region(portrait: portrait)! : action.next(after: previous!, portrait: portrait)!
            return finish(region.frame(in: area, gap: gap), as: action, region: region)
        }
    }

    private func centred(_ window: CGRect, in area: CGRect) -> CGRect {
        let size = CGSize(width: min(window.width, area.width), height: min(window.height, area.height))
        return CGRect(x: ((area.width - size.width) / 2).rounded() + area.minX,
                      y: ((area.height - size.height) / 2).rounded() + area.minY,
                      width: size.width, height: size.height)
    }

    private func moved(_ window: CGRect, _ action: Action, in area: CGRect) -> CGRect {
        var frame = window
        if action == .moveLeft || action == .moveRight {
            frame.size.height = min(window.height, area.height)
            frame.origin.x = action == .moveLeft ? area.minX : area.maxX - frame.width
            frame.origin.y = ((area.height - frame.height) / 2).rounded() + area.minY
        } else {
            frame.size.width = min(window.width, area.width)
            frame.origin.x = ((area.width - frame.width) / 2).rounded() + area.minX
            frame.origin.y = action == .moveUp ? area.maxY - frame.height : area.minY
        }
        return frame
    }

    /// Grows or shrinks around the middle, except that edges resting against the display stay there.
    private func resized(_ window: CGRect, by step: CGFloat, in area: CGRect) -> CGRect {
        let tolerance = gap > 0 ? gap : 5
        let left = abs(window.minX - area.minX) <= tolerance, right = abs(window.maxX - area.maxX) <= tolerance
        let bottom = abs(window.minY - area.minY) <= tolerance, top = abs(window.maxY - area.maxY) <= tolerance
        let shrinksEvenly = left && right && top && bottom && step < 0

        func axis(_ start: CGFloat, _ length: CGFloat, _ low: Bool, _ high: Bool, _ areaStart: CGFloat,
                  _ areaLength: CGFloat) -> (start: CGFloat, length: CGFloat) {
            var newLength = length + step
            var newStart = start - (step / 2).rounded(.down)
            guard !shrinksEvenly else { return (newStart, newLength) }
            if low && high { newLength = areaLength - gap * 2 }
            newLength = min(newLength, low || high ? areaLength - gap * 2 : areaLength)
            if low {
                newStart = areaStart + gap
            } else if high {
                newStart = areaStart + areaLength - newLength - gap
            }
            return (newStart, newLength)
        }
        let x = axis(window.minX, window.width, left, right, area.minX, area.width)
        let y = axis(window.minY, window.height, bottom, top, area.minY, area.height)
        let tooSmall = x.length <= (area.width * Self.smallestShare).rounded(.down)
            || y.length <= (area.height * Self.smallestShare).rounded(.down)
        return tooSmall ? window : CGRect(x: x.start, y: y.start, width: x.length, height: y.length)
    }
}
