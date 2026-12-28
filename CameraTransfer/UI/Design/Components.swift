import SwiftUI
import UIKit

// Shared components. Screens are built from these so spacing, shapes and states stay consistent.

// MARK: - Surfaces

extension View {
    /// A card: padded content on the surface colour with continuous corners.
    func dsCard(padding: CGFloat = Spacing.l) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Color.dsSeparator, lineWidth: 0.5))
    }

    /// Floating bar background: Liquid Glass on iOS 26 and later, a material before, and a solid
    /// surface with Reduce Transparency or Increase Contrast.
    func dsFloatingBar(cornerRadius: CGFloat = 26) -> some View {
        modifier(FloatingBarBackground(cornerRadius: cornerRadius))
    }

    /// Centres content in a readable column on wide screens (iPad).
    func dsReadableWidth() -> some View {
        frame(maxWidth: Spacing.readableWidth).frame(maxWidth: .infinity)
    }
}

struct FloatingBarBackground: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency || contrast == .increased {
            content
                .background(Color.dsSurface, in: shape)
                .overlay(shape.strokeBorder(Color.dsSeparator, lineWidth: 1))
        } else {
            translucent(content, shape: shape)
        }
    }

    @ViewBuilder
    private func translucent(_ content: Content, shape: RoundedRectangle) -> some View {
        if #available(iOS 26.0, *) {
            // A light backdrop under the glass keeps text legible over bright, colourful photos.
            content
                .background(Color.dsSurface.opacity(0.7), in: shape)
                .glassEffect(.regular, in: shape)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(Color.dsSeparator, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        }
    }
}

/// A vertical stack of cards on the grouped background, scrolling, with screen margins.
struct CardScroll<Content: View>: View {
    var spacing: CGFloat = Spacing.l
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                content
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.top, Spacing.s)
            .padding(.bottom, Spacing.xxl)
            .dsReadableWidth()
        }
        .background(Color.dsBackground)
    }
}

// MARK: - Icons

/// An SF Symbol on a tinted rounded square (camera rows, settings rows).
struct IconTile: View {
    let symbol: String
    var tint: Color = .accentColor
    var size: CGFloat = 44
    /// Graphite tile with the symbol in `tint` (settings rows) instead of a soft tint.
    var solid = false

    var body: some View {
        // Instrument look: a graphite tile with a hairline edge and the symbol in the row's colour
        // (solid tiles), or a faint tint of it (soft tiles). Corners are a little tighter than stock iOS.
        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            .fill(solid ? AnyShapeStyle(Color.dsFill) : AnyShapeStyle(tint.opacity(0.15)))
            .overlay {
                if solid {
                    RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                        .strokeBorder(Color.dsSeparator, lineWidth: 0.5)
                }
            }
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Status

/// A short status in a capsule: symbol + text, tinted by tone (never colour alone).
struct StatusPill: View {
    let text: String
    var tone: StatusTone = .neutral
    var symbol: String?

    var body: some View {
        Label {
            Text(text)
                .foregroundStyle(.primary)
                .lineLimit(1)
        } icon: {
            Image(systemName: symbol ?? tone.symbol)
                .foregroundStyle(tone.color)
                .imageScale(.small)
        }
        .font(.footnote.weight(.medium))
        .labelStyle(.titleAndIcon)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(tone == .neutral ? Color.dsFill : tone.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Headers

/// A section title above cards, with an optional trailing control.
struct DSSectionHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(headline: title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(.dsSecondary)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: Spacing.s)
            trailing
        }
        .padding(.top, Spacing.s)
    }
}

extension DSSectionHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// Title row of a card: symbol, title, optional trailing view.
struct CardHeader<Trailing: View>: View {
    let title: String
    let symbol: String
    var tint: Color = .accentColor
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Spacing.m) {
            Label {
                Text(title).font(.dsCardTitle)
            } icon: {
                Image(systemName: symbol).foregroundStyle(tint)
            }
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Spacing.s)
            trailing
        }
    }
}

