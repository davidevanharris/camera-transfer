import Foundation

// Undo for Cull's "Apply in Photos" (Finish, Photos source). Apply only adds photos to the two Cull
// albums, turns Favorites on and raises star ratings; nothing is deleted. The record below keeps exactly
// what one Apply changed, so Undo can reverse only that: the photos it added come back out of the albums,
// and only the Favorites and ratings it set go back. Deleting is never in a record and is never undone here.
//
// Pure types only; the Photos calls are in CullFinishUndoPhotos.swift.

/// What one Apply changed in Photos.
struct CullFinishApplyRecord: Equatable, Sendable {
    /// Assets one album gained.
    struct AlbumChange: Equatable, Sendable {
        var title: String
        /// The album did not exist before Apply; Apply made it.
        var created: Bool
        /// Assets that were not in the album before and that Apply added.
        var added: [String]
        /// Photos' identifier of the album Apply added to, so Undo takes the photos out of that album and
        /// not another one with the same title. Nil when it could not be read (Undo then goes by title).
        var albumID: String? = nil
    }

    /// One asset whose Favorite or rating Apply changed.
    struct MarkChange: Equatable, Sendable {
        var asset: String
        /// The Favorite was off and Apply turned it on.
        var turnedOnFavorite: Bool
        /// The rating before Apply and the rating Apply set; nil when the rating was left alone.
        var previousStars: Int?
        var newStars: Int?
        /// The shot had a heart in the app when Apply ran (its Favorite always stays on). Kept in the record
        /// because after the app is reopened every Favorite in Photos reads as a heart, including the ones
        /// Apply itself turned on. Nil in records saved before this was kept.
        var heartedInApp: Bool? = nil
    }

    /// How long Undo is offered after Apply.
    static let undoWindow: TimeInterval = 10 * 60

    var appliedAt: Date
    var albums: [AlbumChange] = []
    var marks: [MarkChange] = []

    var isEmpty: Bool {
        albums.allSatisfy { $0.added.isEmpty } && marks.allSatisfy { !$0.turnedOnFavorite && $0.newStars == nil }
    }

    func isExpired(now: Date) -> Bool {
        now.timeIntervalSince(appliedAt) >= Self.undoWindow
    }

    /// Something to undo, and still in time.
    func canUndo(now: Date) -> Bool {
        !isEmpty && !isExpired(now: now)
    }

    /// Whole minutes left to undo, rounded up (0 once expired).
    func minutesLeft(now: Date) -> Int {
        let left = Self.undoWindow - now.timeIntervalSince(appliedAt)
        guard left > 0 else { return 0 }
        return Int((left / 60).rounded(.up))
    }

    /// A second Apply while the first can still be undone: Undo then reverses both. An expired or empty
    /// earlier record is dropped.
    static func combine(_ earlier: CullFinishApplyRecord?, _ later: CullFinishApplyRecord) -> CullFinishApplyRecord {
        guard let earlier, earlier.canUndo(now: later.appliedAt) else { return later }
        var both = later
        both.albums = earlier.albums + later.albums
        both.marks = earlier.marks + later.marks
        return both
    }

    // MARK: Building the record (from what Photos looked like just before each step)

    /// What adding `requested` to an album will change. `albumExisted`: an album with that title was there;
    /// `members`: the requested assets already in it; `found`: the requested assets Photos has at all.
    /// Nil when the step changes nothing (no assets asked for: the album is not even made).
    static func albumChange(title: String, requested: [String], albumExisted: Bool,
                            members: Set<String>, found: Set<String>) -> AlbumChange? {
        guard !requested.isEmpty else { return nil }
        var seen = Set<String>()
        let added = requested.filter { found.contains($0) && !members.contains($0) && seen.insert($0).inserted }
        let created = !albumExisted
        guard created || !added.isEmpty else { return nil }
        return AlbumChange(title: title, created: created, added: added)
    }

