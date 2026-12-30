import CoreGraphics

/// Frames are in Accessibility coordinates: origin at the top left, y going down.
@MainActor
public protocol ManagedWindow: AnyObject {
    var id: UInt32 { get }
    var frame: CGRect? { get }
    var isResizable: Bool { get }
    var isSheet: Bool { get }
    var isSystemDialog: Bool { get }
    var isFullScreen: Bool { get }
    func setFrame(_ frame: CGRect)
    func setSize(_ size: CGSize)
    func raise()
}

@MainActor
public protocol WindowSystem: AnyObject {
    /// The display with the menu bar comes first, as in `NSScreen.screens`.
    var displays: [Display] { get }
    func focusedWindow() -> ManagedWindow?
    func moveCursor(to point: CGPoint)
    /// Every open window, including those on other Spaces.
    func openWindows() -> Set<UInt32>
}

public enum Outcome: Equatable, Sendable {
    case moved, unchanged, nothingToRestore, rejected
}

/// Why an action was rejected.
public enum Refusal: Equatable, Sendable {
    case noWindow, dialog, fullScreen, oneDisplay, other
}

/// Carries out actions on windows and remembers where each one was.
@MainActor
public final class Engine {
    private struct Record {
        let placement: Placement
        let frame: CGRect
    }

    public var planner: Planner
    public var movesCursorAcrossDisplays = false

    private let system: WindowSystem
    private var lastPlacements: [UInt32: Record] = [:]
    private var restoreFrames: [UInt32: CGRect] = [:]
    private var forgetAt = 400

    public init(system: WindowSystem, planner: Planner) {
        self.system = system
        self.planner = planner
    }

    /// Dropping a dragged window passes the window and the display it was dropped on.
    @discardableResult
    public func perform(_ action: Action, on dropped: (window: ManagedWindow, display: Display)? = nil) -> Outcome {
        guard let window = dropped?.window ?? system.focusedWindow(),
              let current = window.frame, !window.isSheet, !window.isFullScreen else { return .rejected }
        if action == .restore { return restore(window) }

        let displays = system.displays
        guard let primaryHeight = displays.first?.frame.height else { return .rejected }

        // Any manual move or resize since our last placement starts a new sequence.
        let previous = dropped != nil ? nil : lastPlacements[window.id].flatMap { $0.frame.isClose(to: current) ? $0.placement : nil }
        // A drag has already saved the frame to restore, from before the window started moving.
        if previous == nil, dropped == nil { remember(current, for: window) }

        let cocoaFrame = current.flipped(primaryHeight: primaryHeight)
        guard let source = dropped?.display ?? displays.containing(cocoaFrame) ?? displays.first,
              let plan = planner.plan(action, window: cocoaFrame, on: source,
                                      among: dropped == nil ? displays : [source], previous: previous)
        else { return .rejected }

        guard plan.frame != cocoaFrame else {
            lastPlacements[window.id] = Record(placement: plan.placement, frame: current)
            return .unchanged
        }

        let goal = plan.frame.flipped(primaryHeight: primaryHeight)
        if (window.isResizable || !action.resizes) && !window.isSystemDialog {
            window.setFrame(goal)
        } else {
            window.setFrame(current.centred(in: goal))
        }

        // Apps can refuse a size, so pull whatever they settled on back on screen.
        let usable = plan.display.usable.flipped(primaryHeight: primaryHeight)
        if let actual = window.frame, actual.pulledInside(usable) != actual {
            window.setFrame(actual.pulledInside(usable.insetBy(dx: planner.gap, dy: planner.gap)).pulledInside(usable))
        }

        let final = window.frame ?? goal
        if plan.display != source {
            window.raise()
            if movesCursorAcrossDisplays { system.moveCursor(to: CGPoint(x: final.midX, y: final.midY)) }
        }
        lastPlacements[window.id] = Record(placement: plan.placement, frame: final)
        return .moved
    }

    /// Why nothing can be done to the window in front, if so.
    public func blocker() -> Refusal? {
        guard let window = system.focusedWindow() else { return .noWindow }
        if window.frame == nil { return .other }
        if window.isSheet { return .dialog }
        return window.isFullScreen ? .fullScreen : nil
    }

    /// Asked after `perform` rejects an action.
    public func refusal(of action: Action) -> Refusal {
        blocker() ?? (action.group == .displays && system.displays.count == 1 ? .oneDisplay : .other)
    }

    /// Forgets closed windows now and then, because the app runs for weeks.
    private func remember(_ frame: CGRect, for window: ManagedWindow) {
        if restoreFrames.count >= forgetAt {
            let open = system.openWindows().union([window.id])
            restoreFrames = restoreFrames.filter { open.contains($0.key) }
            lastPlacements = lastPlacements.filter { open.contains($0.key) }
            forgetAt = max(400, restoreFrames.count * 2)
        }
        restoreFrames[window.id] = frame
    }

    private func restore(_ window: ManagedWindow) -> Outcome {
        lastPlacements[window.id] = nil
        guard var frame = restoreFrames[window.id] else { return .nothingToRestore }
        // Its display may have been unplugged since.
        let displays = system.displays
        if let primary = displays.first {
            let height = primary.frame.height
            let titleBar = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: min(20, frame.height)).flipped(primaryHeight: height)
            if !displays.contains(where: { $0.frame.intersection(titleBar).width >= min(60, frame.width) }) {
                let display = displays.containing(frame.flipped(primaryHeight: height)) ?? primary
                frame = frame.pulledInside(display.usable.flipped(primaryHeight: height))
            }
        }
        window.setFrame(frame)
        return .moved
    }

    /// Called once a drag turns out to be moving a window. A window we placed gets its old size back;
    /// otherwise the place it was dragged from becomes the one to restore.
    public func dragBegan(_ window: ManagedWindow, from start: CGRect, restoringSize: Bool) {
        let placedByUs = lastPlacements[window.id]?.frame.isClose(to: start) == true
        lastPlacements[window.id] = nil
        if placedByUs, let original = restoreFrames[window.id] {
            if restoringSize { window.setSize(original.size) }
        } else {
            remember(start, for: window)
        }
    }

    /// Resizing by hand ends any sequence of repeated presses.
    public func windowResizedByHand(_ window: ManagedWindow) {
        lastPlacements[window.id] = nil
    }

    /// The outline shown while dragging a window over a snap zone.
    public func preview(_ action: Action, window: CGRect, on display: Display) -> CGRect? {
        planner.plan(action, window: window, on: display, among: [display], previous: nil)?.frame
    }
}
