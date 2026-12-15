import SwiftUI
import UIKit

/// How the states look (docs/STATUS-LANGUAGE.md). Colour is on the icon only, always with a word.
/// Values from the design spec v2 (contrast-checked on white and on dark grey).
enum StatusStyle {
    static let green = Color.shellDynamic(light: 0x248A3D, dark: 0x30D158)
    static let amber = Color.shellDynamic(light: 0xB86A00, dark: 0xFF9F0A)
    static let red = Color.shellDynamic(light: 0xD92D20, dark: 0xFF6961)
    static let grey = Color.shellDynamic(light: 0x636366, dark: 0x98989D)

    static func color(_ kind: StatusKind) -> Color {
        switch kind {
        case .preparing, .running: return .accentColor
        case .waiting, .paused, .nothingNew, .stopped: return grey
        case .needsYou, .partlyDone: return amber
        case .couldnt: return red
        case .done: return green
        }
    }

    static func tone(_ kind: StatusKind) -> StatusTone {
        switch kind {
        case .done: return .success
        case .needsYou, .partlyDone: return .warning
        case .couldnt: return .danger
        case .preparing, .running: return .active
        case .waiting, .paused, .nothingNew, .stopped: return .neutral
        }
    }
}

extension Color {
    /// A colour with separate light and dark values (0xRRGGBB).
    static func shellDynamic(light: UInt32, dark: UInt32) -> Color {
        func make(_ value: UInt32) -> UIColor {
            UIColor(red: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                    blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        }
        let lightColor = make(light), darkColor = make(dark)
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? darkColor : lightColor })
    }
}

/// Symbol + word ("✓ Done"), optionally with a custom word ("Imported 18"). Running shows a small
/// progress ring (or a spinner) in place of the symbol.
struct StatusLabel: View {
    let kind: StatusKind
    var text: String?
    var progress: Double?
    var font: Font = .footnote.weight(.semibold)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Spacing.xs) {
            icon
                .accessibilityHidden(true)
            Text(text ?? kind.word)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(font)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder
    private var icon: some View {
        if kind == .running || kind == .preparing {
            if let progress {
                ProgressRing(progress: progress)
                    .frame(width: 14, height: 14)
            } else if reduceMotion {
                Image(systemName: kind.symbol).foregroundStyle(StatusStyle.color(kind))
            } else {
                ProgressView().controlSize(.mini).tint(StatusStyle.color(kind))
            }
        } else {
            Image(systemName: kind.symbol).foregroundStyle(StatusStyle.color(kind))
        }
    }

    private var accessibilityText: String {
        var parts = [text ?? kind.word]
        if text != nil, kind != .running, kind != .preparing { parts.insert(kind.word, at: 0) }
        if let progress, kind == .running { parts.append(StatusWording.percent(progress)) }
        return parts.joined(separator: ", ")
    }
}

/// The status in a capsule, for lists (wraps the existing `StatusPill` look).
struct StatusBadge: View {
    let kind: StatusKind
    var text: String?

    var body: some View {
        StatusPill(text: text ?? kind.word, tone: StatusStyle.tone(kind), symbol: kind.symbol)
    }
}

/// A small determinate ring in the accent colour.
struct ProgressRing: View {
    let progress: Double
    var lineWidth: CGFloat = 2.5

    var body: some View {
        ZStack {
            Circle().stroke(Color.accentColor.opacity(0.25), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.02, min(progress, 1)))
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}
