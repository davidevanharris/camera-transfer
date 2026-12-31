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

/// The album chosen the last time something was shared or added: its Photos identifier, and whether it
/// is a Shared Album. Kept on this device only.
struct ShareLastUsed: Codable, Equatable, Sendable {
    var id: String
    var shared: Bool

    static let key = "shareLastUsedAlbum"

    static func load(_ defaults: UserDefaults = .standard) -> ShareLastUsed? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(ShareLastUsed.self, from: $0) }
    }

    static func save(_ destination: ShareDestination, to defaults: UserDefaults = .standard) {
        guard let value = ShareFlowStart.lastUsed(from: destination), let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}

/// Where the sharing sheet starts. It always opens on the choice of where to share: the album used last
/// time is selected (and marked "Last used") when it still exists, otherwise nothing is, and the person
/// chooses. It is never the first album in the list, and the sheet never skips past the choice.
enum ShareFlowStart {
    static func initialDestination(hasMedia: Bool, lastUsed: ShareLastUsed?,
                                   sharedAlbums: [(id: String, title: String)],
                                   albums: [(id: String, title: String)]) -> ShareDestination? {
        guard hasMedia else { return .otherApps }
        guard let lastUsed else { return nil }
        if lastUsed.shared {
            return sharedAlbums.first { $0.id == lastUsed.id }.map { .sharedAlbum(id: $0.id, title: $0.title) }
        }
        return albums.first { $0.id == lastUsed.id }.map { .photosAlbum(id: $0.id, title: $0.title) }
    }

    /// Only an album that exists is remembered (not "New…", not other apps).
    static func lastUsed(from destination: ShareDestination) -> ShareLastUsed? {
        switch destination {
        case .sharedAlbum(let id, _): return ShareLastUsed(id: id, shared: true)
        case .photosAlbum(let id, _): return ShareLastUsed(id: id, shared: false)
        case .newSharedAlbum, .otherApps, .newPhotosAlbum: return nil
        }
    }

    static func reviewButtonTitle(chosen: Bool) -> String {
        chosen ? "Review Before Sharing" : "Choose Where to Share"
    }
}
