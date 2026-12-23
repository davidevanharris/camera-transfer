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
struct BottomActionBar<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: Spacing.s) {
            content()
        }
        .frame(maxWidth: Spacing.readableWidth)
        .padding(.horizontal, Spacing.l)
        .padding(.top, Spacing.m)
        .padding(.bottom, Spacing.s)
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
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if !scrollsAtLargeText || BottomActionLayout.pins(typeSize) {
                BottomActionBar(content: bar)
            }
        }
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

/// One action of a `BottomActionPair`.
struct BottomPairAction {
    let title: String
    var symbol: String? = nil
    var isEnabled = true
    var accessibilityHint: String? = nil
    let action: () -> Void
}

/// The bar's main action and a second one (Cull's Review and Finish…), as `BottomActionPairLayout` decides:
/// side by side with the main one about two thirds wide, stacked when the labels would not fit, or the main
/// one alone at the largest text sizes (the screen then offers the second in its menu). Standard 50 pt
/// controls growing with the text, the same capsule as every other button in the app, capped in width on
/// iPad. Put it in a `BottomActionBar` (solid backing, content inset).
struct BottomActionPair: View {
    let primary: BottomPairAction
    let secondary: BottomPairAction?
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The bar's measured width (before the first layout: a phone's).
    @State private var width: CGFloat = 343

    var body: some View {
        let index = typeSize.layoutIndex
        let arrangement = BottomActionPairLayout.arrangement(primary: primary.title, primaryHasSymbol: primary.symbol != nil,
                                                             secondary: secondary?.title, available: Double(width),
                                                             sizeIndex: index)
        let height = CGFloat(BottomActionPairLayout.height(sizeIndex: index))
        Group {
            switch arrangement {
            case .sideBySide(let primaryWidth, let secondaryWidth):
                HStack(spacing: CGFloat(BottomActionPairLayout.spacing)) {
                    button(primary, kind: .primary, height: height).frame(width: CGFloat(primaryWidth))
                    if let secondary {
                        button(secondary, kind: .tinted, height: height).frame(width: CGFloat(secondaryWidth))
                    }
                }
            case .stacked:
                VStack(spacing: Spacing.s) {
                    button(primary, kind: .primary, height: height)
                    if let secondary { button(secondary, kind: .tinted, height: height) }
                }
            case .primaryOnly:
                button(primary, kind: .primary, height: height)
            }
        }
        .frame(maxWidth: CGFloat(BottomActionPairLayout.maxWidth))
        .frame(maxWidth: .infinity)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { width = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, new in width = new }
            }
        }
    }

    private func button(_ item: BottomPairAction, kind: DSButtonStyle.Kind, height: CGFloat) -> some View {
        Button(action: item.action) {
            Group {
                if let symbol = item.symbol {
                    Label(item.title, systemImage: symbol)
                } else {
                    Text(item.title)
                }
            }
            .font(.headline)
            .lineLimit(1)
        }
        .buttonStyle(DSButtonStyle(kind: kind, labelPadding: CGFloat(BottomActionPairLayout.labelPadding), minHeight: height))
        .disabled(!item.isEnabled)
        .accessibilityHint(item.accessibilityHint ?? "")
    }
}
