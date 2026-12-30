import AppKit
import ServiceManagement
import SwiftUI

public struct SettingsPage {
    let title: String, symbol: String, content: () -> AnyView

    public init(_ title: String, symbol: String, @ViewBuilder content: @escaping () -> some View) {
        self.title = title
        self.symbol = symbol
        self.content = { AnyView(content().settingsPageStyle()) }
    }
}

public extension View {
    /// A grouped form 500 wide that fits its content up to 600 high, then scrolls. For pages in a SwiftUI Settings scene;
    /// `SettingsPage` applies it by itself.
    func settingsPageStyle() -> some View {
        CappedHeight { self.formStyle(.grouped).familyTint() }.frame(width: Measure.settingsWidth)
    }
}

/// As tall as its content wants, but no more than a settings page may be. Forms scroll when given less than they want.
private struct CappedHeight: Layout {
    private var most: CGFloat {
        // 90 is the title bar and tabs.
        min(Measure.settingsMaxHeight, (NSScreen.main?.visibleFrame.height ?? 1000) - 90)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? Measure.settingsWidth
        let wanted = subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: nil)).height ?? 0
        return CGSize(width: width, height: min(wanted, most))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// The settings window: toolbar tabs, one width, opens on the last tab, and lets everything go when closed.
public final class SettingsWindow: NSObject, NSWindowDelegate {
    static let tabKey = "FamilySettingsTab", placeKey = "FamilySettingsPlace"

    private let pages: [SettingsPage], defaults: UserDefaults
    /// Runs when it closes or another window comes to the front.
    public var onEnd: () -> Void = {}
    public private(set) var window: NSWindow?
    public var isVisible: Bool { window?.isVisible == true }

    public init(pages: [SettingsPage], defaults: UserDefaults = .standard) {
        self.pages = pages
        self.defaults = defaults
    }

    /// Opens the page with this title, or the one used last.
    public func show(_ title: String? = nil) {
        if window == nil { make() }
        guard let window, let tabs = window.contentViewController as? Tabs else { return }
        let wanted = title ?? defaults.string(forKey: Self.tabKey)
        tabs.selectedTabViewItemIndex = pages.firstIndex { $0.title == wanted } ?? 0
        if let title, pages.contains(where: { $0.title == title }) { defaults.set(title, forKey: Self.tabKey) }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    public func close() { window?.close() }

    private func make() {
        let tabs = Tabs()
        tabs.tabStyle = .toolbar
        tabs.transitionOptions = []
        for page in pages {
            let controller = NSHostingController(rootView: page.content())
            controller.sizingOptions = .preferredContentSize
            controller.title = page.title
            let tab = NSTabViewItem(viewController: controller)
            tab.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: page.title)
            tabs.addTabViewItem(tab)
        }
        let defaults = defaults
        tabs.onSelect = { defaults.set($0, forKey: Self.tabKey) }
        let new = NSWindow(contentViewController: tabs)
        // Without the other styles, minimise and zoom are dimmed.
        new.styleMask = [.titled, .closable]
        new.toolbarStyle = .preference
        new.isReleasedWhenClosed = false
        new.delegate = self
        // The size belongs to the tab, so only the top left corner is remembered.
        if let place = defaults.string(forKey: Self.placeKey).map(NSPointFromString),
           NSScreen.screens.contains(where: { $0.visibleFrame.insetBy(dx: -1, dy: -1).contains(CGPoint(x: place.x + 60, y: place.y - 20)) }) {
            new.setFrameTopLeftPoint(place)
        } else { new.center() }
        window = new
    }

    public func windowDidResignKey(_ notification: Notification) { onEnd() }

    public func windowWillClose(_ notification: Notification) {
        onEnd()
        if let frame = window?.frame { defaults.set(NSStringFromPoint(CGPoint(x: frame.minX, y: frame.maxY)), forKey: Self.placeKey) }
        window?.delegate = nil
        window?.contentViewController = nil
        window = nil
    }

    private final class Tabs: NSTabViewController {
        var onSelect: (String) -> Void = { _ in }

