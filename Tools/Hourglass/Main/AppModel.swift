import AppKit
import HourglassCore
import MantelCore
import Observation

/// Creates the app's parts and connects them. Views, shortcuts and Shortcuts actions all reach the timer through here.
@MainActor @Observable
final class AppModel {
    /// The running app's own model. Not used by tests.

    let preferences: PreferencesStore
    let timer: TimerModel
    /// The simple timer.
    let countdown: CountdownModel
    let statistics: StatisticsStore
    let alerter: SystemAlerter
    let sounds: SoundPlayer
    let hotKeys: HotKeyCenter
    @ObservationIgnored private(set) var widget: WidgetController!
    /// The half of the page that is showing.
    var page: HourglassHalf { didSet { if page != oldValue { choices.set(page.rawValue, forKey: HourglassHalf.key) } } }
    /// Goes up each time the field should be ready for typing.
    private(set) var typingRequests = 0
    /// Opens Hourglass's page in the panel.
    @ObservationIgnored var openPage: () -> Void = {}
    @ObservationIgnored private let choices: SavedChoices
    @ObservationIgnored private var power: PowerMonitor!

    @ObservationIgnored private let notifications: NotificationCenter
    @ObservationIgnored private var quitting: (any NSObjectProtocol)?

    /// `folder` is nil to keep nothing on disk. The rest is for tests.
    init(
        folder: URL?, time: TimeSource = .system, soundOutput: any SoundOutput = SystemSoundOutput(),
        makeSender: @escaping () -> (any NotificationSender)? = { nil },
        registrar: any HotKeyRegistering = CarbonHotKeys(), awake: any AwakeRequesting = SystemAwakeRequester(),
        workspace: NotificationCenter = NSWorkspace.shared.notificationCenter, notifications: NotificationCenter = .default,
        defaults: SavedChoices = SavedChoices(folder: nil)
    ) {
        self.notifications = notifications
        choices = defaults
        page = defaults.string(forKey: HourglassHalf.key).flatMap(HourglassHalf.init) ?? .pomodoro
        preferences = PreferencesStore(file: folder?.appending(path: "preferences.json"))
        statistics = StatisticsStore(file: folder?.appending(path: "statistics.store"))
        sounds = SoundPlayer(output: soundOutput)
        alerter = SystemAlerter(store: preferences, sounds: sounds, makeSender: makeSender)
        hotKeys = HotKeyCenter(registrar: registrar)
        timer = TimerModel(settings: preferences.current.timerSettings, time: time, alerter: alerter, recorder: statistics)
        countdown = CountdownModel(file: folder?.appending(path: "simple-timer.json"), time: time, alerter: alerter)
        // Without a folder this is a test or a scenario, which must not put anything on screen.
        widget = folder == nil ? WidgetController(app: self, show: { _ in }) : WidgetController(app: self, defaults: defaults)
        power = PowerMonitor(model: timer, countdown: countdown, notifications: workspace, awake: awake)

        alerter.onStart = { [weak timer] in timer?.startNext(after: $0) }
        hotKeys.onPress = { [weak self] in self?.perform($0) }
        preferences.observe { [weak self] in self?.use($0) }
        followTimer()
        followArrangement()
        quitting = notifications.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak timer, weak statistics] _ in
            MainActor.assumeIsolated {
                timer?.appWillQuit()
                statistics?.saveBeforeQuitting()
            }
        }
    }

    isolated deinit {
        if let quitting { notifications.removeObserver(quitting) }
    }

    func perform(_ action: HotKeyAction) {
        switch action {
        case .toggle: timer.pressMain()
        case .stop: timer.send(.stop)
        case .skip: timer.send(.skip)
        case .restart: timer.send(.restart)
        case .finish: timer.send(.finish)
        case .toggleWidget: toggleWidget()
        case .newTimer: newTimer()
        }
    }

    func toggleWidget() {
        preferences.current.widgetSize = preferences.current.widgetSize == .off ? preferences.current.lastWidgetSize : .off
    }

    /// Opens the page with the field ready.
    private func newTimer() {
        page = .timer
        typingRequests += 1
        openPage()
    }

    /// Which of the two are under way.
    var arrangement: WidgetArrangement {
        countdown.state.isIdle ? .pomodoro : timer.isUnderWay ? .both : .timer
    }

    /// The widget grows a line while both are under way.
    private func followArrangement() {
        withObservationTracking {
            _ = arrangement
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.widget.arrange()
                self?.followArrangement()
            }
        }
    }

    private func use(_ new: Preferences) {
        timer.use(new.timerSettings)
        timer.resetsAfterInactivity = new.resetAfterInactivity
        timer.pausesOnSleep = new.pauseOnSleep
        timer.resumesOnWake = new.resumeOnWake
        hotKeys.update(new.hotKeys)
        widget.update(new)
        updateForTimer()
    }

    /// Keeps ticking and the keep-awake request in step with the timer.
    private func followTimer() {
        withObservationTracking {
            _ = timer.state
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.updateForTimer()
                self?.followTimer()
            }
        }
    }

    private func updateForTimer() {
        let current = preferences.current
        sounds.updateTicking(isRunning: timer.isRunning, period: timer.state.period, preferences: current)
        // Not past zero, or a forgotten timer would keep the display on all night.
        power.update(isRunning: timer.isRunning, keepAwake: current.keepAwake)
    }
}
