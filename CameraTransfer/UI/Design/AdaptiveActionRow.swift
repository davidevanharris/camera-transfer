import SwiftUI

/// One action in an adaptive row.
struct RowAction: Identifiable {
    let id: String
    let title: String
    let symbol: String
    var isDestructive = false
    var isDisabled = false
    /// In a quiet row: the one action that gets a filled capsule (the fastest way through the task).
    var isEmphasized = false
    /// Spoken label when only the icon shows (defaults to the title).
    var accessibilityLabel: String? = nil
    let action: () -> Void
}

extension DynamicTypeSize {
    /// Index into `ControlLayout.sizeNames` (0 = xSmall, 3 = Large, 11 = AX5).
    var layoutIndex: Int {
        switch self {
        case .xSmall: return 0
        case .small: return 1
        case .medium: return 2
        case .large: return 3
        case .xLarge: return 4
        case .xxLarge: return 5
        case .xxxLarge: return 6
        case .accessibility1: return 7
        case .accessibility2: return 8
        case .accessibility3: return 9
        case .accessibility4: return 10
        case .accessibility5: return 11
        @unknown default: return 3
        }
    }
}

/// A row of secondary actions that never squeezes: labelled buttons when they fit on one line each,
/// icons only when they don't, and one labelled menu at the largest sizes (see `ControlLayout`).
struct AdaptiveActionRow: View {
    let actions: [RowAction]
    /// The width the row may use.
    let width: CGFloat
    let menuTitle: String
    var menuSymbol = "ellipsis.circle"
    /// Icons alone only where every symbol is standard (zoom, compare, info); otherwise a menu.
    var allowsIconsOnly = true
    var style: Style = .bordered
    /// The menu (when the actions do not fit) shows only its symbol; its title stays its spoken label. For a narrow
    /// band beside other buttons (Burst Review on an iPad in landscape with the burst list open).
    var menuIconOnly = false

    enum Style {
        /// Every action in a grey capsule (one-handed review, where each is a thumb target).
        case bordered
        /// Plain text buttons, as in a system toolbar; only an emphasized action gets a capsule.
        case quiet
    }
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let arrangement = ControlLayout.arrangement(titles: actions.map(\.title), available: Double(width),
                                                    sizeIndex: typeSize.layoutIndex, allowsIconsOnly: allowsIconsOnly)
        switch arrangement {
        case .labelled:
            HStack(spacing: 8) {
                ForEach(actions) { item in
                    button(item, iconOnly: false)
                }
            }
        case .twoRows(let half):
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(actions.prefix(half)) { item in button(item, iconOnly: false) }
                }
                HStack(spacing: 8) {
                    ForEach(actions.suffix(from: half)) { item in button(item, iconOnly: false) }
                }
            }
        case .iconsOnly:
            HStack(spacing: 8) {
                ForEach(actions) { item in
                    button(item, iconOnly: true)
                }
            }
        case .menu:
            Menu {
                ForEach(actions) { item in
                    Button(role: item.isDestructive ? .destructive : nil, action: item.action) {
                        Label(item.title, systemImage: item.symbol)
                    }
                    .disabled(item.isDisabled)
                }
            } label: {
                Label(menuTitle, systemImage: menuSymbol)
                    .labelStyle(AdaptiveLabelStyle(iconOnly: menuIconOnly))
                    .frame(maxWidth: menuIconOnly ? nil : .infinity, minHeight: 44)
                    .frame(minWidth: menuIconOnly ? 44 : nil)
            }
            .accessibilityLabel(menuTitle)
            .help(menuTitle)
            .buttonStyle(.bordered)
            .buttonBorderShape(.roundedRectangle(radius: Radius.button))
        }
    }

    private func button(_ item: RowAction, iconOnly: Bool) -> some View {
        Group {
            if style == .quiet && !item.isEmphasized {
                Button(role: item.isDestructive ? .destructive : nil, action: item.action) {
                    label(item, iconOnly: iconOnly).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            } else {
                // In a quiet row the emphasized capsule hugs its label; in a bordered row every capsule
                // fills its share of the width.
                Button(role: item.isDestructive ? .destructive : nil, action: item.action) {
                    label(item, iconOnly: iconOnly, fills: style == .bordered)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.roundedRectangle(radius: Radius.button))
                .frame(maxWidth: .infinity)
            }
        }
        .disabled(item.isDisabled)
        .accessibilityLabel(item.accessibilityLabel ?? item.title)
    }

    private func label(_ item: RowAction, iconOnly: Bool, fills: Bool = true) -> some View {
        Label(item.title, systemImage: item.symbol)
            .labelStyle(AdaptiveLabelStyle(iconOnly: iconOnly))
            .lineLimit(1)
            .fixedSize(horizontal: !iconOnly, vertical: false)
            .padding(.horizontal, fills ? 0 : Spacing.xs)
            .frame(maxWidth: fills ? .infinity : nil, minHeight: fills ? 44 : 32)
    }
}

