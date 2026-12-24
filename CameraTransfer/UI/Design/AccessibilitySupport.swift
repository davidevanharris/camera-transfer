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

    var body: some View {
        if decision != .undecided {
            Label(decision == .keep ? "Kept" : "Rejected",
                  systemImage: decision == .keep ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                // Solid fills with readable text (about 10:1 black on green, 4.6:1 white on the deeper red).
                .background(decision == .keep ? Color.green : Color(red: 0xD9 / 255, green: 0x2D / 255, blue: 0x20 / 255),
                            in: Capsule())
                .foregroundStyle(decision == .keep ? Color.black : Color.white)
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

// MARK: - Cull workspace

/// The Cull review workspace is always dark and neutral (a near-black surface, dark grey panels), so a
/// photo is judged against the same neutral dark whatever the system appearance, as in pro video and
/// photo tools. The rest of the app follows the system setting. System colours keep working: they
/// resolve to their dark variants here, including the Increase Contrast variants, and Reduce
/// Transparency is still honoured by the components that use materials.
enum CullWorkspace {
    /// Near-black viewer surface.
    static let surface = Color(white: 0.06)
    /// Dark grey panels (filmstrip, control area).
    static let panel = Color(white: 0.11)
    /// Hairline separators between panels.
    static let hairline = Color.white.opacity(0.12)
}

extension View {
    /// Dark, neutral working surface for the Cull review screens.
    func cullWorkspace() -> some View {
        self
            .environment(\.colorScheme, .dark)
            .background(CullWorkspace.surface.ignoresSafeArea())
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(CullWorkspace.surface, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }
}

/// The app's appearance outside media workspaces: the Appearance setting, or the system's.
enum SystemAppearance {
    @MainActor static var current: ColorScheme {
        // The Instrument look is dark only: sheets follow the app, not the system.
        if !InstrumentTheme.offersAppearanceChoice { return InstrumentTheme.colorScheme }
        let raw = UserDefaults.standard.string(forKey: ShellAppearance.key) ?? ShellAppearance.system.rawValue
        if let forced = ShellAppearance(rawValue: raw)?.colorScheme { return forced }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.traitCollection.userInterfaceStyle == .dark ? .dark : .light
    }
}

/// A form or list sheet opened from a dark media workspace (design rule 6: lists and forms follow the
/// system appearance): its own appearance and an opaque grouped background, never a dim glass sheet
/// over the dark editor.
struct SystemAppearanceSheet: ViewModifier {
    func body(content: Content) -> some View {
        let scheme = SystemAppearance.current
        content
            .environment(\.colorScheme, scheme)
            .preferredColorScheme(scheme)
            .presentationBackground(Color.dsBackground)
    }
}

extension View {
    func systemAppearanceSheet() -> some View {
        modifier(SystemAppearanceSheet())
    }
}
