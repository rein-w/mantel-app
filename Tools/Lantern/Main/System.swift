import AppKit
import LanternCore
@preconcurrency import UserNotifications

/// Small questions and requests to macOS.
@MainActor enum System {
    /// Needs Automation. True if it worked.
    static func setDark(_ dark: Bool) -> Bool {
        var error: NSDictionary?
        NSAppleScript(source: "tell application \"System Events\" to tell appearance preferences to set dark mode to \(dark)")?
            .executeAndReturnError(&error)
        return error == nil
    }

    /// True when the front app fills a screen in its own full-screen space.
    static func frontAppIsFullScreen() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, let main = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        func frame(_ window: [String: Any]) -> CGRect? {
            (window[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
        }
        let menuBarLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        let menuBars = list.filter { $0[kCGWindowLayer as String] as? Int == menuBarLevel }.compactMap(frame)
        let windows = list.filter {
            $0[kCGWindowOwnerPID as String] as? Int32 == app.processIdentifier && $0[kCGWindowLayer as String] as? Int == 0
        }.compactMap(frame)
        return NSScreen.screens.contains { screen in
            // Window lists measure from the top of the main screen, NSScreen from the bottom.
            var area = screen.frame
            area.origin.y = main.frame.height - area.maxY
            // An ordinary window that fills the screen still has the menu bar above it.
            if menuBars.contains(where: { $0.width >= area.width && area.contains(CGPoint(x: $0.midX, y: $0.midY)) }) { return false }
            return windows.contains {
                $0.width >= area.width && $0.height >= area.height - screen.safeAreaInsets.top - 1 && $0.intersects(area)
            }
        }
    }

    static func remindBedtime(wakeUp: Date) {
        let hours = max(1, Int((wakeUp.timeIntervalSinceNow / 3600).rounded()))
        let content = UNMutableNotificationContent()
        content.title = "Time to wind down"
        content.body = "You wake up in about \(hours) hour\(hours == 1 ? "" : "s")."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "bedtime", content: content, trigger: nil))
    }
}
