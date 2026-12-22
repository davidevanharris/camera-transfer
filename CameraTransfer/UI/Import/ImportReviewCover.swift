import SwiftUI

/// "Review N Photos" after an import: a cull session on exactly the photos the import just added to
/// Photos, shown over the Import screen. Closing the session (Close in the burst list) closes this.
/// Needs read access to Photos; without it the button goes to the Cull tab instead (`ImportReview`).
struct ImportReviewCover: View {
    let session: CullSessionModel
    let onClose: () -> Void

    var body: some View {
        CullRootView(session: session)
            .onChange(of: session.hasSession) { _, open in
                if !open { onClose() }
            }
    }
}

/// What "Review N Photos" opens.
enum ImportReview {
    /// The session title.
    static let title = "Just Imported"

    /// A cull session on the imported photos, or nil when the app cannot read them (add-only access,
    /// or no identifiers recorded): then the Cull tab is opened instead.
    @MainActor
    static func session(assetIDs: [String], canRead: Bool = PhotoAccess.canReadOwnAssets) -> CullSessionModel? {
        guard canRead, !assetIDs.isEmpty else { return nil }
        let session = CullSessionModel()
        // A day's import is mostly single photos: show them, and every camera, without asking first.
        session.forceShowSingles = true
        session.skipCameraChooser = true
        session.start(PhotosCullSource(scope: .assets(assetIDs, title: title), excludeFavorites: false, allowNetwork: false))
        return session
    }
}