    /// What applying `marks` will change, with the same rule as `CullPhotosActions.applyMarks`
    /// (`CullRatingPlanner.change`): Favorites only turned on, ratings only raised. Assets Photos does not
    /// have (missing from `current`) are left out, as Apply skips them.
    static func markChanges(marks: [String: CullPhotoMark], current: [String: (stars: Int, favorite: Bool)],
                            canRate: Bool) -> [MarkChange] {
        marks.keys.sorted().compactMap { asset in
            guard let target = marks[asset], let now = current[asset],
                  let change = CullRatingPlanner.change(existingStars: now.stars, existingFavorite: now.favorite,
                                                        target: target, canRate: canRate) else { return nil }
            return MarkChange(asset: asset, turnedOnFavorite: change.favorite,
                              previousStars: change.stars == nil ? nil : now.stars, newStars: change.stars)
        }
    }
}

/// What Undo will do now, worked out from the record and what Photos looks like now.
struct CullFinishUndoPlan: Equatable, Sendable {
    struct AlbumRemoval: Equatable, Sendable {
        var title: String
        var albumID: String? = nil
        var assets: [String]
    }

    var albumRemovals: [AlbumRemoval] = []
    /// Favorites Apply turned on that are still on.
    var favoritesOff: [String] = []
    /// Ratings to put back (asset: stars before Apply), only where the rating is still the one Apply set.
    var starRestores: [String: Int] = [:]
    /// Albums Apply made: they stay (now possibly empty); removing an album is left to the user in Photos.
    var albumsMade: [String] = []
    /// Favorites Apply set that stay on because the shot has a heart in the app.
    var favoritesKept = 0

    var isEmpty: Bool {
        albumRemovals.allSatisfy { $0.assets.isEmpty } && favoritesOff.isEmpty && starRestores.isEmpty
    }

    /// Nil when the record has expired or there is nothing left to undo. `current` is each recorded
    /// asset's state now (missing: Photos no longer has it, so it is left alone). A Favorite turned off
    /// since, or a rating changed since, was the user's own choice and stays.
    /// `keepFavorites`: assets whose shot carries a heart in the app (the owner's own Favorite); their
    /// Favorite is never turned off, even when Apply was the one that set it.
    static func make(record: CullFinishApplyRecord, now: Date,
                     current: [String: (stars: Int, favorite: Bool)],
                     keepFavorites: Set<String> = []) -> CullFinishUndoPlan? {
        guard record.canUndo(now: now) else { return nil }
        var plan = CullFinishUndoPlan()
        for album in record.albums {
            if !album.added.isEmpty {
                plan.albumRemovals.append(AlbumRemoval(title: album.title, albumID: album.albumID, assets: album.added))
            }
            if album.created && !plan.albumsMade.contains(album.title) { plan.albumsMade.append(album.title) }
        }
        var favoritesSeen = Set<String>()
        for mark in record.marks {
            guard let state = current[mark.asset] else { continue }
            if mark.turnedOnFavorite && state.favorite {
                if mark.heartedInApp == true || keepFavorites.contains(mark.asset) {
                    plan.favoritesKept += 1
                } else if favoritesSeen.insert(mark.asset).inserted {
                    plan.favoritesOff.append(mark.asset)
                }
            }
            if let previous = mark.previousStars, let set = mark.newStars, state.stars == set {
                plan.starRestores[mark.asset] = previous
            }
        }
        return plan.isEmpty ? nil : plan
    }

    /// The hearts Undo should treat as the owner's own (`make`'s `keepFavorites`). `hearts`: assets with a
    /// heart now; `heartsLoadedAt`: when the hearts were read from Photos; `heartedSinceLoad`: assets given a
    /// heart in the app since then. Hearts read from Photos after Apply include every Favorite Apply turned
    /// on (after the app is reopened), so only the hearts given since count, with the ones the record kept
    /// (`MarkChange.heartedInApp`). A record saved before that was kept still uses every heart.
    static func heartsToKeep(record: CullFinishApplyRecord, hearts: Set<String>, heartsLoadedAt: Date?,
                             heartedSinceLoad: Set<String>) -> Set<String> {
        let recordKnowsHearts = record.marks.allSatisfy { $0.heartedInApp != nil }
        guard recordKnowsHearts, let loaded = heartsLoadedAt, loaded > record.appliedAt else { return hearts }
        return heartedSinceLoad.intersection(hearts)
    }

    /// The assets whose state the plan needs (for one Photos fetch).
    static func assetsToCheck(_ record: CullFinishApplyRecord) -> [String] {
        record.marks.map(\.asset)
    }
}

