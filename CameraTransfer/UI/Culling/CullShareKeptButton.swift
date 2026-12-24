import SwiftUI

/// "Share 42 Kept…" in Finish's Export section, beside Share Favorites. Opens the same sharing flow
/// (Review Before Sharing). Hidden when nothing is kept.
struct CullShareKeptButton: View {
    let ids: [CullContentID]
    let share: ([CullContentID]) -> Void

    var body: some View {
        if !ids.isEmpty {
            Button {
                share(ids)
            } label: {
                Label(CullShareWording.kept(ids.count), systemImage: "square.and.arrow.up.on.square")
            }
            .accessibilityHint("Review before sharing: location, album and caption")
            .accessibilityIdentifier("finish.shareKept")
        }
    }
}