        override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
            super.tabView(tabView, didSelect: item)
            guard let title = item?.viewController?.title else { return }
            view.window?.title = title
            // Tabs are also selected while the window is being built, before anyone has chosen one.
            if view.window?.isVisible == true { onSelect(title) }
        }
    }
}

public enum LoginItem {
    public static var isOn: Bool { SMAppService.mainApp.status == .enabled }
    public static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    public static func set(_ on: Bool) throws {
        guard on else { return try SMAppService.mainApp.unregister() }
        do { try SMAppService.mainApp.register() } catch {
            // Turned off in System Settings before, so it has to be allowed there again.
            guard needsApproval else { throw error }
        }
    }
}

/// “Open at login”. Always shows what macOS really has.
public struct LoginRow: View {
    @State private var isOn = LoginItem.isOn
    @State private var needsApproval = false
    @State private var problem: String?

    public init() {}

    public var body: some View {
        Group {
            Toggle(isOn: $isOn) {
                Text("Open at login")
                if needsApproval { Text("Allow it in System Settings to finish.") }
                if let problem { Text(problem) }
            }
            if needsApproval {
                Button("Open System Settings") { SMAppService.openSystemSettingsLoginItems() }
            }
        }
        .onChange(of: isOn) { _, on in
            guard on != LoginItem.isOn else { return }
            problem = nil
            do { try LoginItem.set(on) } catch { problem = error.localizedDescription }
            needsApproval = on && LoginItem.needsApproval
            isOn = LoginItem.isOn
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isOn = LoginItem.isOn
            if isOn { needsApproval = false }
        }
    }
}

/// A permission: what it's for, then “Allowed” or a way to allow it.
public struct PermissionRow: View {
    let name: String, why: String, isAllowed: Bool, open: () -> Void

    public init(_ name: String, why: String, isAllowed: Bool, open: @escaping () -> Void) {
        self.name = name
        self.why = why
        self.isAllowed = isAllowed
        self.open = open
    }

    public var body: some View {
        LabeledContent {
            if isAllowed {
                Label("Allowed", systemImage: "checkmark").foregroundStyle(Palette.success.color)
            } else {
                Button("Open System Settings", action: open)
            }
        } label: {
            Text(name)
            Text(why)
        }
    }
}

/// The last row of a settings tab with four or more settings. Puts back that tab only, at once, with Undo until something else changes.
public struct RestoreDefaultsRow<Value: Equatable>: View {
    @Binding var value: Value
    let defaults: Value
    @State private var restored: (before: Value, after: Value)?

    public init(_ value: Binding<Value>, defaults: Value) {
        _value = value
        self.defaults = defaults
    }

    public var body: some View {
        Section {} footer: {
            ButtonRow {
                if let restored, restored.after == value {
                    Label("Defaults restored", systemImage: "checkmark").foregroundStyle(Palette.success.color)
                    Button("Undo") { value = restored.before; self.restored = nil }.keyboardShortcut("z")
                } else {
                    Button("Restore Defaults") {
                        restored = (value, defaults)
                        value = defaults
                    }
                    .disabled(value == defaults)
                }
            }
            .font(.body)
            .controlSize(.regular)
        }
    }
}

/// The About page of the settings window.
public struct AboutPage: View {
    let name: String, version: String, credits: String, acknowledgements: URL?

    /// Name and version come from the app unless given.
    public init(name: String? = nil, version: String? = nil, credits: String = "", acknowledgements: URL? = nil) {
        let info = Bundle.main.infoDictionary
        self.name = name ?? info?["CFBundleName"] as? String ?? "App"
        self.version = version ?? info?["CFBundleShortVersionString"] as? String ?? "1.0"
        self.credits = credits
        self.acknowledgements = acknowledgements
    }

    public var body: some View {
        VStack(spacing: Space.s) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64).accessibilityHidden(true)
            Text(name).font(.title2.weight(.semibold))
            Text("Version \(version)").foregroundStyle(.secondary).textSelection(.enabled)
            if !credits.isEmpty {
                Text(credits).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, Space.s)
            }
            if let acknowledgements {
                Button("Acknowledgements") { NSWorkspace.shared.open(acknowledgements) }.padding(.top, Space.s)
            }
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity)
    }
}
