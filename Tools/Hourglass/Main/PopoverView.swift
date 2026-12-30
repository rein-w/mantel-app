import AppKit
import FamilyKit
import HourglassCore
import MantelCore
import SwiftUI

struct PopoverView: View {
    let app: AppModel
    let windows: AppWindows

    private var timer: TimerModel { app.timer }
    private var state: TimerState { timer.state }

    var body: some View {
        VStack(spacing: Space.m) {
            if app.alerter.notificationsAreOff {
                NoticeBar("Notifications are off", detail: "You won’t see a banner when time is up.", kind: .warning) {
                    AllowButton(need: .notifications, permissions: app.alerter.permissions)
                }
            }
            HalfSwitch(app: app)
            switch app.page {
            case .pomodoro: pomodoro
            case .timer: CountdownPage(model: app.countdown, typingRequests: app.typingRequests)
            }

            if app.preferences.current.widgetSize == .off {
                Button("Show widget", action: app.toggleWidget)
                    .buttonStyle(.plain).foregroundStyle(Palette.orangeText.color)
                    .frame(minHeight: Measure.hitArea)
                    .help("A small timer that floats above other windows")
            }
        }
        .onAppear {
            app.alerter.refreshPermission()
            // What has just ended is what the person came for.
            if app.countdown.state.isFinished { app.page = .timer }
        }
        // The answer may have been changed in System Settings in the meantime.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            app.alerter.refreshPermission()
        }
    }

    @ViewBuilder private var pomodoro: some View {
        if let end = timer.waiting { FinishedView(end: end) }

        VStack(spacing: Space.xs) {
            Text(timer.clockText)
                .font(.system(size: 48, weight: .light))
                .monospacedDigit()
                .foregroundStyle(state.isPaused ? .secondary : .primary)
            Group {
                if state.isPaused {
                    Text("\(Image(systemName: "pause.fill")) Paused, \(state.positionText)")
                        .accessibilityLabel("Paused, \(state.positionText)")
                } else {
                    Text(state.positionText.capitalizedFirst)
                }
            }
            .foregroundStyle(.secondary)
        }
        .frame(minHeight: CountdownPage.middle)

        HStack(spacing: Space.s) {
            Button(action: timer.pressOther) { Text(timer.otherAction.title).frame(maxWidth: .infinity) }
                .neutralButtonStyle()
            Button(action: timer.pressMain) { Text(timer.mainAction.title).frame(maxWidth: .infinity) }
                .mainButtonStyle()
                .keyboardShortcut(.defaultAction)
            Menu { AppMenuItems(app: app, windows: windows) } label: {
                Image(systemName: "ellipsis").frame(width: Measure.hitArea, height: Measure.hitArea).contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .tint(Palette.quietText.color)
            .fixedSize()
            .accessibilityLabel("More")
            .help("Show More")
        }
        .controlSize(.large)
    }
}

/// Says that a session or break is over, until the person moves on.
private struct FinishedView: View {
    let end: PeriodEnd

    var body: some View {
        VStack(spacing: Space.xs) {
            if let picture = Bundle.main.image(forResource: "finished") {
                Image(nsImage: picture).resizable().scaledToFit().frame(width: 64, height: 64).accessibilityHidden(true)
            }
            Label(end.title, systemImage: "checkmark").fontWeight(.semibold).foregroundStyle(Palette.success.color)
            Text(end.message).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

typealias TimerAction = (title: String, symbol: String)

extension TimerModel {
    /// What the main button does now. Once a period is over, it starts the one that comes next.
    var mainAction: TimerAction {
        if let title = waiting?.startTitle { return (title, "play.fill") }
        return switch state.phase {
        case .idle: ("Start", "play.fill")
        case .running: ("Pause", "pause.fill")
        case .paused: ("Resume", "play.fill")
        case .overtime: ("Finish", "checkmark")
        }
    }

    func pressMain() {
        guard !endedJustNow else { return }
        if let waiting { startNext(after: waiting.id) } else { send(.toggle) }
    }

    /// Past zero there is nothing left to skip, but the person may want to finish without starting what comes next.
    /// (If that is set to start by itself, it does.)
    var otherAction: TimerAction { isOvertime ? ("Finish", "checkmark") : ("Skip", "forward.end.fill") }

    func pressOther() {
        guard !endedJustNow else { return }
        send(isOvertime ? .finish : .skip)
    }
}

extension TimerState {
    /// Where in the cycle this is, such as “session 2 of 4” or “short break after session 2 of 4”.
    var positionText: String {
        // The cycle may have been made shorter in the meantime, and a reset during a break leaves no session before it.
        let session = "session \(min(sessionNumber, settings.sessionsPerCycle)) of \(settings.sessionsPerCycle)"
        return period == .session ? session : sessionNumber > 0 ? "\(period.name) after \(session)" : period.name
    }
}

extension TimerModel {
    /// One line for the menu, such as “Paused, session 2 of 4, 12:30 left”.
    var statusLine: String {
        let place = state.positionText
        return switch state.phase {
        case .idle: "\(place.capitalizedFirst), \(clockText) long"
        case .running: "\(place.capitalizedFirst), \(clockText) left"
        case .paused: "Paused, \(place), \(clockText) left"
        case .overtime: "\(place.capitalizedFirst), \(clockText) past zero"
        }
    }
}
