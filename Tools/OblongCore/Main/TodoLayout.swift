import CoreGraphics

/// Todo mode keeps one app in a sidebar at the right of its display. Frames are in Cocoa coordinates.
public enum TodoLayout {
    /// The sidebar never takes more than half the display, so other windows always have room.
    private static func fitted(_ width: CGFloat, in area: CGRect) -> CGFloat { min(width, (area.width / 2).rounded(.down)) }

    public static func usable(_ area: CGRect, sidebarWidth: CGFloat) -> CGRect {
        CGRect(x: area.minX, y: area.minY, width: area.width - fitted(sidebarWidth, in: area), height: area.height)
    }

    public static func sidebar(in area: CGRect, width: CGFloat, gap: CGFloat) -> CGRect {
        let width = fitted(width, in: area), side = min(gap, width / 3)
        return CGRect(x: area.maxX - width + side / 2, y: area.minY + gap, width: width - side * 1.5, height: area.height - gap * 2)
    }

    /// Where a window has to go to clear the sidebar, or nil if it already does.
    public static func cleared(_ window: CGRect, from usable: CGRect, gap: CGFloat) -> CGRect? {
        let limit = usable.maxX - gap / 2
        guard window.maxX > limit else { return nil }
        var frame = window
        frame.origin.x = min(window.minX, max(usable.minX + gap, limit - window.width))
        frame.size.width = min(window.width, limit - frame.minX)
        return frame
    }
}
