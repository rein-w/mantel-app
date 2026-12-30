import AppKit
import MantelCore
import Testing
@testable import Kettle
@testable import Mantel

/// The menu bar icon has colours of its own, so macOS no longer tints it. It has to stay readable on every menu bar.
@MainActor struct MenuBarIconTests {
    /// The middle of each shape, in the icon's points from the bottom left.
    private static let shelf = NSPoint(x: 9, y: 2.25), block = NSPoint(x: 3, y: 9), ball = NSPoint(x: 8.5, y: 7), cone = NSPoint(x: 14.5, y: 7)

    private func picture(_ look: NSAppearance.Name, of image: NSImage = Glyph.shelf) throws -> NSBitmapImageRep {
        let size = image.size, scale = 4
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8,
                                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        try #require(NSAppearance(named: look)).performAsCurrentDrawingAppearance { image.draw(in: NSRect(origin: .zero, size: size)) }
        return bitmap
    }

    private func colour(_ point: NSPoint, in bitmap: NSBitmapImageRep) throws -> (red: Double, green: Double, blue: Double) {
        let scale = Double(bitmap.pixelsWide) / bitmap.size.width
        let c = try #require(bitmap.colorAt(x: Int(point.x * scale), y: Int((bitmap.size.height - point.y) * scale)))
        #expect(c.alphaComponent > 0.99)
        return (c.redComponent, c.greenComponent, c.blueComponent)
    }

    @Test(arguments: [NSAppearance.Name.darkAqua, .aqua, .vibrantDark, .vibrantLight])
    func theBlockIsOrangeAndTheConeIsBlue(look: NSAppearance.Name) throws {
        let picture = try picture(look), block = try colour(Self.block, in: picture), cone = try colour(Self.cone, in: picture)
        #expect(block.red > block.green + 0.3 && block.green > block.blue)
        #expect(cone.blue > cone.green + 0.2 && cone.green > cone.red)
    }

    /// One picture for both: a menu bar changes with the wallpaper while Mantel runs, and two screens can differ.
    @Test func theRestFollowsTheMenuBar() throws {
        for (look, isLight) in [(NSAppearance.Name.vibrantDark, true), (.vibrantLight, false), (.darkAqua, true), (.aqua, false)] {
            let picture = try picture(look)
            for point in [Self.shelf, Self.ball] {
                let c = try colour(point, in: picture)
                #expect(isLight ? min(c.red, c.green, c.blue) > 0.9 : max(c.red, c.green, c.blue) < 0.2)
            }
        }
    }

    /// Kettle's own picture, in the menu bar's colour and wholly inside the icon.
    @Test func theKettleShowsOnEveryMenuBar() async throws {
        let tool = KettleTool(host: ToolHost(folder: FileManager.default.temporaryDirectory.appending(path: "kettle-\(UUID().uuidString)"), isPretend: true))
        try await tool.start()
        tool.extra?.action()
        let sign = try #require(tool.menuBarSign), image = Glyph.icon(isWarning: false, with: sign), warning = Glyph.icon(isWarning: true, with: sign)
        for (look, isLight) in [(NSAppearance.Name.vibrantDark, true), (.vibrantLight, false)] {
            let picture = try picture(look, of: image)
            let pot = try colour(NSPoint(x: 22 + 6.5, y: 6), in: picture), ball = try colour(Self.ball, in: picture)
            for c in [pot, ball] { #expect(isLight ? min(c.red, c.green, c.blue) > 0.9 : max(c.red, c.green, c.blue) < 0.2) }
            let last = picture.pixelsWide - 1
            #expect((0..<picture.pixelsHigh).allSatisfy { (picture.colorAt(x: last, y: $0)?.alphaComponent ?? 0) < 0.05 && (picture.colorAt(x: 20 * 4, y: $0)?.alphaComponent ?? 0) < 0.05 })
            #expect((0..<picture.pixelsWide).allSatisfy { (picture.colorAt(x: $0, y: 0)?.alphaComponent ?? 0) < 0.05 }, "The top isn't cut off")
            // It must still show beside a warning.
            let beside = try self.picture(look, of: warning), potThere = try colour(NSPoint(x: warning.size.width - sign.width + 6.5, y: 6), in: beside)
            #expect(isLight ? potThere.red > 0.9 : potThere.red < 0.2)
            #expect((0..<beside.pixelsWide / 2).contains { x in (0..<beside.pixelsHigh).contains { y in beside.colorAt(x: x, y: y).map { $0.alphaComponent > 0.9 && (isLight ? $0.redComponent > 0.9 : $0.redComponent < 0.2) } ?? false } }, "The triangle has the menu bar's colour")
            if let folder = ProcessInfo.processInfo.environment["MANTEL_PICTURES"] { try beside.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "menu-bar-warning-\(isLight ? "dark" : "light").png")) }
            if let folder = ProcessInfo.processInfo.environment["MANTEL_PICTURES"] { try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "menu-bar-kettle-\(isLight ? "dark" : "light").png")) }
        }
        await tool.stop()
    }

    @Test func theShapesStandEvenlyOnTheShelf() throws {
        let picture = try picture(.darkAqua), top = Int((picture.size.height - 4) * 4)
        // Columns with something in them above the shelf.
        let filled = (0..<picture.pixelsWide).map { x in (0..<top).contains { (picture.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.5 } }
        let runs = filled.indices.split { !filled[$0] }.map { $0.first!...$0.last! }
        try #require(runs.count == 3)
        let gaps = [runs[0].lowerBound, runs[1].lowerBound - runs[0].upperBound - 1, runs[2].lowerBound - runs[1].upperBound - 1, filled.count - 1 - runs[2].upperBound]
        #expect(gaps.max()! - gaps.min()! <= 1, "\(gaps)")
    }
}
