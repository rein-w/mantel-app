import AppKit
import SwiftUI

func inWindow(_ view: some View, dark: Bool = false) -> NSWindow {
    _ = NSApplication.shared
    let window = NSWindow(contentViewController: NSHostingController(rootView: view))
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.layoutIfNeeded()
    RunLoop.main.run(until: .now + 0.05)
    return window
}

/// Saves what a window shows, if FAMILY_PICTURES names a folder.
func savePicture(of window: NSWindow, as name: String) throws {
    guard let folder = ProcessInfo.processInfo.environment["FAMILY_PICTURES"], let content = window.contentView else { return }
    RunLoop.main.run(until: .now + 0.3)
    content.wantsLayer = true
    window.effectiveAppearance.performAsCurrentDrawingAppearance { content.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor }
    guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return }
    content.cacheDisplay(in: content.bounds, to: bitmap)
    try bitmap.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "\(name).png"))
}
