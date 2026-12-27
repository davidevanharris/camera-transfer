import SwiftUI

// Phone landscape (`CompactHeightLayout`): a photo screen's controls go in a rail beside the photo instead of under
// it. One helper for every photo screen, so the rail looks and sizes the same everywhere.

extension EnvironmentValues {
    /// A phone on its side: compact vertical size class. Portrait and iPad are never compact in height.
    var isCompactHeight: Bool { verticalSizeClass == .compact }
}

/// The photo on the left, a hairline, then a dark rail of controls on the right. The rail scrolls when its
/// controls are taller than the screen; `railScrolls: false` leaves the scrolling to the rail's own content.
struct SideRailLayout<Main: View, Rail: View>: View {
    let width: CGFloat
    var railScrolls = true
    @ViewBuilder var main: () -> Main
    @ViewBuilder var rail: () -> Rail
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 0) {
            main()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            CullWorkspace.hairline.frame(width: 0.5)
                .ignoresSafeArea(edges: .vertical)
            let railWidth = CGFloat(CompactHeightLayout.railWidth(containerWidth: Double(width),
                                                                  sizeIndex: typeSize.layoutIndex))
            Group {
                if railScrolls {
                    ScrollView(.vertical) {
                        rail().frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .defaultScrollAnchor(.bottom)
                } else {
                    rail()
                }
            }
            .frame(width: railWidth)
            .frame(maxHeight: .infinity)
            .background(CullWorkspace.panel.ignoresSafeArea(edges: [.vertical, .trailing]))
        }
    }
}
