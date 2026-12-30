import CoreGraphics
import Foundation
import MantelCore

/// Where the widget goes. Coordinates are AppKit's: y grows upwards, and other displays may be at negative positions.
enum WidgetPlacement {
    static let margin: CGFloat = 16

    /// The frame for a widget of `size`, always inside one of `screens` (the usable area of each display, main one first).
    /// `saved` is where the person last put it, perhaps at another size or on a display that is now gone.
    /// Nil if there is no display.
    static func frame(size: CGSize, saved: CGRect?, screens: [CGRect]) -> CGRect? {
        guard let main = screens.first else { return nil }
        guard let saved else {
            // Not the top right, where notifications would cover it.
            let corner = CGPoint(x: main.maxX - margin - size.width, y: main.minY + margin)
            return clamp(CGRect(origin: corner, size: size), to: main)
        }
        let screen = screen(for: saved, in: screens) ?? main
        let old = clamp(saved, to: screen)
        // Keep the corner nearest to a corner of the screen where it is.
        let isNearRight = screen.maxX - old.maxX < old.minX - screen.minX
        let isNearTop = screen.maxY - old.maxY < old.minY - screen.minY
        let resized = CGRect(
            x: isNearRight ? old.maxX - size.width : old.minX,
            y: isNearTop ? old.maxY - size.height : old.minY,
            width: size.width, height: size.height
        )
        return clamp(resized, to: screen)
    }

    /// The display showing most of `frame`, or else the closest one.
    private static func screen(for frame: CGRect, in screens: [CGRect]) -> CGRect? {
        func visibleArea(_ screen: CGRect) -> CGFloat {
            let part = screen.intersection(frame)
            return part.isNull ? 0 : part.width * part.height
        }
        func distance(_ screen: CGRect) -> CGFloat {
            let x = max(screen.minX - frame.midX, 0, frame.midX - screen.maxX)
            let y = max(screen.minY - frame.midY, 0, frame.midY - screen.maxY)
            return hypot(x, y)
        }
        if let best = screens.max(by: { visibleArea($0) < visibleArea($1) }), visibleArea(best) > 0 { return best }
        return screens.min { distance($0) < distance($1) }
    }

    private static func clamp(_ frame: CGRect, to screen: CGRect) -> CGRect {
        CGRect(
            x: max(screen.minX, min(frame.minX, screen.maxX - frame.width)),
            y: max(screen.minY, min(frame.minY, screen.maxY - frame.height)),
            width: frame.width, height: frame.height
        )
    }
}

/// Remembers where the person put the widget.
@MainActor
struct WidgetPositionStore {
    static let key = "widgetFrame"
    let defaults: SavedChoices

    var frame: CGRect? {
        get {
            guard let text = defaults.string(forKey: Self.key) else { return nil }
            let frame = NSRectFromString(text)
            let values = [frame.minX, frame.minY, frame.width, frame.height]
            return values.allSatisfy(\.isFinite) && frame.width > 0 && frame.height > 0 ? frame : nil
        }
        nonmutating set {
            if let newValue {
                defaults.set(NSStringFromRect(newValue), forKey: Self.key)
            } else {
                defaults.removeObject(forKey: Self.key)
            }
        }
    }
}
