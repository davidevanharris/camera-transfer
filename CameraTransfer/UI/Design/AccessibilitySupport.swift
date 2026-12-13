import SwiftUI

// Accessibility settings honoured where the interface uses colour, motion or translucency:
// Differentiate Without Color, Reduce Motion, Reduce Transparency and Increase Contrast.

/// The frame around a photo with a Keep or Reject decision. Colour is never the only signal: the
/// decision also has a symbol and a word nearby; with Differentiate Without Color a reject is dashed.
struct CullDecisionBorder: View {
    let decision: CullDecision
    var lineWidth: CGFloat = 4
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    var body: some View {
        Rectangle()
            .strokeBorder(CullStyle.color(decision),
                          style: StrokeStyle(lineWidth: lineWidth, dash: differentiate && decision == .reject ? [10, 6] : []))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A word plus a symbol for a decision, for places that otherwise show only a coloured frame.
struct CullDecisionTag: View {
    let decision: CullDecision
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if decision != .undecided {
            Label(decision == .keep ? "Kept" : "Rejected",
                  systemImage: decision == .keep ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(CullStyle.color(decision).opacity(reduceTransparency ? 1 : 0.85), in: Capsule())
                .foregroundStyle(.white)
        }
    }
}

/// Background for small text over photos: a dark material, or solid when Reduce Transparency is on.
struct OverPhotoBackground<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            content.background(Color.black.opacity(0.85), in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape).environment(\.colorScheme, .dark)
        }
    }
}

extension View {
    func overPhotoBackground<S: Shape>(_ shape: S) -> some View {
        modifier(OverPhotoBackground(shape: shape))
    }
}

/// A transition that slides, or only fades with Reduce Motion.
struct MotionAwareTransition: ViewModifier {
    let edge: Edge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transition(reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity))
    }
}

extension View {
    func motionAwareTransition(edge: Edge = .bottom) -> some View {
        modifier(MotionAwareTransition(edge: edge))
    }
}
