import Foundation

// Small pure rules for the one sharing flow (`ShareFlowView`, `ShareCopies`) when it is opened from Cull.

/// Whether the copy step may let Photos download an original from iCloud. Only Cull passes `allowed`,
/// from its "Let Photos Download iCloud Originals" setting (`CullPreferences.allowICloudDownload`), as
/// Cull's own share sheet did; Photos downloads it, not this app. Photos only: Cull shares no videos.
enum ShareICloudRule {
    static func downloads(_ item: ShareItem, allowed: Bool) -> Bool {
        guard allowed, case .asset(_, let isVideo) = item else { return false }
        return !isVideo
    }

    /// The failure line when Photos gave no data for a photo.
    static func missing(_ name: String, triedICloud: Bool) -> String {
        triedICloud ? "\(name): could not be downloaded from iCloud" : "\(name): not on this device"
    }
}

/// Opening straight on Review Before Sharing: Cull asks for it, and it happens once, only when a Shared
/// Album is already chosen (the first one). Back returns to the choice; the location and people checks
/// still run on Review. With no Shared Album the flow starts on the choice as usual.
enum ShareFlowStart {
    static func opensReview(asked: Bool, destination: ShareDestination?, alreadyOpened: Bool) -> Bool {
        guard asked, !alreadyOpened, case .sharedAlbum? = destination else { return false }
        return true
    }
}
