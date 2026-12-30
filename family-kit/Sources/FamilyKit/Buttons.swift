import SwiftUI

/// The one orange button. Furthest right in a row.
public struct MainButton: View {
    let title: String, returnKey: Bool, action: () -> Void

    public init(_ title: String, returnKey: Bool = true, action: @escaping () -> Void) {
        self.title = title
        self.returnKey = returnKey
        self.action = action
    }

    public var body: some View {
        Button(action: action) { RowLabel(title: title) }
            .mainButtonStyle()
            .controlSize(.large)
            .keyboardShortcut(returnKey ? .defaultAction : nil)
    }
}

/// Cancel, Not Now and other second choices. Directly left of the main button.
public struct NeutralButton: View {
    let title: String, cancels: Bool, action: () -> Void

    /// `cancels` makes it answer to Esc.
    public init(_ title: String, cancels: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.cancels = cancels
        self.action = action
    }

    public var body: some View {
        Button(action: action) { RowLabel(title: title) }
            .neutralButtonStyle()
            .controlSize(.large)
            .keyboardShortcut(cancels ? .cancelAction : nil)
    }
}

/// Crimson words, or a filled crimson button for the last step of deleting for good. Never answers to Return.
public struct DeleteButton: View {
    @Environment(\.isEnabled) private var isEnabled
    let title: String, confirms: Bool, action: () -> Void

    public init(_ title: String, confirms: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.confirms = confirms
        self.action = action
    }

    public var body: some View {
        if confirms {
            Button(role: .destructive, action: action) { RowLabel(title: title) }
                .buttonStyle(FilledStyle(fill: Palette.danger, label: Palette.onDanger))
                .controlSize(.large)
        } else {
            Button(role: .destructive, action: action) { RowLabel(title: title).foregroundStyle(Palette.danger.color.opacity(isEnabled ? 1 : 0.4)) }
                .neutralButtonStyle()
                .controlSize(.large)
        }
    }
}

private struct RowLabel: View {
    let title: String
    var body: some View { Text(title).frame(minWidth: Measure.rowButtonMinWidth - 28) }
}

/// A filled button in one of our colours, with a label that can be read on it.
private struct FilledStyle: PrimitiveButtonStyle {
    let fill: Tint, label: Tint
    func makeBody(configuration: Configuration) -> some View { Filled(configuration: configuration, fill: fill, label: label) }

    private struct Filled: View {
        @Environment(\.appearsActive) private var isActive
        @Environment(\.isEnabled) private var isEnabled
        let configuration: PrimitiveButtonStyleConfiguration, fill: Tint, label: Tint

        var body: some View {
            Button(role: configuration.role, action: configuration.trigger) {
                // In a background window macOS drops the fill, so the label must go back to its usual colour too.
                if isActive, isEnabled { configuration.label.foregroundStyle(label.color) } else { configuration.label }
            }
            .buttonStyle(.borderedProminent)
            .tint(fill.color)
        }
    }
}

/// The Mac's grey button, also where the things around it are tinted orange.
private struct NeutralStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) { configuration.label }
            .buttonStyle(.bordered)
            .tint(nil as Color?)
    }
}

public extension View {
    /// The main orange look for a button of any size, such as one that changes its title.
    func mainButtonStyle() -> some View { buttonStyle(FilledStyle(fill: Palette.mainAction, label: Palette.onMainAction)) }

    /// The grey look, for a button inside something with another button style.
    func neutralButtonStyle() -> some View { buttonStyle(NeutralStyle()) }

    /// Orange switches, sliders and progress. Buttons stay grey unless they choose a style.
    func familyTint() -> some View { buttonStyle(NeutralStyle()).tint(Palette.highlight.color) }

    /// For pop-up menus inside something tinted. macOS writes their value in the tint, and orange is too light for small words.
    func plainMenu() -> some View { tint(nil as Color?) }

    /// 320 wide with 16 around it.
    func popoverFrame() -> some View { padding(Space.l).frame(width: Measure.popoverWidth).familyTint() }
}

/// Buttons at the right end of a row, 8 apart.
public struct ButtonRow<Buttons: View>: View {
    @ViewBuilder let buttons: Buttons
    public init(@ViewBuilder buttons: () -> Buttons) { self.buttons = buttons() }
    public var body: some View {
        HStack(spacing: Space.s) {
            Spacer(minLength: 0)
            buttons
        }
    }
}

/// The X for floating panels without a title bar. Top left. Closes without losing work.
public struct CloseButton: View {
    @State private var isOver = false
    let action: () -> Void
    public init(action: @escaping () -> Void) { self.action = action }

    public var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(isOver ? .primary : .secondary)
                .frame(width: 24, height: 24)
                .background(Palette.neutral.color, in: .circle)
                .frame(width: Measure.hitArea, height: Measure.hitArea)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isOver = $0 }
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("Close")
        .help("Close")
    }
}

/// The arrow at the top left. Also ⌘[.
public struct BackButton: View {
    @State private var isOver = false
    let action: () -> Void
    public init(action: @escaping () -> Void) { self.action = action }

    public var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.backward")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: Measure.hitArea, height: Measure.hitArea)
                .background(isOver ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .circle)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isOver = $0 }
        .keyboardShortcut("[", modifiers: .command)
        .accessibilityLabel("Back")
        .help("Back ⌘[")
    }
}
