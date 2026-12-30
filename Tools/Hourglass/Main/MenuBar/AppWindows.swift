import AppKit
import FamilyKit
import MantelCore
import SwiftUI

/// The statistics window, which exists only while it is open.
@MainActor
final class AppWindows: NSObject, NSWindowDelegate {
    /// Runs before a window opens, so the popover can get out of the way.
    var onShow: () -> Void = {}

    private let app: AppModel
    private var statistics: NSWindow?

    init(app: AppModel) { self.app = app }

    static func settingsPages(_ app: AppModel) -> [ToolPage] {
        [
            ToolPage("General") {
                GeneralPane(preferences: app.preferences, alerter: app.alerter, resetWidget: app.widget.resetPosition)
            },
            ToolPage("Timer") { TimerPane(preferences: app.preferences) },
            ToolPage("Sounds") { SoundsPane(preferences: app.preferences, sounds: app.sounds) },
            ToolPage("Shortcuts") { ShortcutsPane(preferences: app.preferences, hotKeys: app.hotKeys) },
        ]
    }

    func close() { statistics?.close() }

    func showStatistics() {
        onShow()
        let window = statistics ?? makeStatistics()
        statistics = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeStatistics() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 500),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true
        )
        window.title = "Statistics"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        let hosting = NSHostingView(rootView: StatisticsView(app: app))
        hosting.sizingOptions = .minSize
        window.contentView = hosting
        window.center()
        // Goes back to its last size and place.
        window.setFrameAutosaveName("Statistics")
        window.delegate = self
        return window
    }

    func windowWillClose(_ notification: Notification) { statistics = nil }
}