/// Title and icon, or the icon alone (the title stays the accessibility label).
struct AdaptiveLabelStyle: LabelStyle {
    let iconOnly: Bool

    func makeBody(configuration: Configuration) -> some View {
        if iconOnly {
            configuration.icon
        } else {
            HStack(spacing: 6) {
                configuration.icon
                configuration.title
            }
        }
    }
}

/// The primary decisions, always large and in the thumb zone: Undo and Favorite as round icon buttons,
/// Reject and Keep as wide rounded buttons with their label when it fits on one line, otherwise a large symbol.
/// The filled button is the frame's mark: Keep fills green only on a kept frame, Reject fills red only on a
/// rejected one, and an unmarked frame shows both unfilled (a green Keep on an unmarked frame read as
/// "already kept"). The row never grows wider than `maxWidth`, so on
/// an iPad it stays a compact group in the centre instead of two slabs across the screen.
struct DecisionRow: View {
    let width: CGFloat
    let canUndo: Bool
    let isFavorite: Bool
    /// The shown frame's mark: decides which button, if any, is filled.
    var decision: CullDecision = .undecided
    var height: CGFloat = 54
    var maxWidth: CGFloat = 520
    let onUndo: () -> Void
    let onReject: () -> Void
    let onKeep: () -> Void
    let onFavorite: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let scale = ControlLayout.textScale(sizeIndex: typeSize.layoutIndex)
        let side = CGFloat(min(64, max(Double(max(height, 44)), 44 * scale)))
        let spacing: CGFloat = 8
        let rowWidth = min(width, maxWidth)
        let available = Double(rowWidth - side * 2 - spacing * 3)
        let labelled = ControlLayout.arrangement(titles: ["Reject", "Keep"], available: available, sizeIndex: typeSize.layoutIndex) == .labelled
        HStack(spacing: spacing) {
            roundButton(symbol: "arrow.uturn.backward", label: "Undo", size: side, tint: .primary, action: onUndo)
                .disabled(!canUndo)
                .opacity(canUndo ? 1 : 0.4)
            wideButton("Reject", symbol: "xmark", selected: decision == .reject, fill: .red, symbolTint: .red,
                       labelled: labelled, height: side, action: onReject)
            wideButton("Keep", symbol: "checkmark", selected: decision == .keep, fill: .green, symbolTint: .green,
                       labelled: labelled, height: side, action: onKeep)
            roundButton(symbol: isFavorite ? "heart.fill" : "heart", label: isFavorite ? "Remove Favorite" : "Favorite",
                        size: side, tint: isFavorite ? .pink : .primary, action: onFavorite)
        }
        .frame(maxWidth: maxWidth)
    }

    private func roundButton(symbol: String, label: String, size: CGFloat, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
        }
        .buttonStyle(DecisionButtonStyle(fill: Color.dsFill))
        .accessibilityLabel(label)
    }

    private func wideButton(_ title: String, symbol: String, selected: Bool, fill: Color, symbolTint: Color,
                            labelled: Bool, height: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font((labelled ? Font.headline : Font.title2).weight(.bold))
                    .foregroundStyle(selected ? Color.black : symbolTint)
                if labelled {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(selected ? Color.black : Color.primary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: height)
        }
        .buttonStyle(DecisionButtonStyle(fill: selected ? fill : Color.dsFill))
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(title == "Keep" ? "Or swipe up on the photo." : "Or swipe down on the photo.")
    }
}

/// A rounded button with a fill and a press state (dims and shrinks a little; no shrink with Reduce Motion).
struct DecisionButtonStyle: ButtonStyle {
    let fill: Color

    func makeBody(configuration: Configuration) -> some View {
        DecisionButtonBody(configuration: configuration, fill: fill)
    }
}

private struct DecisionButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let fill: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .background(fill, in: RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
