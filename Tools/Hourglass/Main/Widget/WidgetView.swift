import FamilyKit
import HourglassCore
import SwiftUI

/// What the controller tells the view.
@MainActor @Observable
final class WidgetDisplay {
    var layout: WidgetLayout?
    var arrangement = WidgetArrangement.pomodoro
    var controlsOnHover = true
    var isHovered = false
    /// 2 for the second click of a double-click.
    @ObservationIgnored var clickCount = 1

    var showsControls: Bool { controlsOnHover && isHovered }
}

enum WidgetLayout: CaseIterable {
    case small, medium, large

    init?(_ size: WidgetSize) {
        switch size {
        case .off: return nil
        case .small: self = .small
        case .medium: self = .medium
        case .large: self = .large
        }
    }

    var size: CGSize {
        switch self {
        case .small: CGSize(width: 100, height: 36)
        case .medium: CGSize(width: 192, height: 72)
        case .large: CGSize(width: 176, height: 176)
        }
    }

    /// The second line, for when both timers are under way.
    static let lineHeight: CGFloat = 32

    func size(_ arrangement: WidgetArrangement) -> CGSize {
        CGSize(width: size.width, height: size.height + (arrangement == .both ? Self.lineHeight : 0))
    }

    var title: String {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        }
    }

    var choice: WidgetSize {
        switch self {
        case .small: .small
        case .medium: .medium
        case .large: .large
        }
    }

    var cornerRadius: CGFloat {
        switch self {
        case .small: 18
        case .medium, .large: Corner.panel
        }
    }
}

enum WidgetProgress {
    /// How much of the period under way is done, from 0 to 1. Uses the length it was started with,
    /// so changing the settings part-way does not move it.
    static func fraction(of state: TimerState, at now: ContinuousClock.Instant) -> Double {
        switch state.phase {
        case .idle: 0
        case .overtime: 1
        case .running, .paused:
            state.plannedLength > .zero ? min(1, max(0, state.elapsed(at: now) / state.plannedLength)) : 0
        }
    }
}

struct WidgetView: View {
    let timer: TimerModel
    /// The simple timer.
    var countdown: CountdownModel?
    let display: WidgetDisplay
    /// Another size, or off.
    let resize: (WidgetSize) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var state: TimerState { timer.state }
    /// The one in the main place.
    private var face: WidgetFace {
        if display.arrangement == .timer, let countdown { return WidgetFace(countdown) }
        var face = WidgetFace(timer)
        if let countdown {
            face.pressMain = { [timer] in if !countdown.answeredJustNow { timer.pressMain() } }
            face.pressOther = { [timer] in if !countdown.answeredJustNow { timer.pressOther() } }
        }
        return face
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch display.layout {
                case .small: small
                case .medium: medium
                case .large: large
                case nil: EmptyView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .pressable(face, display)
            if display.arrangement == .both, let countdown { line(WidgetFace(countdown)) }
        }
        .overlay {
            // An edge that shows over a background of the same shade.
            RoundedRectangle(cornerRadius: display.layout?.cornerRadius ?? 0, style: .circular)
                .strokeBorder(.separator)
        }
        // In at once, out in a moment.
        .animation(reduceMotion || display.showsControls ? nil : .easeOut(duration: 0.1), value: display.showsControls)
        .contextMenu { menu }
    }

    @ViewBuilder private var menu: some View {
        if display.arrangement != .pomodoro, let countdown {
            Button(countdown.state.isFinished ? "Done" : "\(countdown.mainAction.title) Timer", action: countdown.pressMain)
            if countdown.state.isFinished {
                Button("Repeat Timer", action: countdown.again)
            } else {
                Button("Add 1 Minute", action: countdown.addMinute).disabled(!countdown.canAdd)
                Button("Stop Timer", action: countdown.stop)
            }
            Divider()
        }
        if display.arrangement == .timer {
            Button("Start Pomodoro", action: timer.pressMain)
        } else {
            Button(timer.mainAction.title, action: timer.pressMain)
            Button(timer.otherAction.title, action: timer.pressOther)
            Divider()
            Button("Restart") { timer.send(.restart) }.disabled(state.phase == .idle)
            Button("Stop") { timer.send(.stop) }.disabled(state.phase == .idle)
        }
        Divider()
        ForEach(WidgetLayout.allCases, id: \.self) { layout in
            Toggle(layout.title, isOn: Binding { display.layout == layout } set: { _ in resize(layout.choice) })
        }
        Divider()
        Button("Hide Widget") { resize(.off) }
    }

    // MARK: Sizes

