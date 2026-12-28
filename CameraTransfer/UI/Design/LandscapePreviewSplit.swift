import SwiftUI

/// A sheet with a photo over its settings: on a phone on its side (`CompactHeightLayout.usesSideRail`) the photo
/// sits on the left at the full height and the settings scroll on the right; elsewhere `content(true)` shows the
/// photo in its own place. `content`'s argument says whether it should show the photo itself.
struct LandscapePreviewSplit<Preview: View, Content: View>: View {
    @ViewBuilder var preview: () -> Preview
    @ViewBuilder var content: (_ showsPreview: Bool) -> Content
    @Environment(\.isCompactHeight) private var compactHeight

    var body: some View {
        GeometryReader { geometry in
            if CompactHeightLayout.usesSideRail(compactHeight: compactHeight, width: geometry.size.width,
                                                height: geometry.size.height) {
                HStack(spacing: 0) {
                    preview()
                        .frame(width: CGFloat(CompactHeightLayout.sheetPreviewWidth(containerWidth: Double(geometry.size.width))))
                        .frame(maxHeight: .infinity)
                        .background(Color.black.ignoresSafeArea(edges: [.leading, .bottom]))
                    content(false)
                }
            } else {
                content(true)
            }
        }
    }
}
