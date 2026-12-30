import AppKit
import FamilyKit
import MantelCore
import SwiftUI

struct ToolIcon: View {
    let id: ToolID, size: CGFloat
    var body: some View {
        Group {
            if let image = Self.image(id) { Image(nsImage: image).resizable().scaledToFit() } else {
                Image(systemName: "square.dashed").resizable().scaledToFit().foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    static func image(_ id: ToolID) -> NSImage? {
        if let image = Bundle.main.image(forResource: id.rawValue) { return image }
        // Tests run without an app around them.
        return ProcessInfo.processInfo.environment["MANTEL_ICONS"].flatMap { NSImage(contentsOfFile: "\($0)/\(id.rawValue).png") }
    }
}

enum Glyph {
    /// Three things on a shelf, in the app icon's colours. The ball and the shelf are light or dark, whichever shows on the menu bar.
    static let shelf: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { _ in
            ink.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 1, width: 18, height: 2.5), xRadius: 1.25, yRadius: 1.25).fill()
            NSBezierPath(ovalIn: NSRect(x: 6, y: 4.5, width: 5, height: 5)).fill()
            orange.setFill()
            NSBezierPath(roundedRect: NSRect(x: 1, y: 4.5, width: 4, height: 9), xRadius: 1.25, yRadius: 1.25).fill()
            // A smaller cone with a thick round outline, which rounds its corners.
            let cone = NSBezierPath(), round = 0.9
            cone.move(to: NSPoint(x: 12 + round, y: 4.5 + round))
            cone.line(to: NSPoint(x: 17 - round, y: 4.5 + round))
            cone.line(to: NSPoint(x: 14.5, y: 14 - round))
            cone.close()
            cone.lineJoinStyle = .round
            cone.lineWidth = round * 2
            blue.set()
            cone.fill()
            cone.stroke()
            return true
        }
        // Drawn anew each time, because the menu bar can change with the wallpaper and differ between screens.
        image.cacheMode = .never
        return image
    }()

    /// The shelf, or the warning in its place, with what a tool shows beside it.
    static func icon(isWarning: Bool, with sign: MenuBarSign) -> NSImage {
        let first = isWarning ? NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)?.withSymbolConfiguration(.init(paletteColors: [ink])) ?? shelf : shelf
        let start = first.size.width + 4, height = shelf.size.height
        let image = NSImage(size: NSSize(width: start + sign.width, height: height), flipped: false) { _ in
            first.draw(in: NSRect(x: 0, y: (height - first.size.height) / 2, width: first.size.width, height: first.size.height))
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            let move = NSAffineTransform()
            move.translateX(by: start, yBy: 0)
            move.concat()
            ink.set()
            sign.draw()
            return true
        }
        image.cacheMode = .never
        return image
    }

    private static let ink = colour(light: 0x1D1D1F, dark: 0xFFFFFF), orange = colour(light: 0xE8552B, dark: 0xF26A3F), blue = colour(light: 0x2F6BE8, dark: 0x5B9BFF)

    private static func colour(light: Int, dark: Int) -> NSColor {
        NSColor(name: nil) { look in
            let value = look.bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark]).map { [.darkAqua, .vibrantDark].contains($0) } == true ? dark : light
            return NSColor(srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
        }
    }
}