    /// Nothing covers the time: under the pointer, the ring shows what a click does.
    private var small: some View {
        HStack(spacing: 0) {
            ring(face, diameter: 22, width: 2.5, symbolSize: 9, showsAction: display.showsControls)
            Group { if face.isDone, display.arrangement == .timer { finishedWord } else { clock(face, size: 15, weight: .medium) } }
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity)
        }
        .padding(.leading, 7)
    }

    private var medium: some View {
        HStack(spacing: 12) {
            ring(face, diameter: 44, width: 4, symbolSize: 17)
            VStack(alignment: .leading, spacing: 0) {
                clock(face, size: 28, weight: .regular)
                nameOrControls(alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
    }

    private var large: some View {
        ZStack {
            ring(face, diameter: 148, width: 8, symbolSize: 0)
            VStack(spacing: 2) {
                symbol(face, size: 17).frame(height: 22)
                clock(face, size: 34, weight: .light)
                nameOrControls(alignment: .center)
            }
            // Clear of the ring, which is narrower where the name is.
            .frame(width: 112)
        }
    }

    /// The simple timer, under the Pomodoro.
    private func line(_ face: WidgetFace) -> some View {
        let isSmall = display.layout == .small
        return HStack(spacing: isSmall ? 0 : 8) {
            ring(face, diameter: 22, width: 2.5, symbolSize: 9, showsAction: display.showsControls)
            if isSmall {
                Group { if face.isDone { finishedWord } else { clock(face, size: 15, weight: .medium) } }.padding(.horizontal, 6).frame(maxWidth: .infinity)
            } else {
                if !face.isDone { clock(face, size: 15, weight: .medium).fixedSize() }
                label(face).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.leading, isSmall ? 7 : 14)
        .padding(.trailing, isSmall ? 0 : 14)
        .frame(height: WidgetLayout.lineHeight)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(face.spoken)
        .accessibilityValue(face.isDone ? "" : face.clock)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: face.main.title, face.pressMain)
        .accessibilityAction(named: face.other.title, face.pressOther)
        .pressable(face, display)
        .overlay(alignment: .top) { if !isSmall { Divider() } }
    }

    // MARK: Parts

    private func clock(_ face: WidgetFace, size: CGFloat, weight: Font.Weight) -> some View {
        Text(face.clock)
            .font(.system(size: size, weight: weight))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundStyle(face.isPaused ? AnyShapeStyle(Palette.quietText.color) : AnyShapeStyle(.primary))
            .accessibilityLabel(face.spoken)
            .accessibilityValue(face.clock)
            // The buttons only appear under the pointer.
            .accessibilityAction(named: face.main.title, face.pressMain)
            .accessibilityAction(named: face.other.title, face.pressOther)
            .accessibilityAction(named: "Hide Widget") { resize(.off) }
    }

    /// There is no room for a name in the small size.
    private var finishedWord: some View {
        Text("Done").font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.success.color)
            .accessibilityLabel(face.spoken)
            .accessibilityAction(named: face.main.title, face.pressMain)
            .accessibilityAction(named: face.other.title, face.pressOther)
    }

    private func label(_ face: WidgetFace) -> some View {
        Text(face.label)
            .foregroundStyle(face.isDone ? Palette.success.color : Palette.quietText.color)
            .font(.subheadline)
            .lineLimit(1)
    }

    private func nameOrControls(alignment: Alignment) -> some View {
        ZStack(alignment: alignment) {
            label(face)
                .minimumScaleFactor(0.8)
                .opacity(display.showsControls ? 0 : 1)
                .accessibilityHidden(true)
            // The first circle lines up with the time above it, not its click area.
            if display.showsControls { controls.offset(x: alignment == .leading ? -2 : 0) }
        }
        // The buttons take clicks a little beyond this, without moving anything.
        .frame(height: 24)
    }

    private var controls: some View {
        HStack(spacing: 0) {
            control(face.main, 24, action: face.pressMain)
            control(face.other, 24, action: face.pressOther)
        }
        .transition(.opacity)
    }

    private func control(_ does: TimerAction, _ side: CGFloat, action: @escaping () -> Void) -> some View {
        Button(does.title, systemImage: does.symbol, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(WidgetButtonStyle(side: side))
            .help(does.title)
    }

    private func symbol(_ face: WidgetFace, size: CGFloat, showsAction: Bool = false) -> some View {
        let name = showsAction ? face.main.symbol : face.symbol
        return Image(systemName: name)
            // The cup is wide, and its corners would touch the ring.
            .font(.system(size: name.hasPrefix("cup") ? size * 0.85 : size, weight: name == "checkmark" ? .bold : .medium))
            .foregroundStyle(face.tint)
            .accessibilityHidden(true)
    }

    private func ring(_ face: WidgetFace, diameter: CGFloat, width: CGFloat, symbolSize: CGFloat, showsAction: Bool = false) -> some View {
        let done = face.fraction
        // Its round ends reach past the line, and would close the ring early.
        let ends = width * 1.25 / (.pi * (diameter - width))
        return ZStack {
            Circle().inset(by: width / 2).stroke(.quaternary, lineWidth: width)
            Circle().inset(by: width / 2).trim(from: 0, to: done < 1 ? done * (1 - ends) : 1)
                .stroke(face.tint, style: StrokeStyle(lineWidth: width, lineCap: done > 0 ? .round : .butt))
                .rotationEffect(.degrees(-90))
            if symbolSize > 0 { symbol(face, size: symbolSize, showsAction: showsAction) }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}

private extension View {
    /// Works the timer from anywhere outside the buttons. A drag never gets this far.
    func pressable(_ face: WidgetFace, _ display: WidgetDisplay) -> some View {
        contentShape(.rect)
            // Or a double-click would start and pause at once.
            .onTapGesture { if display.clickCount < 2 { face.pressMain() } }
            .help(face.main.title)
    }
}

private struct WidgetButtonStyle: ButtonStyle {
    let side: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: side * 0.42, weight: .semibold))
            .frame(width: side, height: side)
            .background(configuration.isPressed ? .tertiary : .quaternary, in: .circle)
            .frame(width: max(side, Measure.hitArea), height: max(side, Measure.hitArea))
            .contentShape(.rect)
    }
}

extension Palette {
    /// Breaks, in the widget and the statistics: the lilac of the app's icon, deep enough to see on white.
    static let breaks = Tint(0x7A5CE0, 0xC6B4FF)
}
