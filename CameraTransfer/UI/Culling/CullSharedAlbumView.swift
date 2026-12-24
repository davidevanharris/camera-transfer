import SwiftUI
import UIKit

/// Sharing from Cull (Finish, Best of Day, Family Picks): the same flow as Best Photos (`ShareFlowView`:
/// where to, Review Before Sharing with location removal and caption drafts, then the share sheet or an
/// album in Photos). The shots become share items through `CullShareItems`.
struct CullSharedAlbumSheet: View {
    let model: CullSessionModel
    let ids: [CullContentID]

    var body: some View {
        ShareFlowView(items: CullShareItems.items(for: ids, lookup: model.item),
                      captionFacts: CullShareItems.captionFacts(for: ids, lookup: model.item),
                      allowsICloudDownload: CullShareNetworkRule.allowsNetwork(fromCull: true,
                                                                               setting: CullPreferences.allowICloudDownload())) { message in
            if let message { model.appendLog("Share: \(message)") }
        }
    }
}

/// Presents UIActivityViewController over the top view controller (a popover on iPad).
enum CullActivityPresenter {
    @MainActor
    @discardableResult
    static func present(items: [Any], excluded: [UIActivity.ActivityType],
                        completion: @escaping @MainActor (UIActivity.ActivityType?, Bool) -> Void) -> Bool {
        guard let top = CullPhotosAccess.topViewController() else { return false }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.excludedActivityTypes = excluded
        controller.completionWithItemsHandler = { activity, completed, _, _ in
            Task { @MainActor in completion(activity, completed) }
        }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
        return true
    }
}

// Retired: the one sharing flow has no such switches. The keys stay so values stored by older versions
// are left alone (nothing reads them).
extension SettingsKey {
    /// Retired. Was: Shared Album sharing hid the other system activities.
    static let cullShareOnlyAlbum = "cullShareOnlyAlbum"
    /// Retired. Was: Shared Album sharing passed the caption as text too.
    static let cullShareCaptionAsText = "cullShareCaptionAsText"
}
