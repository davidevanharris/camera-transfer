import Foundation
import Photos

// Photos Near This One, browsing part (pure): what each grid cell shows, which photo the viewer opens
// and where a swipe goes, what the heart does, and what it may do under each Photos access level.
// The screens are NearbyPhotosView (grid) and NearbyPhotoViewer (one photo at a time).

/// What the grid and the viewer know about one Photos item (read from PhotoKit, or made up in sample mode).
struct NearbyItemInfo: Equatable, Sendable {
    var isFavorite = false
    var isVideo = false
    /// Seconds (videos).
    var duration: TimeInterval = 0
    /// Part of a burst taken by the iPhone camera.
    var isBurst = false
    var date: Date?
    /// Changes when the photo is edited, so its thumbnail is read again.
    var modified: Date?

    /// The editor opens photos only.
    var canEdit: Bool { !isVideo }
}

/// Which photo the viewer shows, in the same time order as the grid, and moving through it.
struct NearbyViewerPosition: Equatable {
    let ids: [String]
    private(set) var index: Int

    /// The viewer opened on `id`; nil when `id` is not in the set (it was deleted meanwhile).
    init?(ids: [String], opening id: String) {
        guard let index = ids.firstIndex(of: id) else { return nil }
        self.ids = ids
        self.index = index
    }

    var current: String { ids[index] }
    var canGoPrevious: Bool { index > 0 }
    var canGoNext: Bool { index + 1 < ids.count }
    var previousID: String? { canGoPrevious ? ids[index - 1] : nil }
    var nextID: String? { canGoNext ? ids[index + 1] : nil }

    /// The next (later) photo; false at the end, where nothing changes.
    @discardableResult
    mutating func next() -> Bool {
        guard canGoNext else { return false }
        index += 1
        return true
    }

    /// The previous (earlier) photo; false at the start.
    @discardableResult
    mutating func previous() -> Bool {
        guard canGoPrevious else { return false }
        index -= 1
        return true
    }

    /// Jumps to `id` (a tap on the filmstrip); false when it is not in the set or already shown.
    @discardableResult
    mutating func select(_ id: String) -> Bool {
        guard let target = ids.firstIndex(of: id), target != index else { return false }
        index = target
        return true
    }

    /// "3 of 121" for VoiceOver.
    var positionText: String { "\(index + 1) of \(ids.count)" }
}

/// What the app may do with a Favorite, from the Photos access the user gave it.
enum NearbyFavoriteAccess: Equatable, Sendable {
    /// Full or Limited access: the heart works.
    case allowed
    /// Add-only access: iOS does not let the app change a photo already in Photos.
    case addOnly
    /// No access, or access turned off in Settings.
    case denied
    /// Not asked yet.
    case notAsked

    init(_ status: PHAuthorizationStatus) {
        switch status {
        case .authorized, .limited: self = .allowed
        case .denied, .restricted: self = .denied
        case .notDetermined: self = .notAsked
        @unknown default: self = .denied
        }
    }

    /// The read-write status, with add-only access (which iOS reports as no read-write access while
    /// add access is granted) named as such.
    init(readWrite: PHAuthorizationStatus, addOnly: PHAuthorizationStatus) {
        let access = NearbyFavoriteAccess(readWrite)
        if access != .allowed, addOnly == .authorized {
            self = .addOnly
        } else {
            self = access
        }
    }

    var canChange: Bool { self == .allowed }

    /// Why the heart is greyed out (nil when it works).
    var reason: String? {
        switch self {
        case .allowed:
            return nil
        case .addOnly:
            return "The app may only add photos to Photos, so iOS does not let it change a Favorite. Allow access to all photos in Settings to use the heart here."
        case .denied:
            return "The app has no access to Photos, so it cannot change a Favorite. Allow access in Settings."
        case .notAsked:
            return "The app has not been given access to Photos yet, so it cannot change a Favorite."
        }
    }
}

