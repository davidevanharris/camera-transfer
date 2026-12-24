import SwiftUI

/// The "Why?" button under the verdict and, when tapped, its short answer. Tap again to close.
/// Nothing moves or flashes: the answer simply appears, so it is the same with Reduce Motion on.
struct WhyButton: View {
    let answer: WhyAnswer
    @State private var open = false

    private static let ink = Color(red: 0.07, green: 0.15, blue: 0.23)
    private static let shade = Color(red: 0.03, green: 0.08, blue: 0.14)

    var body: some View {
        VStack(spacing: 6) {
            Button {
                open.toggle()
            } label: {
                Text("Why?")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(open ? Self.ink : Color.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                    .background(open ? Color.white.opacity(0.92) : Self.shade.opacity(0.5), in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.55), lineWidth: 1))
                    // A small pill inside a full-size touch target.
                    .frame(minWidth: 64, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Why?")
            .accessibilityValue(open ? "Answer shown" : "")
            .accessibilityHint(open ? "Hides the answer" : "Shows a short answer")

            if open {
                (Text(answer.question).bold() + Text(" " + answer.answer))
                    .font(.callout)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(maxWidth: 380, alignment: .leading)
                    .background(Self.shade.opacity(0.66), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityLabel(answer.line)
            }
        }
    }
}
