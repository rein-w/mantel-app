import CoreGraphics

/// A dragged area, in points from the top left of its display.
struct Selection: Sendable, Equatable {
    let displayID: CGDirectDisplayID
    let rect: CGRect
}

enum SelectionGeometry {
    /// The part of the display's picture that was dragged over, or nothing if that is empty.
    static func pixelRect(_ selection: Selection, displayPoints: CGSize, imagePixels: CGSize) -> CGRect? {
        guard displayPoints.width > 0, displayPoints.height > 0, !selection.rect.isEmpty else { return nil }
        let scale = CGAffineTransform(scaleX: imagePixels.width / displayPoints.width, y: imagePixels.height / displayPoints.height)
        let rect = selection.rect.applying(scale).integral.intersection(CGRect(origin: .zero, size: imagePixels))
        return rect.isEmpty ? nil : rect
    }
}
