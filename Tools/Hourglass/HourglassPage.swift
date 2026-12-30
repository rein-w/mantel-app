import FamilyKit
import HourglassCore
import SwiftUI

/// The two halves of Hourglass's page.
enum HourglassHalf: String, CaseIterable {
    case pomodoro, timer
    static let key = "page"
}

extension TimerModel {
    /// Started, or with something waiting for the person, such as a break they skipped to.
    var isUnderWay: Bool { state.phase != .idle || waiting != nil || state.period != .session }
}

extension Palette {
    /// The simple timer, wherever it stands beside the orange session.
    static let countdown = Tint(0x1D62C9, 0x6BA6FF)
}

/// Pomodoro or Timer. The half that isn't showing says how its timer is doing.
struct HalfSwitch: View {
    let app: AppModel
    /// Lighter than what it lies on, in light and dark.
    private static let raised = Tint(0xFFFFFF, 0x5E5E63)

    var body: some View {
        HStack(spacing: 2) {
            half(.pomodoro, "Pomodoro", clock: app.timer.state.phase == .idle ? nil : app.timer.clockText,
                 isDone: app.timer.waiting != nil, isPaused: app.timer.state.isPaused, tint: app.timer.state.period == .session ? Palette.orangeText : Palette.breaks)
            half(.timer, "Timer", clock: app.countdown.state.isIdle ? nil : app.countdown.clockText,
                 isDone: app.countdown.state.isFinished, isPaused: app.countdown.state.isPaused, tint: Palette.countdown)
        }
        .padding(2)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: Space.s))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Which timer")
    }

    private func half(_ half: HourglassHalf, _ title: String, clock: String?, isDone: Bool, isPaused: Bool, tint: Tint) -> some View {
        let isShown = app.page == half
        let spoken = isShown ? title : isDone ? "\(title), done" : clock.map { "\(title), \($0)\(isPaused ? ", paused" : "")" } ?? title
        return Button { app.page = half } label: {
            HStack(spacing: 6) {
                Text(title).fontWeight(isShown ? .semibold : .regular)
                if !isShown, isDone {
                    Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(Palette.success.color)
                } else if !isShown, let clock {
                    Text(clock).monospacedDigit().foregroundStyle(isPaused ? Palette.quietText.color : tint.color)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: Measure.hitArea - 4)
            .background(isShown ? AnyShapeStyle(Self.raised.color.shadow(.drop(color: .black.opacity(0.15), radius: 1, y: 0.5))) : AnyShapeStyle(.clear), in: .rect(cornerRadius: Corner.small))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }
}