/// How Undo went, step by step, and what is left to try again.
struct CullFinishUndoOutcome: Equatable, Sendable {
    /// Assets taken out, per album title.
    var removed: [String: Int] = [:]
    var favoritesTurnedOff = 0
    var ratingsRestored = 0
    /// Album titles whose removal failed, and whether the Favorites or ratings step failed.
    var failedAlbums: Set<String> = []
    var favoritesFailed = false
    var ratingsFailed = false
    var errors: [String] = []

    var anyFailed: Bool { !failedAlbums.isEmpty || favoritesFailed || ratingsFailed }

    /// What can still be undone after a partly failed Undo: only the steps that failed, with the same time
    /// limit. Nil when everything worked.
    func remaining(of record: CullFinishApplyRecord) -> CullFinishApplyRecord? {
        guard anyFailed else { return nil }
        var left = record
        left.albums = record.albums.filter { failedAlbums.contains($0.title) }
        left.marks = record.marks.compactMap { mark in
            var mark = mark
            if !favoritesFailed { mark.turnedOnFavorite = false }
            if !ratingsFailed { mark.previousStars = nil; mark.newStars = nil }
            return mark.turnedOnFavorite || mark.newStars != nil ? mark : nil
        }
        return left.isEmpty ? nil : left
    }
}

/// What the Finish sheet allows while something runs.
enum CullFinishActivity {
    /// Apply, Delete and the other actions wait while an action or an Undo of Apply runs.
    static func actionsDisabled(busy: Bool, undoing: Bool) -> Bool {
        busy || undoing
    }
}

/// The words for Undo on the Finish sheet.
enum CullFinishUndoWording {
    static let buttonTitle = "Undo Apply in Photos"
    /// In Result while Undo runs.
    static let inProgress = "Undoing Apply in Photos\u{2026}"

    /// Under the button: what Undo does and how long it is offered.
    static func explanation(minutesLeft: Int) -> String {
        let time = minutesLeft == 1 ? "1 more minute" : "\(minutesLeft) more minutes"
        return "For \(time): takes the photos back out of the albums and undoes only the Favorites and ratings this Apply set."
    }

    static func accessibilityHint(minutesLeft: Int) -> String {
        explanation(minutesLeft: minutesLeft)
    }

    /// Under the delete button: deleting is not covered by Undo.
    static let deleteNotUndoable = "Deleting cannot be undone in this app."

    /// "Undone: 12 taken out of “Cull – Keepers”; 3 Favorites turned off."
    static func summary(_ outcome: CullFinishUndoOutcome, albumsMade: [String], favoritesKept: Int = 0) -> String {
        var parts: [String] = []
        for title in outcome.removed.keys.sorted() {
            guard let count = outcome.removed[title], count > 0 else { continue }
            parts.append("\(count) taken out of \u{201C}\(title)\u{201D}")
        }
        if outcome.favoritesTurnedOff > 0 {
            parts.append(outcome.favoritesTurnedOff == 1 ? "1 Favorite turned off" : "\(outcome.favoritesTurnedOff) Favorites turned off")
        }
        if outcome.ratingsRestored > 0 {
            parts.append(outcome.ratingsRestored == 1 ? "1 rating put back" : "\(outcome.ratingsRestored) ratings put back")
        }
        var line = parts.isEmpty ? "Nothing was undone" : "Undone: " + parts.joined(separator: "; ")
        if favoritesKept > 0 {
            line += favoritesKept == 1 ? ". 1 Favorite stays on because it has a heart in this app"
                : ". \(favoritesKept) Favorites stay on because they have a heart in this app"
        }
        if outcome.anyFailed { line += ". Some changes were not undone; tap Undo to try again" }
        let kept = albumsMade.filter { title in !outcome.failedAlbums.contains(title) }
        if !kept.isEmpty {
            let names = kept.map { "\u{201C}\($0)\u{201D}" }.joined(separator: " and ")
            line += ". The album\(kept.count == 1 ? "" : "s") \(names) stay\(kept.count == 1 ? "s" : "") in Photos; delete \(kept.count == 1 ? "it" : "them") there if you like"
        }
        return line + "."
    }

    /// Shown when the time ran out between opening and tapping.
    static let expired = "Undo is no longer available: it is offered for 10 minutes after Apply."

    /// Shown when Photos already looks as it did before Apply (changed back by hand, or photos removed).
    static let nothingLeft = "Nothing left to undo: those photos are already as they were before Apply."
}
