import AppKit
import SwiftUI
import MantelCore

/// The small timer that floats above other windows. Its window exists only while the widget is on.
@MainActor
final class WidgetController {
    private struct Choices: Equatable {
        var size: WidgetSize
        var controlsOnHover: Bool
        var onAllSpaces: Bool
    }

    private weak var app: AppModel?
    private let position: WidgetPositionStore
    private let screens: () -> [CGRect]
    private let show: (WidgetPanel) -> Void

    private var choices: Choices?
    private(set) var panel: WidgetPanel?
    private var backdrop: WidgetBackdrop?
    private let display = WidgetDisplay()
    private var screenWatcher: Task<Void, Never>?

    /// Everything after `app` is for tests.
    init(
        app: AppModel,
        defaults: SavedChoices = SavedChoices(folder: nil),
        screens: @escaping () -> [CGRect] = { NSScreen.screens.map(\.visibleFrame) },
        show: @escaping (WidgetPanel) -> Void = { $0.orderFrontRegardless() }
    ) {
        self.app = app
        position = WidgetPositionStore(defaults: defaults)
        self.screens = screens
        self.show = show
    }

    deinit { screenWatcher?.cancel() }

    func update(_ preferences: Preferences) {
        let new = Choices(
            size: preferences.widgetSize, controlsOnHover: preferences.widgetShowsControlsOnHover,
            onAllSpaces: preferences.widgetOnAllSpaces
        )
        guard new != choices else { return }
        choices = new
        guard let layout = WidgetLayout(new.size) else { return remove() }

        display.layout = layout
        display.arrangement = arrangement
        display.controlsOnHover = new.controlsOnHover
        let isNew = panel == nil
        let panel = panel ?? makePanel(layout)
        backdrop?.use(cornerRadius: layout.cornerRadius)
        panel.showOnAllSpaces(new.onAllSpaces)
        place()
        if isNew { show(panel) }
    }

    private var arrangement: WidgetArrangement { app?.arrangement ?? .pomodoro }

    /// For when one of the two timers has started or stopped. Its corner stays where it was.
    func arrange() {
        guard panel != nil, display.arrangement != arrangement else { return }
        display.arrangement = arrangement
        place()
    }

    var isHovered: Bool { display.isHovered }

    /// Back to the default corner: bottom right of the main display.
    func resetPosition() {
        position.frame = nil
        place()
    }

    /// Puts the widget where the person left it, or as near as the displays now allow.
    /// The saved position stays, so the widget goes back when a display returns.
    func place() {
        guard let panel, let layout = display.layout,
              let frame = WidgetPlacement.frame(size: layout.size(display.arrangement), saved: position.frame, screens: screens()),
              frame != panel.frame else { return }
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
        // It may have shrunk away from a pointer that has not moved.
        if !frame.contains(panel.pointer()) { display.isHovered = false }
    }

    private func makePanel(_ layout: WidgetLayout) -> WidgetPanel {
        guard let app else { preconditionFailure("The app owns the widget") }
        // The view must not hold the app, which holds this controller.
        let view = WidgetView(timer: app.timer, countdown: app.countdown, display: display) { [weak app] in
            app?.preferences.current.widgetSize = $0
        }
        let hosting = WidgetHostingView(rootView: view)
        hosting.sizingOptions = []
        let backdrop = WidgetBackdrop(content: hosting, size: layout.size(display.arrangement), cornerRadius: layout.cornerRadius)
        backdrop.onHover = { [display] in display.isHovered = $0 }
        let panel = WidgetPanel(content: backdrop)
        panel.onPress = { [display] in display.clickCount = $0 }
        panel.onMoved = { [weak self] in self?.personMovedIt() }
        self.backdrop = backdrop
        self.panel = panel

        screenWatcher = Task { [weak self] in
            let changes = NotificationCenter.default.notifications(named: NSApplication.didChangeScreenParametersNotification)
            for await _ in changes.map({ _ in () }) { self?.place() }
        }
        return panel
    }

    private func personMovedIt() {
        position.frame = panel?.frame
        place()
        // Keep what is shown, not the part-way off-screen place it was dropped.
        position.frame = panel?.frame
    }

    func remove() {
        screenWatcher?.cancel()
        screenWatcher = nil
        display.isHovered = false
        guard let old = panel else { return }
        panel = nil
        backdrop = nil
        old.orderOut(nil)
        // Its own menu may have asked for this, so let that finish first.
        Task { old.close() }
    }
}
