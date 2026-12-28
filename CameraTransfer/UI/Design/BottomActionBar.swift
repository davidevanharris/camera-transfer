import SwiftUI

// The one bottom action region (design rules 3 and 10): a pinned bar with a solid (bar material) backing,
// so list text never shows through or under its buttons, and a matching bottom inset for the content
// (`safeAreaInset`). From AX3 the actions are not pinned: they scroll with the content, at its end, so a
// tall button stack never eats the screen.

enum BottomActionLayout {
    /// Pinned below AX3; from AX3 the actions scroll with the content.
    static func pins(_ size: DynamicTypeSize) -> Bool {
        size < .accessibility3
    }
}

/// The backing of a bottom-pinned action region: full width, bar material (opaque with Reduce
/// Transparency), a hairline on top, buttons in a readable column.
/// Phone landscape: the buttons side by side in one slimmer row, so the bar takes one row from the short screen
/// instead of two or three (`CompactHeightLayout.bottomActionsInOneRow`).
struct BottomActionBar<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.isCompactHeight) private var compactHeight

    var body: some View {
        let oneRow = CompactHeightLayout.bottomActionsInOneRow(compactHeight: compactHeight)
        Group {
            if oneRow {
                HStack(spacing: Spacing.m) { content() }
            } else {
                VStack(spacing: Spacing.s) { content() }
            }
        }
        .frame(maxWidth: Spacing.readableWidth)
        .padding(.horizontal, Spacing.l)
        .padding(.top, oneRow ? Spacing.s : Spacing.m)
        .padding(.bottom, oneRow ? Spacing.xs : Spacing.s)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

struct BottomActionBarModifier<Bar: View>: ViewModifier {
    /// False: pinned at every size (a single short button that never grows much).
    let scrollsAtLargeText: Bool
    @ViewBuilder let bar: () -> Bar
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        let pinned = !scrollsAtLargeText || BottomActionLayout.pins(typeSize)
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if pinned {
                BottomActionBar(content: bar)
            }
        }
        // Every pinned bottom bar is a main button: the shell's activity pill then shrinks to a ring on its
        // own row, never drawn over the bar's buttons.
        .shellHasMainButton(pinned)
    }
}

extension View {
    /// Pins `bar` under the content on a `BottomActionBar`; the content gets a matching inset. From AX3
    /// (unless `scrollsAtLargeText` is false) nothing is pinned: put the same actions at the end of the
    /// content with `BottomActionInline` / `BottomActionInlineSection`.
    func bottomActionBar<Bar: View>(scrollsAtLargeText: Bool = true, @ViewBuilder _ bar: @escaping () -> Bar) -> some View {
        modifier(BottomActionBarModifier(scrollsAtLargeText: scrollsAtLargeText, bar: bar))
    }
}

/// The bottom actions inside scrolling content, shown only from AX3 (where they are not pinned).
struct BottomActionInline<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if !BottomActionLayout.pins(typeSize) {
            VStack(spacing: Spacing.s) {
                content()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.m)
        }
    }
}

/// `BottomActionInline` as the last section of a List.
struct BottomActionInlineSection<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if !BottomActionLayout.pins(typeSize) {
            Section {
                VStack(spacing: Spacing.s) {
                    content()
                }
                .frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: Spacing.s, leading: 0, bottom: Spacing.s, trailing: 0))
        }
    }
}

/// One action of a `CullBottomActionPair`.
struct BottomPairAction {
    let title: String
    var symbol: String? = nil
    var isEnabled = true
    var accessibilityHint: String? = nil
    let action: () -> Void
}
