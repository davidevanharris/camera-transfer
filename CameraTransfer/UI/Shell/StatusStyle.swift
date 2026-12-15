import SwiftUI

/// How the four states look (docs/STATUS-LANGUAGE.md): done = green check, paused = amber pause,
/// needs you = red exclamation mark, running = accent progress. Always a symbol and a word.
enum StatusStyle {
    static func color(_ kind: StatusKind) -> Color {
        switch kind {
        case .done: return .dsSuccess
        case .paused: return .dsWarning
        case .needsYou: return .dsDanger
        case .running: return .accentColor
        }
    }

    static func tone(_ kind: StatusKind) -> StatusTone {
        switch kind {
        case .done: return .success
        case .paused: return .warning
        case .needsYou: return .danger
        case .running: return .active
        }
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
        if kind == .running {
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
        if text != nil, kind != .running { parts.insert(kind.word, at: 0) }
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