/// The heart's words and symbol (the same in the toolbar, the context menu and VoiceOver).
enum NearbyFavoriteWording {
    static func label(isFavorite: Bool) -> String { isFavorite ? "Remove from Favorites" : "Favorite" }
    static func symbol(isFavorite: Bool) -> String { isFavorite ? "heart.fill" : "heart" }
    static func hint(isFavorite: Bool) -> String {
        isFavorite ? "Removes the heart from this photo in Photos." : "Marks this photo as a Favorite in Photos."
    }

    /// A plain message when Photos refused the change.
    static func failure(adding: Bool, detail: String?) -> String {
        let lead = adding ? "Could not add this photo to Favorites." : "Could not remove this photo from Favorites."
        guard let detail, !detail.isEmpty else { return lead }
        return lead + " " + detail
    }
}

/// The hearts shown while a change is on its way to Photos: the heart changes at once, and goes back if
/// Photos refuses. A second tap on the same photo waits until the first is done.
struct NearbyFavoriteState: Equatable {
    /// What Photos says.
    private(set) var confirmed: [String: Bool] = [:]
    /// Changes sent and not answered yet.
    private(set) var pending: [String: Bool] = [:]

    init(confirmed: [String: Bool] = [:]) {
        self.confirmed = confirmed
    }

    func isFavorite(_ id: String) -> Bool { pending[id] ?? confirmed[id] ?? false }
    func isPending(_ id: String) -> Bool { pending[id] != nil }

    /// The value to ask Photos for, or nil when not allowed or a change for this photo is still on its way.
    mutating func begin(_ id: String, access: NearbyFavoriteAccess) -> Bool? {
        guard access.canChange, pending[id] == nil else { return nil }
        let target = !isFavorite(id)
        pending[id] = target
        return target
    }

    /// Photos answered: on success the new value stays, on failure the heart goes back.
    mutating func finish(_ id: String, succeeded: Bool) {
        guard let target = pending.removeValue(forKey: id) else { return }
        if succeeded { confirmed[id] = target }
    }

    /// Fresh values read from Photos (after any change in the library). A pending change keeps its heart.
    mutating func refresh(_ values: [String: Bool]) {
        for (id, value) in values { confirmed[id] = value }
    }
}

/// Small words for the cells and the viewer.
enum NearbyBadgeText {
    /// "0:15", "12:03", "1:02:03" (as on a video in Photos).
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(saturating: seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// VoiceOver for one grid cell: "This photo, Favorite, Video, 0:15, 14:05".
    static func cellLabel(info: NearbyItemInfo?, isTarget: Bool, time: String?) -> String {
        var parts: [String] = []
        if isTarget { parts.append("This photo") }
        if info?.isFavorite == true { parts.append("Favorite") }
        if let info, info.isVideo {
            parts.append("Video")
            parts.append(duration(info.duration))
        } else if !isTarget {
            parts.append(info?.isBurst == true ? "Burst photo" : "Photo")
        } else if info?.isBurst == true {
            parts.append("Burst")
        }
        if let time, !time.isEmpty { parts.append(time) }
        return parts.joined(separator: ", ")
    }
}

/// The viewer's title: the day ("Today", "Yesterday" or the date) over the time, as in Photos.
enum NearbyViewerTitle {
    static func parts(date: Date?, now: Date = Date(), calendar: Calendar = .current,
                      locale: Locale = .current) -> (title: String, subtitle: String) {
        guard let date else { return ("Photo", "") }
        let time = DateFormatter()
        time.locale = locale
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        time.dateStyle = .none
        time.timeStyle = .short
        let subtitle = time.string(from: date)
        if calendar.isDate(date, inSameDayAs: now) { return ("Today", subtitle) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return ("Yesterday", subtitle)
        }
        let day = DateFormatter()
        day.locale = locale
        day.calendar = calendar
        day.timeZone = calendar.timeZone
        day.dateStyle = .long
        day.timeStyle = .none
        return (day.string(from: date), subtitle)
    }
}

/// What the viewer says when the full photo is not on this device.
enum NearbyImageNote {
    static let iCloudOnly = "The full photo is in iCloud and is not on this device. To see it here, turn on Let Photos Download iCloud Originals in Cull Settings."
    static let smallPreview = "Only a small preview is on this device; the full photo is in iCloud."
    static let unreadable = "This photo could not be shown."
}
