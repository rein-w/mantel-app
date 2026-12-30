import AppKit

/// What Mantel gives a tool that runs inside it.
public struct ToolHost {
    /// Where the tool keeps everything.
    public let folder: URL
    /// True in tests and the Dev build: nothing is done to the screen, no notifications are sent and nothing is fetched.
    public let isPretend: Bool
    /// Opens the tool's page in Mantel's settings.
    public let openSettings: () -> Void
    /// Closes the panel, for when the tool shows a window of its own.
    public let closePanel: () -> Void
    /// Opens the panel at the tool's page.
    public let openPanel: () -> Void
    /// Closes the panel, and returns once the app that was in front before is in front again.
    public let leavePanel: () async -> Void
    /// The app that was in front when the panel opened.
    public let frontApp: () -> NSRunningApplication?
    /// The middle of the lower edge of Mantel’s menu bar icon, on screen. Nil while the icon is hidden.
    public let iconPlace: () -> NSPoint?

    public let permissions: PermissionCenter

    public init(folder: URL, isPretend: Bool, permissions: PermissionCenter = PermissionCenter(), openSettings: @escaping () -> Void = {}, closePanel: @escaping () -> Void = {}, openPanel: @escaping () -> Void = {},
                leavePanel: @escaping () async -> Void = {}, frontApp: @escaping () -> NSRunningApplication? = { nil }, iconPlace: @escaping () -> NSPoint? = { nil }) {
        self.folder = folder
        self.isPretend = isPretend
        self.permissions = permissions
        self.openSettings = openSettings
        self.closePanel = closePanel
        self.openPanel = openPanel
        self.leavePanel = leavePanel
        self.frontApp = frontApp
        self.iconPlace = iconPlace
    }

    public var choices: SavedChoices { SavedChoices(folder: folder) }
}
