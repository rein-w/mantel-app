import AppKit
import FamilyKit
import MantelCore
import Observation
import SwiftUI

/// First run: what it is, which tools, how to open it. Closing it keeps the place.
final class WelcomeWindow: NSObject, NSWindowDelegate {
    @Observable final class Progress { var step = 0 }
    let progress = Progress()
    private let switcher: Switcher
    private(set) var window: NSWindow?

    init(switcher: Switcher) { self.switcher = switcher }

    func show() {
        prepare()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func prepare() {
        if window == nil {
            let new = NSWindow(contentViewController: NSHostingController(rootView: WelcomeView(progress: progress, switcher: switcher) { [weak self] in self?.finish() }))
            new.styleMask = [.titled, .closable]
            new.title = "Mantel"
            new.isReleasedWhenClosed = false
            new.delegate = self
            new.center()
            window = new
            switcher.permissions.shown(true, in: self)
        }
    }

    private func finish() {
        switcher.settings.current.hasSeenWelcome = true
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        switcher.permissions.shown(false, in: self)
        window = nil
    }
}

struct WelcomeView: View {
    let progress: WelcomeWindow.Progress, switcher: Switcher, finish: () -> Void
    @AccessibilityFocusState private var titleIsFocused: Bool
    @State private var lastPress = Date.distantPast

    var body: some View {
        VStack(spacing: Space.l) {
            HStack {
                if progress.step > 0 { BackButton { progress.step -= 1 } }
                Spacer()
                Text("\(progress.step + 1) of 3").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(height: Measure.hitArea)
            switch progress.step {
            case 0:
                Spacer(minLength: 0)
                HStack(spacing: 6) { ForEach(ToolID.allCases, id: \.self) { ToolIcon(id: $0, size: 48) } }
                words("Welcome to Mantel", "Eight small tools in one place. Use one, or all of them.")
                Spacer(minLength: 0)
            case 1:
                words("Choose your tools", "macOS asks for access only when a tool needs it. You can change this at any time.")
                Form { ForEach(ToolID.allCases, id: \.self) { ToolRow(id: $0, switcher: switcher) } }
                    .formStyle(.grouped).scrollContentBackground(.hidden).padding(.horizontal, -Space.l)
            default:
                Spacer(minLength: 0)
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 104, height: 104).accessibilityHidden(true)
                words("You’re ready", ready)
                Spacer(minLength: 0)
            }
            ButtonRow { MainButton(progress.step == 2 ? "Done" : "Continue") { next() } }
        }
        .padding([.horizontal, .bottom], Space.xl)
        .padding(.top, Space.s)
        .frame(width: 500, height: 692)
        .familyTint()
        .onChange(of: progress.step) { titleIsFocused = true }
    }

    private var ready: String {
        guard let keys = switcher.settings.current.panelShortcut else { return "Click Mantel in the menu bar to see your tools." }
        return "Click Mantel in the menu bar, or press \(keys.label), then a tool’s first letter."
    }

    private func words(_ title: String, _ text: String) -> some View {
        VStack(spacing: Space.s) {
            Text(title).font(.title.bold()).accessibilityAddTraits(.isHeader).accessibilityFocused($titleIsFocused)
            Text(text).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }

    private func next() {
        // The second half of a double click must not skip a step.
        defer { lastPress = .now }
        guard Date.now.timeIntervalSince(lastPress) > NSEvent.doubleClickInterval else { return }
        if progress.step < 2 { progress.step += 1 } else { finish() }
    }
}
