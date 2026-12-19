import Foundation

// Best Photos: which hearts are new. After the app suggests photos, some of them are already favorites in
// the library. "New" means the owner chose it here. Pure logic and wording, unit-tested; the screen's
// model feeds it what it sees and the album step only ever adds, never removes.

/// What the screen has seen of each suggested photo's favorite state during one run.
///
/// The rule for "new": a photo is a new favorite when it is a favorite now and either it was not a favorite
/// when it was first listed, or it was a favorite, was un-hearted and was hearted again in this run (the
/// owner chose it here, so it counts as new). A photo that is hearted and then un-hearted is in neither list.
///
/// Changes made outside the app during the run cannot be told from taps: the log only compares what it
/// sees each time, so an outside change is treated like a tap. A photo it has never seen is recorded as it
/// is at that moment. Nothing here can fail or crash for an unknown photo.
struct FavoriteSessionLog: Equatable, Sendable, Codable {
    private(set) var wasFavorite: Set<CullContentID> = []
    private(set) var rehearted: Set<CullContentID> = []
    private var lastSeen: [CullContentID: Bool] = [:]

    /// Records the current state of one photo. The first call for a photo fixes its "before" state.
    mutating func observe(_ id: CullContentID, isFavorite: Bool) {
        guard let last = lastSeen[id] else {
            lastSeen[id] = isFavorite
            if isFavorite { wasFavorite.insert(id) }
            return
        }
        guard last != isFavorite else { return }
        lastSeen[id] = isFavorite
        if isFavorite, wasFavorite.contains(id) { rehearted.insert(id) }
        if !isFavorite { rehearted.remove(id) }
    }

    /// Everything seen so far, for the pure split.
    func split(picks: [CullContentID], current: Set<CullContentID>) -> NewFavoritesSplit {
        NewFavorites.split(picks: picks, wasFavorite: wasFavorite, rehearted: rehearted, current: current)
    }
}

/// Which listed photos were already favorites when they were first listed in this run. The amount asked
/// for in Best Photos counts only the others, so this must not change when a photo is hearted later.
struct FavoriteBaseline: Equatable, Sendable, Codable {
    private(set) var favorites: Set<CullContentID> = []
    private var seen: Set<CullContentID> = []

    /// The first sight of a photo fixes its state; later calls for it change nothing.
    mutating func observe(_ ids: [CullContentID], isFavorite: (CullContentID) -> Bool) {
        for id in ids where !seen.contains(id) {
            seen.insert(id)
            if isFavorite(id) { favorites.insert(id) }
        }
    }
}

/// Holds the baseline so a computed property of the screen's model can record first sights.
final class FavoriteBaselineBox {
    var value = FavoriteBaseline()
}

struct NewFavoritesSplit: Equatable, Sendable {
    /// Favorite now and chosen in this run, in pick order.
    var newFavorites: [CullContentID]
    /// Favorite before and still a favorite, not chosen again in this run, in pick order.
    var earlierFavorites: [CullContentID]
}

enum NewFavorites {
    static func split(picks: [CullContentID], wasFavorite: Set<CullContentID>, rehearted: Set<CullContentID>,
                      current: Set<CullContentID>) -> NewFavoritesSplit {
        var new: [CullContentID] = []
        var earlier: [CullContentID] = []
        for id in picks where current.contains(id) {
            if wasFavorite.contains(id) && !rehearted.contains(id) { earlier.append(id) } else { new.append(id) }
        }
        return NewFavoritesSplit(newFavorites: new, earlierFavorites: earlier)
    }

    /// "Add 3 New Favorites to an Album…" (no number when there are none).
    static func addButton(count: Int) -> String {
        switch count {
        case ...0: return "Add New Favorites to an Album\u{2026}"
        case 1: return "Add 1 New Favorite to an Album\u{2026}"
        default: return "Add \(count) New Favorites to an Album\u{2026}"
        }
    }

    /// The caption on a photo that was a favorite before this run.
    static let earlierCaption = "Favorite before"

