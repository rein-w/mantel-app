import AppKit
import FamilyKit
import SwiftUI

// Shows every shared part. Run: swift run Gallery
// With FAMILY_PICTURE set to a file, it saves a picture of its active window there and quits.
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let settings = SettingsWindow(pages: [SettingsPage("Parts", symbol: "square.grid.2x2") { GalleryPage() },
                                      SettingsPage("About", symbol: "info.circle") { AboutPage(name: "Gallery", credits: "The shared parts.") }])
if let name = ProcessInfo.processInfo.environment["FAMILY_LOOK"] { app.appearance = NSAppearance(named: name == "dark" ? .darkAqua : .aqua) }
settings.show("Parts")
Pill.shared.show("Everything loaded", .success)
if let file = ProcessInfo.processInfo.environment["FAMILY_PICTURE"] {
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
        defer { app.terminate(nil) }
        guard let window = settings.window, let view = window.contentView?.superview,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        print("active:", app.isActive, "key:", window.isKeyWindow, window.frame.size)
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(filePath: file))
    }
}
app.run()
