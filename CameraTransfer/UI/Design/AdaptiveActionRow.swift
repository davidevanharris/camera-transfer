import SwiftUI

/// One action in an adaptive row.
struct RowAction: Identifiable {
    let id: String
    let title: String
    let symbol: String
    var isDestructive = false
    var isDisabled = false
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
        case .twoRows:
            let half = (actions.count + 1) / 2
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
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
        }
    }

    private func button(_ item: RowAction, iconOnly: Bool) -> some View {
        Button(role: item.isDestructive ? .destructive : nil, action: item.action) {
            Label(item.title, systemImage: item.symbol)
                .labelStyle(AdaptiveLabelStyle(iconOnly: iconOnly))
                .lineLimit(1)
                .fixedSize(horizontal: !iconOnly, vertical: false)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(item.isDisabled)
        .accessibilityLabel(item.accessibilityLabel ?? item.title)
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
/// Reject and Keep as wide buttons with their label when it fits on one line, otherwise a large symbol.
struct DecisionRow: View {
    let width: CGFloat
    let canUndo: Bool
    let isFavorite: Bool
    var height: CGFloat = 54
    let onUndo: () -> Void
    let onReject: () -> Void
    let onKeep: () -> Void
    let onFavorite: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let scale = ControlLayout.textScale(sizeIndex: typeSize.layoutIndex)
        let round = CGFloat(min(64, max(50, 44 * scale)))
        let spacing: CGFloat = 8
        let available = Double(width - round * 2 - spacing * 3)
        let labelled = ControlLayout.arrangement(titles: ["Reject", "Keep"], available: available, sizeIndex: typeSize.layoutIndex) == .labelled
        HStack(spacing: spacing) {
            roundButton(symbol: "arrow.uturn.backward", label: "Undo", size: round, tint: canUndo ? .accentColor : .secondary, action: onUndo)
                .disabled(!canUndo)
            wideButton("Reject", symbol: "xmark", color: .red, labelled: labelled, action: onReject)
            wideButton("Keep", symbol: "checkmark", color: .green, labelled: labelled, action: onKeep)
            roundButton(symbol: isFavorite ? "heart.fill" : "heart", label: isFavorite ? "Remove Favorite" : "Favorite",
                        size: round, tint: .pink, action: onFavorite)
        }
    }

    private func roundButton(symbol: String, label: String, size: CGFloat, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func wideButton(_ title: String, symbol: String, color: Color, labelled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(AdaptiveLabelStyle(iconOnly: !labelled))
                .font(labelled ? .headline : .title2.weight(.bold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: max(height, 44))
        }
        .buttonStyle(.borderedProminent)
        .tint(color)
        .accessibilityLabel(title)
        .accessibilityHint(title == "Keep" ? "Or swipe up on the photo." : "Or swipe down on the photo.")
    }
}
