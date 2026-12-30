import AppKit
import ApplicationServices
import OblongCore

/// The windows and displays of this Mac, through the Accessibility API.
final class AXWindowSystem: WindowSystem {
    /// While Todo mode is on, the display whose right side is kept for the Todo app.
    var todoSidebar: (displayFrame: CGRect, width: CGFloat)?

    init() {
        // A frozen app would otherwise hold up every shortcut for several seconds.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)
    }

    var displays: [Display] {
        fullDisplays.map { display in
            guard let todoSidebar, todoSidebar.displayFrame == display.frame else { return display }
            return Display(frame: display.frame, usable: TodoLayout.usable(display.usable, sidebarWidth: todoSidebar.width))
        }
    }

    /// The displays with any Todo sidebar still included.
    var fullDisplays: [Display] {
        NSScreen.screens.map { Display(frame: $0.frame, usable: $0.visibleFrame) }
    }

    var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    func focusedWindow() -> ManagedWindow? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var isResponding = true
        if let window: AXUIElement = element.value(kAXFocusedWindowAttribute, isResponding: &isResponding),
           let focused = AXWindow(window) { return focused }
        guard isResponding else { return nil }
        return windows(of: app).first
    }

    func windows(of app: NSRunningApplication) -> [AXWindow] {
        let elements: [AXUIElement] = AXUIElementCreateApplication(app.processIdentifier).value(kAXWindowsAttribute) ?? []
        return elements.compactMap(AXWindow.init)
    }

    /// The window under a point given in Accessibility coordinates.
    func window(at point: CGPoint) -> AXWindow? {
        var hit: AXUIElement?
        AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit)
        guard let hit else { return nil }
        if hit.value(kAXRoleAttribute) == kAXWindowRole { return AXWindow(hit) }
        return (hit.value(kAXWindowAttribute) as AXUIElement?).flatMap(AXWindow.init)
    }

    func openWindows() -> Set<UInt32> {
        let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(windows.compactMap { $0[kCGWindowNumber as String] as? UInt32 })
    }

    func moveCursor(to point: CGPoint) {
        CGWarpMouseCursorPosition(point)
    }
}

final class AXWindow: ManagedWindow {
    let id: UInt32
    let processID: pid_t
    private let element: AXUIElement
    /// Turns false when the app doesn't answer in time. It isn't asked again, or one action could take ten seconds.
    private var isResponding = true
    private var app: AXUIElement { AXUIElementCreateApplication(processID) }

    init?(_ element: AXUIElement) {
        var processID: pid_t = 0
        guard let id = element.windowID, AXUIElementGetPid(element, &processID) == .success else { return nil }
        self.id = id
        self.processID = processID
        self.element = element
    }

    var frame: CGRect? {
        guard let position: AXValue = read(kAXPositionAttribute), let size: AXValue = read(kAXSizeAttribute) else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(position, .cgPoint, &frame.origin),
              AXValueGetValue(size, .cgSize, &frame.size) else { return nil }
        return frame
    }

    var isResizable: Bool {
        var settable: DarwinBoolean = true
        AXUIElementIsAttributeSettable(element, kAXSizeAttribute as CFString, &settable)
        return settable.boolValue
    }

    var isSheet: Bool { read(kAXRoleAttribute) == kAXSheetRole }
    var isSystemDialog: Bool { read(kAXSubroleAttribute) == kAXSystemDialogSubrole }
    var isFullScreen: Bool { read("AXFullScreen") == true }

    func setFrame(_ frame: CGRect) {
        withoutAnimation {
            // macOS limits a window's size to its current display, so size it again after the move.
            write(frame.size)
            write(frame.origin)
            write(frame.size)
        }
    }

    func setSize(_ size: CGSize) {
        withoutAnimation { write(size) }
    }

    func raise() {
        NSRunningApplication(processIdentifier: processID)?.activate()
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
    }

    private func read<T>(_ attribute: String) -> T? {
        isResponding ? element.value(attribute, isResponding: &isResponding) : nil
    }

    private func set(_ attribute: String, _ value: CFTypeRef) {
        if isResponding { isResponding = element.set(attribute, value) }
    }

    private func write(_ size: CGSize) {
        var size = size
        AXValueCreate(.cgSize, &size).map { set(kAXSizeAttribute, $0) }
    }

    private func write(_ origin: CGPoint) {
        var origin = origin
        AXValueCreate(.cgPoint, &origin).map { set(kAXPositionAttribute, $0) }
    }

    /// Apps with "enhanced user interface" on animate each change, which corrupts a resize followed by a move.
    private func withoutAnimation(_ body: () -> Void) {
        let attribute = "AXEnhancedUserInterface", app = app
        let wasOn = isResponding && app.value(attribute, isResponding: &isResponding) == true
        if wasOn { app.set(attribute, kCFBooleanFalse) }
        body()
        // Chromium browsers become slow when it's switched back on, and only assistive apps need it there.
        if wasOn, !isChromium || NSWorkspace.shared.isVoiceOverEnabled || NSWorkspace.shared.isSwitchControlEnabled {
            app.set(attribute, kCFBooleanTrue)
        }
    }

    private var isChromium: Bool {
        let bundleID = NSRunningApplication(processIdentifier: processID)?.bundleIdentifier ?? ""
        return ["com.google.Chrome", "org.chromium.Chromium", "com.microsoft.edgemac", "com.brave.Browser",
                "company.thebrowser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera"].contains { bundleID.hasPrefix($0) }
    }
}

extension AXUIElement {
    func value<T>(_ attribute: String) -> T? {
        var isResponding = true
        return value(attribute, isResponding: &isResponding)
    }

    func value<T>(_ attribute: String, isResponding: inout Bool) -> T? {
        var result: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(self, attribute as CFString, &result)
        if status == .cannotComplete { isResponding = false }
        guard status == .success, let result else { return nil }
        // Swift doesn't check casts to these types, and apps can answer with anything.
        if T.self == AXValue.self, CFGetTypeID(result) != AXValueGetTypeID() { return nil }
        if T.self == AXUIElement.self, CFGetTypeID(result) != AXUIElementGetTypeID() { return nil }
        return result as? T
    }

    /// False if the app didn't answer in time.
    @discardableResult func set(_ attribute: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(self, attribute as CFString, value) != .cannotComplete
    }

    private typealias WindowIDFunction = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    /// Private API with no public equivalent, looked up at run time so a missing symbol can't stop launch.
    private static let windowIDFunction: WindowIDFunction? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow").map { unsafeBitCast($0, to: WindowIDFunction.self) }

    var windowID: CGWindowID? {
        var id: CGWindowID = 0
        guard Self.windowIDFunction?(self, &id) == .success, id != 0 else { return nil }
        return id
    }
}