extension CardHeader where Trailing == EmptyView {
    init(title: String, symbol: String, tint: Color = .accentColor) {
        self.init(title: title, symbol: symbol, tint: tint) { EmptyView() }
    }
}

// MARK: - Buttons

/// Full-width (or hugging) instrument button (rounded rectangle). `.primary` is the one tinted action of a view;
/// `.secondary` is neutral; `.tinted` is the accent on a light accent fill (a second action that still
/// reads as tappable beside the primary); `.destructive` is red text on the neutral fill.
struct DSButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, tinted, destructive }
    /// The accent's share of a tinted button's fill.
    static let tintedFillOpacity = 0.16
    var kind: Kind = .primary
    var fullWidth = true
    var compact = false
    /// Padding beside the label (nil: the default for the size). Bottom-bar pairs use less so a label fits a
    /// narrower button on one line.
    var labelPadding: CGFloat? = nil
    /// Minimum height (nil: 50, or 44 when compact). Bottom bars grow it with the text size.
    var minHeight: CGFloat? = nil

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font((compact ? Font.subheadline : Font.body).weight(.semibold))
            // Never force a label wider than the screen: long labels wrap onto a second line
            // (a fixed horizontal size here once pushed a whole screen off both edges).
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.center)
            .foregroundStyle(foreground)
            .padding(.horizontal, labelPadding ?? (compact ? Spacing.l : Spacing.xl))
            .padding(.vertical, compact ? Spacing.s : Spacing.m)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: minHeight ?? (compact ? HitTarget.minimum : 50))
            .background(background, in: RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    private var foreground: Color {
        guard isEnabled else { return Color(uiColor: .tertiaryLabel) }
        switch kind {
        case .primary: return .dsOnAccent
        case .secondary: return .primary
        case .tinted: return .dsTintedLabel
        case .destructive: return .dsDanger
        }
    }

    private var background: Color {
        guard isEnabled else { return .dsFill }
        switch kind {
        case .primary: return .dsAccent
        case .tinted: return Color.dsAccent.opacity(Self.tintedFillOpacity)
        case .secondary, .destructive: return .dsFill
        }
    }
}

extension ButtonStyle where Self == DSButtonStyle {
    static var dsPrimary: DSButtonStyle { DSButtonStyle(kind: .primary) }
    static var dsSecondary: DSButtonStyle { DSButtonStyle(kind: .secondary) }
    static var dsDestructive: DSButtonStyle { DSButtonStyle(kind: .destructive) }
    static func ds(_ kind: DSButtonStyle.Kind, fullWidth: Bool = true, compact: Bool = false) -> DSButtonStyle {
        DSButtonStyle(kind: kind, fullWidth: fullWidth, compact: compact)
    }
}

/// A tappable row inside a card or on its own: icon tile, title, subtitle, chevron.
struct NavigationRowLabel: View {
    let title: String
    var subtitle: String?
    let symbol: String
    var tint: Color = .accentColor
    var value: String?

    var body: some View {
        HStack(spacing: Spacing.m) {
            IconTile(symbol: symbol, tint: tint, size: 36)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.dsSecondary)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Spacing.s)
            if let value {
                Text(value)
                    .font(.dsSecondary)
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: HitTarget.minimum)
        .contentShape(Rectangle())
    }
}

/// Settings-style label: a small solid icon tile and a title.
struct SettingsLabel: View {
    let title: String
    let symbol: String
    var tint: Color = .accentColor

    var body: some View {
        Label {
            Text(title)
        } icon: {
            IconTile(symbol: symbol, tint: tint, size: 29, solid: true)
        }
    }
}

// MARK: - Progress

