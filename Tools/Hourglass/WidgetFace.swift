import FamilyKit
import HourglassCore
import SwiftUI

/// Which timers the widget shows.
enum WidgetArrangement { case pomodoro, timer, both }

/// What the widget shows of one timer, and what a click on it does.
@MainActor
struct WidgetFace {
    var clock: String
    /// Under the time, or beside it.
    var label: String
    var isDone = false, isPaused = false
    /// For VoiceOver.
    var spoken: String
    var tint: Color
    var symbol: String
    var fraction: Double
    var main: TimerAction, pressMain: () -> Void
    var other: TimerAction, pressOther: () -> Void

    init(_ timer: TimerModel) {
        let state = timer.state
        clock = timer.clockText
        isDone = timer.waiting != nil
        isPaused = state.isPaused
        label = if let end = timer.waiting { end.title } else {
            switch state.phase {
            case .idle: state.period == .session ? "Ready for session" : "Ready for break"
            case .paused: "Paused"
            case .running, .overtime: state.period.name.capitalizedFirst
            }
        }
        spoken = isPaused ? "\(state.period.name.capitalizedFirst), paused" : label
        tint = Self.tint(isDone, isPaused, state.period == .session ? Palette.highlight : Palette.breaks)
        // Each state has its own symbol as well as colour.
        symbol = if isDone { "checkmark" } else {
            switch state.phase {
            case .idle: "play.fill"
            case .paused: "pause.fill"
            case .running, .overtime: state.period == .session ? "hourglass" : "cup.and.saucer.fill"
            }
        }
        fraction = isDone ? 1 : WidgetProgress.fraction(of: state, at: .now)
        main = timer.mainAction
        pressMain = timer.pressMain
        other = timer.otherAction
        pressOther = timer.pressOther
    }

    init(_ countdown: CountdownModel) {
        let state = countdown.state, words = countdown.words
        clock = countdown.clockText
        isDone = state.isFinished
        isPaused = state.isPaused
        label = isDone ? words.done : isPaused && state.name.isEmpty ? "Paused" : words.title
        spoken = isDone ? words.done : isPaused ? "\(words.title), paused" : words.title
        tint = Self.tint(isDone, isPaused, Palette.countdown)
        symbol = isDone ? "checkmark" : isPaused ? "pause.fill" : "timer"
        fraction = state.fraction(at: countdown.now)
        main = countdown.mainAction
        pressMain = countdown.pressMain
        other = isDone ? ("Repeat", "arrow.clockwise") : ("Add 1 Minute", "plus")
        pressOther = isDone ? countdown.again : countdown.addMinute
    }

    private static func tint(_ isDone: Bool, _ isPaused: Bool, _ usual: Tint) -> Color {
        (isDone ? Palette.success : isPaused ? Palette.quietText : usual).color
    }
}
