import SwiftUI

/// A large ring with the percent in it. No fraction: a spinner instead, never a made-up number.
struct ProgressRing: View {
    var fraction: Double?
    var percent: String?
    var symbolName: String
    var tint: Color
    var dimmed: Bool
    @Environment(\.isLuminanceReduced) private var reduced

    private let lineWidth: CGFloat = 11

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.secondary.opacity(0.25), lineWidth: lineWidth)
            if let fraction {
                Circle()
                    .trim(from: 0, to: max(0.004, min(1, fraction)))
                    .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            if let percent {
                Text(percent)
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .padding(.horizontal, lineWidth + 4)
            } else if dimmed || reduced {
                Image(systemName: symbolName)
                    .font(.title2)
                    .foregroundStyle(tint)
            } else {
                ProgressView()
            }
        }
        .opacity(reduced ? 0.7 : (dimmed ? 0.55 : 1))
        .frame(width: 110, height: 110)
        .accessibilityHidden(true)
    }
}