/// A long job: title, optional detail, progress bar and Cancel.
struct ProgressRow: View {
    let title: String
    var detail: String?
    /// 0...1, or nil for an indeterminate spinner.
    var value: Double?
    var cancelTitle = "Cancel"
    var onCancel: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            // The title never truncates: one line beside the button when it fits, else it wraps
            // with the button below it.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                    if value == nil {
                        ProgressView()
                    }
                    titleText.fixedSize()
                    Spacer(minLength: Spacing.s)
                    cancelButton
                }
                VStack(alignment: .leading, spacing: Spacing.s) {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                        if value == nil {
                            ProgressView()
                        }
                        titleText.fixedSize(horizontal: false, vertical: true)
                    }
                    cancelButton
                }
            }
            if let value {
                ProgressView(value: min(1, max(0, value)))
                    .tint(.accentColor)
            }
            if let detail {
                Text(detail)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var titleText: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .monospaced()
    }

    @ViewBuilder
    private var cancelButton: some View {
        if let onCancel {
            Button(cancelTitle, role: .cancel, action: onCancel)
                .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
        }
    }
}

// MARK: - Empty states

/// Empty, first-run or nothing-to-show state: symbol, title, message and up to two actions.
struct EmptyStateView<Actions: View>: View {
    let symbol: String
    let title: String
    var message: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: Spacing.m) {
            Image(systemName: symbol)
                .font(.system(size: 44, weight: .regular))
                .foregroundStyle(.secondary)
                .padding(.bottom, Spacing.xs)
                .accessibilityHidden(true)
            Text(headline: title)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(.dsSecondary)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: Spacing.s) {
                actions
            }
            .padding(.top, Spacing.s)
            .frame(maxWidth: 360)
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.xxl)
        .frame(maxWidth: .infinity)
    }
}

extension EmptyStateView where Actions == EmptyView {
    init(symbol: String, title: String, message: String? = nil) {
        self.init(symbol: symbol, title: title, message: message) { EmptyView() }
    }
}

// MARK: - Banners

/// Inline message for errors, warnings, information and permission prompts.
struct Banner: View {
    enum Kind {
        case info, success, warning, error, permission

        var tone: StatusTone {
            switch self {
            case .info, .permission: return .active
            case .success: return .success
            case .warning: return .warning
            case .error: return .danger
            }
        }

        var symbol: String {
            switch self {
            case .info: return "info.circle.fill"
            case .success: return "checkmark.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .error: return "exclamationmark.octagon.fill"
            case .permission: return "hand.raised.fill"
            }
        }
    }

    let kind: Kind
    var title: String?
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?
    var onDismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            Image(systemName: kind.symbol)
                .font(.title3)
                .foregroundStyle(kind.tone.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                if let title {
                    Text(title).font(.subheadline.weight(.semibold))
                }
                // Primary, also under a title: a banner's message says what to do ("choose Full Access in iOS
                // Settings"), and grey made the instruction the faintest line on the screen.
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .buttonStyle(.ds(kind == .error ? .secondary : .primary, fullWidth: false, compact: true))
                        .padding(.top, Spacing.xs)
                }
            }
            Spacer(minLength: 0)
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                }
                .buttonStyle(.plain)
                .padding(.top, -Spacing.m)
                .padding(.trailing, -Spacing.m)
                .accessibilityLabel("Dismiss")
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(kind.tone.color.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.card - 4, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.card - 4, style: .continuous)
                .strokeBorder(kind.tone.color.opacity(0.25), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        // Read aloud when it appears or its message changes: VoiceOver users would otherwise only find it by
        // exploring. Not for the standing permission explanations, which are part of the screen.
        .onAppear { announce(message) }
        .onChange(of: message) { _, new in announce(new) }
    }

    private func announce(_ text: String) {
        guard kind != .permission else { return }
        AccessibilityNotification.Announcement(title.map { "\($0). \(text)" } ?? text).post()
    }
}

// MARK: - Steps and values

