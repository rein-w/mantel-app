import AppKit
import HourglassCore
import SwiftUI

/// Everything beyond the two buttons. The popover's … menu, and the end of the menu bar menu.
struct AppMenuItems: View {
    let app: AppModel
    let windows: AppWindows

    private var isIdle: Bool { app.timer.state.phase == .idle }

    var body: some View {
        Button("Restart") { app.timer.send(.restart) }.disabled(isIdle)
        Button("Stop") { app.timer.send(.stop) }.disabled(isIdle)
        Button("Reset Cycle") { app.timer.send(.resetCounter) }
        Divider()
        Button("Statistics") { windows.showStatistics() }
        // Showing it is on the page itself.
        if app.preferences.current.widgetSize != .off { Button("Hide Widget") { app.toggleWidget() } }
    }
}
