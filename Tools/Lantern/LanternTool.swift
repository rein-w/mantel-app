import AppKit
import FamilyKit
import LanternCore
import MantelCore
import Observation
import SwiftUI

/// Lantern inside Mantel.
@MainActor @Observable public final class LanternTool: Tool {
    public let id = ToolID.lantern
    @ObservationIgnored public var onFailure: (String) -> Void = { _ in }
    private let host: ToolHost
    private(set) var model: AppModel?

    public init(host: ToolHost) { self.host = host }

    public func start() async throws {
        guard model == nil else { return }
        let model = AppModel(file: PreferencesFile(url: host.folder.appending(path: "settings.json")), permissions: host.permissions,
                             defaults: host.choices, tintsScreen: !host.isPretend)
        model.start()
        self.model = model
    }

    /// Also puts the screen back to normal.
    public func stop() async {
        model?.stop()
        model = nil
    }

    // MARK: In the panel

    public var status: String {
        // The colour is on its page. Here it would push out what comes next.
        model?.statusText ?? ""
    }

    public var extra: ToolButton? {
        guard let model else { return nil }
        if !model.preferences.isOn { return ToolButton("Turn On") { model.setOn(true) } }
        return model.pause == nil ? ToolButton("Pause 1 h") { model.pause(minutes: 60) } : ToolButton("Resume") { model.resume() }
    }

    public var shortcut: ShortcutKeys? { model?.preferences.shortcuts[HotAction.toggle.rawValue]?.keys }
    public var mainShortcut: MainShortcut? { model.map { model in MainShortcut(HotAction.toggle.title) { ShortcutsPage(model: model).recorder(for: .toggle) } } }
    public var controls: AnyView? { model.map { AnyView(PopoverView(model: $0)) } }

    public var wants: Set<Need> { model?.wants ?? [] }

    public var pages: [ToolPage] {
        guard let model else { return [] }
        return Page.allCases.filter { $0 != .about }.map { page in
            ToolPage(page.title) { page.view(model).onDisappear { model.endPreview() } }
        }
    }
}