/// Numbered instructions.
struct StepList: View {
    let steps: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                    Text("\(index + 1)")
                        .font(.footnote.weight(.bold).monospaced())
                        .foregroundStyle(Color.accentColor)
                        .frame(minWidth: 24, minHeight: 24)
                        .background(Color.accentColor.opacity(0.14), in: Circle())
                        .accessibilityHidden(true)
                    Text(step)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Step \(index + 1). \(step)")
            }
        }
    }
}

/// A label with a technical value and a Copy button (Wi-Fi password, FTP address, ...).
struct CopyableValueRow: View {
    let title: String
    let value: String
    var monospaced = true
    var canCopy = true
    /// A password: copied to this device only (no Universal Clipboard) and cleared after two minutes.
    var isSecret = false

    @State private var copied = false

    var body: some View {
        HStack(spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(monospaced ? .dsCode : .body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Spacing.s)
            if canCopy {
                Button {
                    if isSecret {
                        SecretPasteboard.copy(value)
                    } else {
                        UIPasteboard.general.string = value
                    }
                    copied = true
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.body)
                        .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(copied ? "\(title) copied" : "Copy \(title)")
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Two-column fact row (label left, value right) used in cards.
struct FactRow: View {
    let title: String
    let value: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).foregroundStyle(.secondary)
                Spacer(minLength: Spacing.m)
                Text(value).monospaced().multilineTextAlignment(.trailing)
            }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title).foregroundStyle(.secondary)
                Text(value).monospaced()
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

/// Collapsible card section ("How to connect", "Set up the camera").
struct DisclosureCard<Content: View>: View {
    let title: String
    let symbol: String
    @Binding var isExpanded: Bool
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.25)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: Spacing.m) {
                    Label {
                        Text(title).font(.dsCardTitle).foregroundStyle(.primary)
                    } icon: {
                        Image(systemName: symbol).foregroundStyle(Color.accentColor)
                    }
                    Spacer(minLength: Spacing.s)
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                }
                .frame(minHeight: HitTarget.minimum)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint(isExpanded ? "Collapses the section" : "Expands the section")
            if isExpanded {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    content
                }
                .padding(.top, Spacing.s)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}

/// Small explanatory text under a card or control.
struct Footnote: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Photo grid density

/// Thumbnail size of the photo grids, shared and remembered. Columns follow the available width:
/// each level is a target thumbnail size, so a Pro Max shows more columns than a small iPhone, an
/// unfolded or iPad window more still, and nothing is ever cramped.
enum PhotoGridDensity {
    static let key = "photoGridDensity"
    /// Target thumbnail widths in points, largest first.
    static let targets: [CGFloat] = [180, 128, 100, 78, 60]
    static let defaultLevel = 2
    static let spacing: CGFloat = 2

    static func columns(level: Int) -> [GridItem] {
        let target = targets[max(0, min(targets.count - 1, level))]
        return [GridItem(.adaptive(minimum: target * 0.85, maximum: target * 1.3), spacing: spacing)]
    }

    /// Pinching out (bigger) lowers the level, pinching in raises it.
    static func level(after level: Int, magnification: CGFloat) -> Int {
        if magnification > 1.15 { return max(0, level - 1) }
        if magnification < 0.87 { return min(targets.count - 1, level + 1) }
        return level
    }
}

extension View {
    /// Pinch to change the thumbnail size (with buttons for VoiceOver users).
    func photoGridPinch(level: Binding<Int>) -> some View {
        simultaneousGesture(
            MagnifyGesture().onEnded { value in
                // The whole grid reflows: no animation with Reduce Motion.
                withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .snappy(duration: 0.25)) {
                    level.wrappedValue = PhotoGridDensity.level(after: level.wrappedValue, magnification: value.magnification)
                }
            }
        )
        .accessibilityAction(named: "Larger thumbnails") {
            level.wrappedValue = max(0, level.wrappedValue - 1)
        }
        .accessibilityAction(named: "Smaller thumbnails") {
            level.wrappedValue = min(PhotoGridDensity.targets.count - 1, level.wrappedValue + 1)
        }
    }
}
