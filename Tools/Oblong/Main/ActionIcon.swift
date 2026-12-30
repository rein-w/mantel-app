import AppKit
import OblongCore

extension Action {
    /// `title` with Australian spelling.
    var name: String { title.replacing("Center", with: "Centre").replacing("Maximize", with: "Maximise") }

    /// A small picture of the result, drawn from the action's own region so the two can't disagree.
    var icon: NSImage {
        let image = NSImage(size: NSSize(width: 21, height: 14), flipped: true) { bounds in
            NSColor.black.withAlphaComponent(0.3).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 1.5, yRadius: 1.5).fill()
            NSColor.black.setFill()
            NSColor.black.setStroke()
            for part in parts {
                NSBezierPath(rect: NSRect(x: part.minX * bounds.width, y: part.minY * bounds.height,
                                          width: part.width * bounds.width, height: part.height * bounds.height)).fill()
            }
            let line = NSBezierPath()
            line.lineWidth = 2
            for (index, point) in arrow.enumerated() {
                let place = NSPoint(x: point.x * bounds.width, y: point.y * bounds.height)
                if index == 0 { line.move(to: place) } else { line.line(to: place) }
            }
            if !arrow.isEmpty { line.stroke() }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = name
        return image
    }

    private var parts: [CGRect] {
        if let region = region(portrait: false) {
            return [CGRect(x: Double(region.left) / 12, y: Double(region.top) / 12,
                           width: Double(region.right - region.left) / 12, height: Double(region.bottom - region.top) / 12)]
        }
        let horizontal = CGRect(x: 0.28, y: 0.43, width: 0.44, height: 0.14)
        return switch self {
        case .almostMaximize: [CGRect(x: 0.1, y: 0.13, width: 0.8, height: 0.74)]
        case .maximizeHeight: [CGRect(x: 0.25, y: 0, width: 0.5, height: 1)]
        case .center: [CGRect(x: 0.25, y: 0.28, width: 0.5, height: 0.44)]
        case .smaller: [horizontal]
        case .larger: [horizontal, CGRect(x: 0.45, y: 0.22, width: 0.1, height: 0.56)]
        case .moveLeft: [CGRect(x: 0, y: 0.28, width: 0.4, height: 0.44)]
        case .moveRight: [CGRect(x: 0.6, y: 0.28, width: 0.4, height: 0.44)]
        case .moveUp: [CGRect(x: 0.3, y: 0, width: 0.4, height: 0.44)]
        case .moveDown: [CGRect(x: 0.3, y: 0.56, width: 0.4, height: 0.44)]
        default: []
        }
    }

    private var arrow: [CGPoint] {
        switch self {
        case .nextDisplay: [CGPoint(x: 0.4, y: 0.15), CGPoint(x: 0.6, y: 0.5), CGPoint(x: 0.4, y: 0.85)]
        case .previousDisplay: [CGPoint(x: 0.6, y: 0.15), CGPoint(x: 0.4, y: 0.5), CGPoint(x: 0.6, y: 0.85)]
        case .restore: [CGPoint(x: 0.45, y: 0.15), CGPoint(x: 0.25, y: 0.42), CGPoint(x: 0.45, y: 0.7),
                        CGPoint(x: 0.25, y: 0.42), CGPoint(x: 0.72, y: 0.42), CGPoint(x: 0.72, y: 0.8)]
        default: []
        }
    }
}
