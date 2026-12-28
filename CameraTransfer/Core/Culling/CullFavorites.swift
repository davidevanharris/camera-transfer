import Foundation

// Favorites in the culling tool. A heart on a frame:
// - Apple Photos source: sets / clears the real Photos Favorite right away (PHAssetChangeRequest.isFavorite).
//   When Photos refuses the change, the wish is kept here as *pending* and written by "Apply".
// - Card / folder / Library source: the shot is marked here; it becomes a Favorite when it is imported to
//   Photos, and gets 5 stars in the XMP sidecar when sidecars are written.
// Favoriting implies Keep. Only an explicit heart tap (or undo of one) ever clears a Favorite.

/// Pure rules for favorites, so they can be tested without PhotoKit.
enum CullFavoritePlanner {
    /// What one heart action changes: favourite state per shot, plus the decisions it implies
    /// (favouriting keeps the shot; un-favouriting leaves the decision alone).
    struct Change: Equatable, Sendable {
        var favoritesBefore: [CullContentID: Bool] = [:]
        var favoritesAfter: [CullContentID: Bool] = [:]
        var decisionsBefore: [CullContentID: CullDecision] = [:]
        var decisionsAfter: [CullContentID: CullDecision] = [:]

        var isEmpty: Bool { favoritesBefore == favoritesAfter && decisionsBefore == decisionsAfter }
    }

    /// Sets `value` on `ids`. Nothing changes for shots that already have that state (their decisions
    /// are left alone too), except that favouriting an already-favourite shot that is not kept keeps it.
    static func set(_ value: Bool, ids: [CullContentID], favorites: Set<CullContentID>,
                    decisions: [CullContentID: CullDecision]) -> Change {
        var change = Change()
        for id in ids {
            let was = favorites.contains(id)
            if was != value {
                change.favoritesBefore[id] = was
                change.favoritesAfter[id] = value
            }
            let decision = decisions[id] ?? .undecided
            if value && decision != .keep {
                change.decisionsBefore[id] = decision
                change.decisionsAfter[id] = .keep
            }
        }
        return change
    }

    /// The heart toggles one shot: on when it is not a favourite, off when it is.
    static func toggle(_ id: CullContentID, favorites: Set<CullContentID>, decisions: [CullContentID: CullDecision]) -> Change {
        set(!favorites.contains(id), ids: [id], favorites: favorites, decisions: decisions)
    }

    /// What the review shows: the library's state with not-yet-written wishes on top.
    static func effective(library: Set<CullContentID>, pending: [CullContentID: Bool]) -> Set<CullContentID> {
        var result = library
        for (id, value) in pending {
            if value { result.insert(id) } else { result.remove(id) }
        }
        return result
    }

    /// Imported shots that should now become Favorites in Photos: every asset of a favourite shot.
    static func assetsToFavorite(imported: [CullContentID: String], favorites: Set<CullContentID>) -> [String] {
        imported.compactMap { id, asset in favorites.contains(id) ? asset : nil }.sorted()
    }
}

/// Hearts that are not (yet) in Apple Photos, per content identity, across launches
/// (Application Support/Culling/favorites.json):
/// - files (cards, folders, the app's Library): `true` for every favourite shot;
/// - Photos assets: a pending change (`true` = make Favorite, `false` = clear it) that Photos refused
///   when the heart was tapped; "Apply" writes it and removes it here.
final class CullFavoriteStore: @unchecked Sendable {
    static let shared = CullFavoriteStore()

    let fileURL: URL
    private let lock = NSLock()
    private var entries: [String: Bool]?

    init(directory: URL? = nil) {
        let base = directory ?? CullStorage.directory
        fileURL = base.appendingPathComponent("favorites.json")
    }

    func value(for id: CullContentID) -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()[id.rawValue]
    }

    func values(for ids: [CullContentID]) -> [CullContentID: Bool] {
        lock.lock()
        defer { lock.unlock() }
        let all = loadLocked()
        var result: [CullContentID: Bool] = [:]
        for id in ids {
            if let value = all[id.rawValue] { result[id] = value }
        }
        return result
    }

    /// Whether a file on a card is a favourite (by the same identity the culling sources use).
    func isFavorite(filename: String, captureDate: Date?, size: Int64, modified: Date? = nil) -> Bool {
        value(for: .file(filename: filename, captureDate: captureDate, size: size, modified: modified)) == true
    }

    /// Sets (`true` / `false`) or removes (nil) the entry for every id.
    func set(_ value: Bool?, for ids: [CullContentID]) {
        guard !ids.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var all = loadLocked()
        for id in ids {
            if let value { all[id.rawValue] = value } else { all.removeValue(forKey: id.rawValue) }
            if unreadable != nil { unreadable?[id.rawValue] = .some(value) }
        }
        entries = all
        // Only a complete set is written, and inside the lock so two changes are written in the order made.
        guard unreadable == nil else { return }
        CullFavoriteStore.write(all, to: fileURL)
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked().count
    }

    func clearAll() {
        lock.lock()
        entries = [:]
        unreadable = nil
        lock.unlock()
        try? FileManager.default.removeItem(at: fileURL)
    }

    private static func write(_ entries: [String: Bool], to url: URL) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: url, options: .atomic)
        } catch {
            // Kept in memory; written with the next change.
        }
    }

    /// Non-nil while the file is there but could not be read (`ChangeLog.Snapshot.unreadable`): the changes made meanwhile
    /// (nil value: removed). The file is not written until it was read again.
    private var unreadable: [String: Bool?]?

    private func loadLocked() -> [String: Bool] {
        if let entries, unreadable == nil { return entries }
        var loaded: [String: Bool] = [:]
        switch ChangeLog.readSnapshot(fileURL) {
        case .unreadable:
            if unreadable == nil { unreadable = [:] }
            if entries == nil { entries = [:] }
            return entries ?? [:]
        case .data(let data):
            if let decoded = try? JSONDecoder().decode([String: Bool].self, from: data) {
                loaded = decoded
            } else {
                // Damaged: kept beside it, never silently replaced.
                let aside = fileURL.deletingLastPathComponent()
                    .appendingPathComponent("favorites.unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: fileURL, to: aside)
            }
        case .missing:
            break
        }
        for (key, value) in unreadable ?? [:] {
            if let value { loaded[key] = value } else { loaded.removeValue(forKey: key) }
        }
        let hadChanges = !(unreadable ?? [:]).isEmpty
        unreadable = nil
        entries = loaded
        if hadChanges { CullFavoriteStore.write(loaded, to: fileURL) }
        return loaded
    }
}
