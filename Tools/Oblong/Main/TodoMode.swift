import AppKit
import OblongCore

/// Keeps a chosen app in a sidebar at the right of its display.
final class TodoMode {
    private let system: AXWindowSystem

    init(system: AXWindowSystem) {
        self.system = system
    }

    /// Clears other windows off the sidebar and docks the Todo app in it.
    func reflow(_ settings: Settings, raising: Bool = true) {
        guard let bundleID = settings.activeTodoApp,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first(where: { !$0.isTerminated }) else {
            system.todoSidebar = nil
            return
        }
        // Its window may only be out of reach for now, such as on another Space, so its place is kept.
        guard let todo = system.windows(of: app).first else { return }

        let displays = system.fullDisplays, height = system.primaryHeight
        func display(of window: AXWindow) -> Display? {
            window.frame.flatMap { displays.containing($0.flipped(primaryHeight: height)) }
        }
        guard let home = display(of: todo) else { return }
        let width = CGFloat(settings.todoWidth), gap = CGFloat(settings.gap)
        system.todoSidebar = (home.frame, width)
        let usable = TodoLayout.usable(home.usable, sidebarWidth: width)

        for other in NSWorkspace.shared.runningApplications where other.activationPolicy == .regular && !other.isHidden {
            for window in system.windows(of: other) where window.id != todo.id && !window.isFullScreen {
                guard display(of: window) == home, let frame = window.frame?.flipped(primaryHeight: height),
                      let cleared = TodoLayout.cleared(frame, from: usable, gap: gap) else { continue }
                window.setFrame(cleared.flipped(primaryHeight: height))
            }
        }
        todo.setFrame(TodoLayout.sidebar(in: home.usable, width: width, gap: gap).flipped(primaryHeight: height))
        if raising { todo.raise() }
    }
}
