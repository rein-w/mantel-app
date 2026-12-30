import AppKit
import SwiftUI

public struct WelcomeStep {
    var picture: String?, title: String, text: String, note: String?, main: String, later: String?
    var action: (() -> Void)?, isDone: (() -> Bool)?, skip: String?

    /// - Parameters:
    ///   - picture: a picture in the app's Resources. The app icon is used without one.
    ///   - action: what the main button does. Without one it goes to the next step.
    ///   - isDone: checked every second. The step moves on by itself the first time it's true.
    ///   - skip: the title of a second button that goes on without doing it.
    ///   - later: said on the last step instead of “You’re ready” while this one still isn’t done.
    public init(picture: String? = nil, title: String, text: String, note: String? = nil, main: String = "Continue",
                action: (() -> Void)? = nil, isDone: (() -> Bool)? = nil, skip: String? = nil, later: String? = nil) {
        self.picture = picture
        self.title = title
        self.text = text
        self.note = note
        self.main = main
        self.action = action
        self.isDone = isDone
        self.skip = skip
        self.later = later
    }

    static func image(_ name: String?) -> NSImage {
        name.flatMap { Bundle.main.image(forResource: $0) } ?? NSApp.applicationIconImage
    }
}

/// First-run steps. Closing it keeps the place, and showing it again returns there.
public final class WelcomeWindow: NSObject, NSWindowDelegate {
    @Observable final class Progress {
        var step = 0
        /// What still has to be done, if the last step is reached without it.
        var unfinished: WelcomeStep?
    }

    /// Esc closes it. Nothing is lost, because it opens on the same step again.
    private final class Window: NSWindow {
        override func cancelOperation(_ sender: Any?) { close() }
        // Reaches here when nothing in the window wanted the key.
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 { cancelOperation(nil) } else { super.keyDown(with: event) }
        }
    }

    let progress = Progress()
    private let name: String, steps: [WelcomeStep], onFinish: () -> Void
    private var hasMovedOn: Set<Int> = []
    private var lastPress = -Double.infinity
    private var checking: Task<Void, Never>?
    public private(set) var window: NSWindow?
    public var step: Int { progress.step }
    public var isVisible: Bool { window?.isVisible == true }

    public init(name: String, steps: [WelcomeStep], onFinish: @escaping () -> Void) {
        self.name = name
        self.steps = steps
        self.onFinish = onFinish
    }

    public func show(from step: Int? = nil) {
        if let step { progress.step = min(max(step, 0), steps.count - 1) }
        updateUnfinished()
        if window == nil {
            let hosting = NSHostingController(rootView: WelcomeView(owner: self, progress: progress, steps: steps))
            hosting.sizingOptions = .preferredContentSize
            let new = Window(contentViewController: hosting)
            new.styleMask = [.titled, .closable]
            new.title = name
            new.isReleasedWhenClosed = false
            new.delegate = self
            new.center()
            window = new
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        checking?.cancel()
        checking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                checkDone()
            }
        }
    }

    public func close() { window?.close() }

    public func windowWillClose(_ notification: Notification) {
        checking?.cancel()
        window = nil
    }

    /// Ignores the second half of a double click, so it can't skip a step.
    func pressed(at time: TimeInterval) {
        defer { lastPress = time }
        if time - lastPress > NSEvent.doubleClickInterval { main() }
    }

    func main() {
        if let action = steps[step].action { action() } else { next() }
        if steps.indices.contains(step), steps[step].isDone == nil, steps[step].action != nil { next() }
    }

    func next() {
        hasMovedOn.insert(step)
        if step < steps.count - 1 {
            progress.step += 1
            updateUnfinished()
        } else {
            close()
            onFinish()
        }
    }

    func back() { progress.step = max(0, step - 1) }

    private func updateUnfinished() {
        progress.unfinished = step == steps.count - 1 ? steps.dropLast().first { $0.later != nil && $0.isDone?() == false } : nil
    }

    func checkDone() {
        updateUnfinished()
        // Once only, so going back to a finished step doesn't bounce forward again.
        guard !hasMovedOn.contains(step), steps[step].isDone?() == true else { return }
        next()
    }
}

private struct WelcomeView: View {
    let owner: WelcomeWindow
    let progress: WelcomeWindow.Progress
    let steps: [WelcomeStep]
    @AccessibilityFocusState private var titleIsFocused: Bool

    private var step: WelcomeStep { shown(progress.step) }

    private func shown(_ index: Int) -> WelcomeStep {
        guard index == steps.count - 1, let left = progress.unfinished else { return steps[index] }
        return WelcomeStep(picture: left.picture, title: "One thing left", text: left.later ?? "", main: steps[index].main)
    }
    /// A step already done elsewhere, such as an allowed permission, only needs Continue.
    private var isDone: Bool { step.isDone?() == true }

    var body: some View {
        VStack(spacing: Space.l) {
            HStack {
                if progress.step > 0 { BackButton(action: owner.back) }
                Spacer()
                if steps.count > 2 {
                    Text("\(progress.step + 1) of \(steps.count)").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(height: Measure.hitArea)
            Image(nsImage: WelcomeStep.image(step.picture))
                .resizable().scaledToFit().frame(width: 104, height: 104).accessibilityHidden(true)
            ZStack(alignment: .top) {
                // The longest step sets the height, so the buttons stay where they are.
                ForEach(steps.indices, id: \.self) { WelcomeText(step: steps[$0]).hidden() }
                WelcomeText(step: step, titleIsFocused: $titleIsFocused)
            }
            Spacer(minLength: 0)
            ButtonRow {
                if let skip = step.skip, !isDone { NeutralButton(skip, action: owner.next) }
                MainButton(isDone ? "Continue" : step.main) {
                    if isDone { owner.next() } else { owner.pressed(at: ProcessInfo.processInfo.systemUptime) }
                }
            }
        }
        .padding([.horizontal, .bottom], Space.xl)
        .padding(.top, Space.s)
        .frame(width: Measure.sheetWidth)
        .frame(minHeight: 340)
        .familyTint()
        .onChange(of: progress.step) { titleIsFocused = true }
    }
}

private struct WelcomeText: View {
    let step: WelcomeStep
    var titleIsFocused: AccessibilityFocusState<Bool>.Binding?

    var body: some View {
        VStack(spacing: Space.s) {
            if let titleIsFocused { title.accessibilityFocused(titleIsFocused) } else { title }
            Text(step.text).foregroundStyle(.secondary)
            if let note = step.note { Text(note).font(.subheadline).foregroundStyle(.secondary).padding(.top, Space.xs) }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    private var title: some View { Text(step.title).font(.title.bold()).accessibilityAddTraits(.isHeader) }
}

/// Notices when a permission is given or taken away while the app runs.
public final class PermissionWatch {
    private let isGranted: () -> Bool, onChange: (Bool) -> Void
    private var last: Bool, polling: Task<Void, Never>?

    /// Starts from what is true now, and reports only changes.
    public init(isGranted: @escaping () -> Bool, onChange: @escaping (Bool) -> Void) {
        self.isGranted = isGranted
        self.onChange = onChange
        last = isGranted()
    }

    public func check() {
        let now = isGranted()
        guard now != last else { return }
        last = now
        onChange(now)
    }

    public func start() {
        guard polling == nil else { return }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
            // macOS says so slightly before the answer changes.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                self?.check()
            }
        }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                // Often while someone is about to allow it, rarely afterwards.
                try? await Task.sleep(for: .seconds(self?.last == false ? 1 : 10))
                guard let self else { return }
                check()
            }
        }
    }
}