    /// Under the buttons: what the counts mean, or why the new-favorites button is off.
    static func note(new: Int, earlier: Int) -> String {
        let before = earlier == 1 ? "1 favorite you had before is not counted as new."
                                  : "\(earlier) favorites you had before are not counted as new."
        switch (new, earlier) {
        case (0, 0): return "No new favorites yet. Tap \u{2665} on a photo you like."
        case (0, _): return "No new favorites yet. " + before
        case (_, 0): return new == 1 ? "1 new favorite." : "\(new) new favorites."
        default: return (new == 1 ? "1 new favorite. " : "\(new) new favorites. ") + before
        }
    }

    /// The main button counts every favorite among the suggestions, new or not; say so when they differ.
    static func mainActionNote(new: Int, earlier: Int) -> String? {
        guard earlier > 0 else { return nil }
        let total = new + earlier
        return "Share \(total == 1 ? "1 Favorite" : "\(total) Favorites") includes \(earlier == 1 ? "the 1 you had before" : "the \(earlier) you had before")."
    }
}

// MARK: - The automatic album option

enum NewFavoritesAlbumMode: String, CaseIterable, Identifiable, Sendable {
    case off, one, perSession

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "Off"
        case .one: return "One album"
        case .perSession: return "A new album for each session"
        }
    }
}

/// "Add new favorites to an album automatically": off by default.
struct NewFavoritesAlbumSettings: Equatable, Sendable {
    static let defaultName = "Best Photos Favorites"
    static let maxNameLength = 100
    static let modeKey = "bestPhotos.newFavoritesAlbum.mode"
    static let nameKey = "bestPhotos.newFavoritesAlbum.name"
    static let removalNote = "Removing the heart does not take the photo out of the album."

    var mode: NewFavoritesAlbumMode = .off
    var name: String = defaultName

    /// An empty or blank name falls back to the default; very long names are cut.
    static func cleanName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return defaultName }
        return String(trimmed.prefix(maxNameLength))
    }

    static func load(from defaults: UserDefaults = .standard) -> NewFavoritesAlbumSettings {
        let mode = defaults.string(forKey: modeKey).flatMap(NewFavoritesAlbumMode.init(rawValue:)) ?? .off
        return NewFavoritesAlbumSettings(mode: mode, name: cleanName(defaults.string(forKey: nameKey) ?? ""))
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: Self.modeKey)
        defaults.set(Self.cleanName(name), forKey: Self.nameKey)
    }

    /// "Best Photos Favorites, Dec 17, 2026 at 9:20 PM": the name, then the moment the session's first new
    /// favorite was made, in the device's date and time style.
    static func sessionAlbumName(base: String, firstFavorite: Date, locale: Locale = .current,
                                 calendar: Calendar = .current, timeZone: TimeZone = .current) -> String {
        let style = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, calendar: calendar, timeZone: timeZone)
        return cleanName(base) + ", " + firstFavorite.formatted(style)
    }

    /// Which album the next new favorite goes to; nil when the option is off. `sessionName` is the name
    /// already fixed for this run, if any.
    func albumTitle(sessionName: String?, now: Date, locale: Locale = .current, calendar: Calendar = .current,
                    timeZone: TimeZone = .current) -> String? {
        switch mode {
        case .off: return nil
        case .one: return Self.cleanName(name)
        case .perSession:
            return sessionName ?? Self.sessionAlbumName(base: name, firstFavorite: now, locale: locale, calendar: calendar, timeZone: timeZone)
        }
    }

    /// What the setting's footer says for the chosen mode.
    var footer: String {
        switch mode {
        case .off: return "New favorites are not added to an album unless you choose one. " + Self.removalNote
        case .one: return "Photos you newly heart here go into \u{201C}\(Self.cleanName(name))\u{201D}. Favorites you already had are not added. " + Self.removalNote
        case .perSession: return "The first photo you newly heart in a session starts a new album named with that date and time. Favorites you already had are not added. " + Self.removalNote
        }
    }

    /// "3 new favorites added to “Best Photos Favorites”."
    static func addedNote(count: Int, title: String) -> String {
        "\(count == 1 ? "1 new favorite" : "\(count) new favorites") added to \u{201C}\(title)\u{201D}."
    }
}
