import Foundation

// Favorites Not in an Album (pure part): which favorites are not yet in a chosen album, most often an
// iCloud Shared Album.
//
// An item in a Shared Album is not the same PhotoKit item as the library original: it has its own
// identifier, is usually a smaller re-encoded copy, may have lost its original file name, and videos are
// re-encoded. So a favorite is matched to an album item by evidence: capture time (to the second, or the
// same minutes and seconds a whole number of quarter hours apart when a time zone was lost), photo or
// video, shape (aspect ratio, either way round), duration for videos, and, when the album keeps them, the
// original file name and the fraction of a second.
//
// Every album item can stand for one library item only, and the favorite's non-favorite neighbours taken
// in the same second (burst frames, other cameras) compete for it too, so a burst with one frame shared
// does not count as all shared. When the evidence is not clear the answer is "Probably in the album",
// never "Not in the album": the default action must not add a duplicate.

/// One photo or video, as plain values (from the library or from the album).
struct FavAlbumItem: Equatable, Hashable, Sendable, Identifiable {
    enum Kind: String, Sendable { case photo, video, other }

    var id: String
    var kind: Kind
    /// Capture time in seconds since 1970, with the fraction of a second when known.
    var created: Double?
    var width: Int
    var height: Int
    /// Seconds (videos).
    var duration: Double = 0
    /// The original file name when known ("IMG_0412.HEIC").
    var filename: String?
    var isFavorite = false

    var date: Date? { created.map { Date(timeIntervalSince1970: $0) } }
}

/// The answer for one favorite.
enum FavAlbumStatus: String, Equatable, Sendable {
    /// A clear match in the album.
    case inAlbum
    /// Nothing in the album could be this favorite.
    case notInAlbum
    /// Something in the album may be this favorite, but the evidence is not clear.
    case probably
}

/// Why a favorite is "Probably" (for its accessibility label and the section footer).
enum FavAlbumDoubt: String, Equatable, Sendable {
    /// Same moment, but a different shape or length (for example cropped or trimmed).
    case differentShape
    /// Several photos from the same second and fewer copies in the album.
    case severalAlike
    /// Same minutes and seconds, a whole number of hours apart (a lost time zone).
    case timeShifted
    /// Same moment, but a different file name.
    case differentName

    var text: String {
        switch self {
        case .differentShape: return "Taken at the same moment as an item in the album, but a different shape or length"
        case .severalAlike: return "Several photos from the same second, and fewer of them in the album"
        case .timeShifted: return "Matches an item in the album taken a whole number of hours apart"
        case .differentName: return "Taken at the same moment as an item in the album, with a different file name"
        }
    }
}

struct FavAlbumOutcome: Equatable, Sendable {
    var status: FavAlbumStatus
    /// The album item it was matched to (strong matches only).
    var matchedID: String?
    var doubt: FavAlbumDoubt?
}

enum FavAlbumMatcher {
    /// Aspect ratios within 1.5% are the same shape (a 6000 × 4000 photo is 2048 × 1365 when downscaled).
    static let aspectTolerance = 0.015
    /// Durations agree within 1 s or 3%, whichever is more (re-encoded videos gain or lose a frame or two).
    static let durationSeconds = 1.0
    static let durationFraction = 0.03
    /// Fractions of a second that agree within 10 ms are the same frame.
    static let fractionTolerance = 0.011
    /// Time zones are whole quarter hours, at most 14 hours apart.
    static let zoneStep = 900.0
    static let zoneLimit = 14.0 * 3600

    enum Time: Equatable { case same, zoneShifted }

    /// How two items relate. `names` is whether to use file names (see `namesAreReliable`).
    struct Evidence: Equatable {
        var time: Time
        var shapeAgrees: Bool
        /// true: same stem; false: different stems; nil: unknown or not used.
        var nameAgrees: Bool?
        /// true: same fraction of a second; false: different; nil: unknown (either is a whole second).
        var fractionAgrees: Bool?

        /// A match that stands on its own.
        var isStrong: Bool {
            guard shapeAgrees, nameAgrees != false, fractionAgrees != false else { return false }
            switch time {
            case .same: return nameAgrees == true || fractionAgrees == true
            case .zoneShifted: return nameAgrees == true
            }
        }

        /// Same second and shape and nothing that tells items apart: a match only when it is the one
        /// candidate on both sides.
        var isPlain: Bool {
            time == .same && shapeAgrees && nameAgrees == nil && fractionAgrees == nil
        }

        var doubt: FavAlbumDoubt {
            if !shapeAgrees { return .differentShape }
            if time == .zoneShifted { return .timeShifted }
            if nameAgrees == false { return .differentName }
            return .severalAlike
        }
    }

    /// The upper-cased name without its extension ("IMG_0412"), or nil when there is none.
    static func stem(_ filename: String?) -> String? {
        guard let filename else { return nil }
        let trimmed = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let stem = (trimmed as NSString).deletingPathExtension
        return (stem.isEmpty ? trimmed : stem).uppercased()
    }

    static func timeRelation(_ a: Double?, _ b: Double?) -> Time? {
        guard let a, let b else { return nil }
        let delta = abs(a - b)
        if delta < 1 { return .same }
        guard delta <= zoneLimit + 1 else { return nil }
        let steps = (delta / zoneStep).rounded()
        guard steps >= 1, abs(delta - steps * zoneStep) < 1 else { return nil }
        return .zoneShifted
    }

    /// Long side over short side, or nil when a size is unknown.
    static func aspect(_ width: Int, _ height: Int) -> Double? {
        guard width > 0, height > 0 else { return nil }
        return Double(max(width, height)) / Double(min(width, height))
    }

    /// Same shape either way round (a copy may have its rotation applied), and for videos the same length.
    static func shapeAgrees(_ a: FavAlbumItem, _ b: FavAlbumItem) -> Bool {
        if let x = aspect(a.width, a.height), let y = aspect(b.width, b.height), abs(x - y) / x > aspectTolerance {
            return false
        }
        if a.kind == .video && b.kind == .video && a.duration > 0 && b.duration > 0 {
            let allowed = max(durationSeconds, durationFraction * max(a.duration, b.duration))
            if abs(a.duration - b.duration) > allowed { return false }
        }
        return true
    }

    /// The fraction of a second, or nil when the time is a whole second (copies often lose it).
    static func fraction(_ time: Double?) -> Double? {
        guard let time else { return nil }
        let value = time - time.rounded(.down)
        return value < 0.0005 || value > 0.9995 ? nil : value
    }

    static func evidence(_ library: FavAlbumItem, _ album: FavAlbumItem, useNames: Bool) -> Evidence? {
        guard library.kind == album.kind, let time = timeRelation(library.created, album.created) else { return nil }
        var result = Evidence(time: time, shapeAgrees: shapeAgrees(library, album), nameAgrees: nil, fractionAgrees: nil)
        if useNames, let a = stem(library.filename), let b = stem(album.filename) {
            result.nameAgrees = a == b
        }
        if time == .same, let a = fraction(library.created), let b = fraction(album.created) {
            result.fractionAgrees = abs(a - b) <= fractionTolerance
        }
        return result
    }

    /// Whether this album keeps the original file names: of the album items that have a library item of
    /// the same second and shape with a known name, at least half have one with the same name (true when
    /// there is no such item). Albums that rename every copy would otherwise make every match look
    /// doubtful.
    static func namesAreReliable(library: [FavAlbumItem], album: [FavAlbumItem]) -> Bool {
        let bySecond = Dictionary(grouping: library.filter { $0.created != nil && stem($0.filename) != nil }) {
            Int64(($0.created ?? 0).rounded(.down))
        }
        var samples = 0
        var agreeing = 0
        for item in album {
            guard let created = item.created, let name = stem(item.filename) else { continue }
            let second = Int64(created.rounded(.down))
            let nearby = (bySecond[second - 1] ?? []) + (bySecond[second] ?? []) + (bySecond[second + 1] ?? [])
            let candidates = nearby.filter { $0.kind == item.kind && timeRelation($0.created, created) == .same && shapeAgrees($0, item) }
            guard !candidates.isEmpty else { continue }
            samples += 1
            if candidates.contains(where: { stem($0.filename) == name }) { agreeing += 1 }
        }
        // No item to judge by: names are all there is to go on, so they are used.
        return samples == 0 || agreeing * 2 >= samples
    }

    /// The answer for every favorite in `library` (items with `isFavorite`). `library` also holds the
    /// non-favorite items taken in the same seconds, which compete for album items but get no answer.
    static func match(library: [FavAlbumItem], album: [FavAlbumItem]) -> [String: FavAlbumOutcome] {
        let useNames = namesAreReliable(library: library, album: album)
        var libraryTaken: [String: String] = [:]   // library id -> album id
        var albumTaken: Set<String> = []

        // The same item (an album of your own library).
        let albumIDs = Set(album.map(\.id))
        for item in library where albumIDs.contains(item.id) {
            libraryTaken[item.id] = item.id
            albumTaken.insert(item.id)
        }

        // Candidate pairs, found through the album items' seconds.
        var byRemainder: [Int64: [FavAlbumItem]] = [:]
        for item in album where !albumTaken.contains(item.id) {
            guard let created = item.created else { continue }
            let second = Int64(created.rounded(.down))
            byRemainder[mod(second, Int64(zoneStep)), default: []].append(item)
        }
        struct Pair {
            var library: FavAlbumItem
            var album: FavAlbumItem
            var evidence: Evidence
            var gap: Double
        }
        var pairs: [Pair] = []
        for item in library where libraryTaken[item.id] == nil {
            guard let created = item.created else { continue }
            let second = Int64(created.rounded(.down))
            var seen: Set<String> = []
            for remainder in [second - 1, second, second + 1].map({ mod($0, Int64(zoneStep)) }) {
                for candidate in byRemainder[remainder] ?? [] where seen.insert(candidate.id).inserted {
                    guard let found = Self.evidence(item, candidate, useNames: useNames) else { continue }
                    pairs.append(Pair(library: item, album: candidate, evidence: found,
                                      gap: abs((item.created ?? 0) - (candidate.created ?? 0))))
                }
            }
        }

        // 1. Strong pairs, best first: name and fraction, then name, then fraction; closest in time.
        func rank(_ e: Evidence) -> Int {
            (e.nameAgrees == true ? 2 : 0) + (e.fractionAgrees == true ? 1 : 0) + (e.time == .same ? 4 : 0)
        }
        let strong = pairs.filter(\.evidence.isStrong).sorted {
            let a = rank($0.evidence), b = rank($1.evidence)
            if a != b { return a > b }
            if $0.gap != $1.gap { return $0.gap < $1.gap }
            return ($0.library.id, $0.album.id) < ($1.library.id, $1.album.id)
        }
        var winners: [String: Pair] = [:]   // album id -> the pair that took it
        for pair in strong where libraryTaken[pair.library.id] == nil && !albumTaken.contains(pair.album.id) {
            libraryTaken[pair.library.id] = pair.album.id
            albumTaken.insert(pair.album.id)
            winners[pair.album.id] = pair
        }
        // A strong pair that lost to an equally good one (the same photo twice in the library: same name,
        // time and shape) cannot tell which one is in the album.
        var tied: Set<String> = []
        for pair in strong where libraryTaken[pair.library.id] == nil {
            if let winner = winners[pair.album.id], rank(winner.evidence) == rank(pair.evidence),
               abs(winner.gap - pair.gap) <= fractionTolerance {
                tied.insert(pair.library.id)
            }
        }

        // 2. Plain pairs (same second and shape, nothing to tell them apart), in clusters. A cluster with
        //    at least as many album items as library items is all in the album, paired in time order; a
        //    cluster with fewer album items stays undecided ("Probably").
        let plain = pairs.filter { $0.evidence.isPlain && libraryTaken[$0.library.id] == nil && !albumTaken.contains($0.album.id) }
        var parent: [String: String] = [:]
        func find(_ key: String) -> String {
            var key = key
            while let next = parent[key], next != key { key = next }
            return key
        }
        func union(_ a: String, _ b: String) {
            let ra = find(a), rb = find(b)
            if ra != rb { parent[ra] = rb }
        }
        for pair in plain {
            let a = "L|" + pair.library.id, b = "A|" + pair.album.id
            if parent[a] == nil { parent[a] = a }
            if parent[b] == nil { parent[b] = b }
            union(a, b)
        }
        var clusters: [String: (library: [FavAlbumItem], album: [FavAlbumItem])] = [:]
        var placedLibrary: Set<String> = []
        var placedAlbum: Set<String> = []
        for pair in plain {
            let root = find("L|" + pair.library.id)
            if placedLibrary.insert(pair.library.id).inserted { clusters[root, default: ([], [])].library.append(pair.library) }
            if placedAlbum.insert(pair.album.id).inserted { clusters[root, default: ([], [])].album.append(pair.album) }
        }
        var undecided: Set<String> = []
        for root in clusters.keys.sorted() {
            guard let cluster = clusters[root] else { continue }
            if cluster.album.count >= cluster.library.count {
                let libraryInOrder = cluster.library.sorted { ($0.created ?? 0, $0.id) < ($1.created ?? 0, $1.id) }
                let albumInOrder = cluster.album.sorted { ($0.created ?? 0, $0.id) < ($1.created ?? 0, $1.id) }
                for (item, copy) in zip(libraryInOrder, albumInOrder) {
                    libraryTaken[item.id] = copy.id
                    albumTaken.insert(copy.id)
                }
            } else {
                // Not decided: these album items stay free, so every favorite that could be one of
                // them is "Probably".
                undecided.formUnion(cluster.library.map(\.id))
            }
        }

        // 3. The answers. Anything left with a candidate that is still free is "Probably".
        var doubts: [String: FavAlbumDoubt] = [:]
        for pair in pairs where libraryTaken[pair.library.id] == nil {
            // Taken a whole number of quarter hours apart is a coincidence for one album item in a few
            // hundred; with a different file name or shape as well, it is another photo, not a doubt.
            if pair.evidence.time == .zoneShifted, pair.evidence.nameAgrees == false || !pair.evidence.shapeAgrees { continue }
            if !albumTaken.contains(pair.album.id) {
                let doubt: FavAlbumDoubt = undecided.contains(pair.library.id) && pair.evidence.isPlain ? .severalAlike : pair.evidence.doubt
                if doubts[pair.library.id] == nil || doubt == .severalAlike { doubts[pair.library.id] = doubt }
            }
        }
        var result: [String: FavAlbumOutcome] = [:]
        for item in library where item.isFavorite {
            if let matched = libraryTaken[item.id] {
                result[item.id] = FavAlbumOutcome(status: .inAlbum, matchedID: matched, doubt: nil)
            } else if tied.contains(item.id) {
                result[item.id] = FavAlbumOutcome(status: .probably, matchedID: nil, doubt: .severalAlike)
            } else if let doubt = doubts[item.id] {
                result[item.id] = FavAlbumOutcome(status: .probably, matchedID: nil, doubt: doubt)
            } else {
                result[item.id] = FavAlbumOutcome(status: .notInAlbum, matchedID: nil, doubt: nil)
            }
        }
        return result
    }

    /// The seconds (rounded down) of album items, for finding the library's other items taken then.
    static func albumSeconds(_ album: [FavAlbumItem]) -> Set<Int64> {
        Set(album.compactMap { $0.created.map { Int64($0.rounded(.down)) } })
    }

    /// Seconds where a favorite was taken at the same time as an album item: the library's other items
    /// from these seconds compete for the album items (burst frames, a second camera). Times under a
    /// second apart count as the same moment even across a second boundary, so for every album second a
    /// favorite could match, the seconds on either side of it are read too: a favorite at 10.9 s and a
    /// shared neighbour at 11.1 s both compete for a copy stamped 11.0 s.
    static func contestedSeconds(favorites: [FavAlbumItem], album: [FavAlbumItem]) -> [Int64] {
        let seconds = albumSeconds(album)
        var result: Set<Int64> = []
        for item in favorites {
            guard let created = item.created else { continue }
            let second = Int64(created.rounded(.down))
            for candidate in [second - 1, second, second + 1] where seconds.contains(candidate) {
                result.formUnion([candidate - 1, candidate, candidate + 1])
            }
        }
        return result.sorted()
    }

    private static func mod(_ value: Int64, _ divisor: Int64) -> Int64 {
        let r = value % divisor
        return r < 0 ? r + divisor : r
    }
}

// MARK: - Since filter

enum FavAlbumSince: String, CaseIterable, Identifiable, Sendable {
    case allTime
    case thisYear
    case last30Days
    case sinceNewestInAlbum

    var id: String { rawValue }

    var title: String {
        switch self {
        case .allTime: return "All Time"
        case .thisYear: return "This Year"
        case .last30Days: return "Last 30 Days"
        case .sinceNewestInAlbum: return "Since the Album\u{2019}s Newest"
        }
    }

    /// Favorites taken on or after this time are shown (nil: all). "Since the album's newest" starts just
    /// after the newest item in the album; an empty album shows all.
    func cutoff(now: Date, newestInAlbum: Date?, calendar: Calendar = .current) -> Date? {
        switch self {
        case .allTime:
            return nil
        case .thisYear:
            let year = calendar.component(.year, from: now)
            return calendar.date(from: DateComponents(year: year, month: 1, day: 1))
        case .last30Days:
            return calendar.date(byAdding: .day, value: -30, to: now)
        case .sinceNewestInAlbum:
            return newestInAlbum.map { $0.addingTimeInterval(1) }
        }
    }

    /// The favorites the filter keeps. Favorites without a date are kept only for All Time.
    func filter(_ items: [FavAlbumItem], now: Date, newestInAlbum: Date?, calendar: Calendar = .current) -> [FavAlbumItem] {
        guard let cutoff = cutoff(now: now, newestInAlbum: newestInAlbum, calendar: calendar) else {
            return self == .allTime || newestInAlbum == nil ? items : items.filter { $0.created != nil }
        }
        let limit = cutoff.timeIntervalSince1970
        return items.filter { ($0.created ?? -.infinity) >= limit }
    }
}

// MARK: - Grouping, selection and wording

/// A month of the grid, newest first.
struct FavAlbumMonth: Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var ids: [String]
}

enum FavAlbumLayout {
    /// Newest first; undated last.
    static func newestFirst(_ items: [FavAlbumItem]) -> [FavAlbumItem] {
        items.sorted {
            switch ($0.created, $1.created) {
            case let (a?, b?): return a != b ? a > b : $0.id < $1.id
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return $0.id < $1.id
            }
        }
    }

    /// Months, newest first ("December 2026"); items without a date under "No Date" at the end.
    static func months(_ items: [FavAlbumItem], calendar: Calendar = .current) -> [FavAlbumMonth] {
        var result: [FavAlbumMonth] = []
        for item in newestFirst(items) {
            let key: String
            let title: String
            if let date = item.date {
                let parts = calendar.dateComponents([.year, .month], from: date)
                key = String(format: "%04ld-%02ld", parts.year ?? 0, parts.month ?? 0)
                title = date.formatted(.dateTime.month(.wide).year())
            } else {
                key = "none"
                title = "No Date"
            }
            if result.last?.id == key {
                result[result.count - 1].ids.append(item.id)
            } else {
                result.append(FavAlbumMonth(id: key, title: title, ids: [item.id]))
            }
        }
        return result
    }
}

enum FavAlbumSelection {
    /// What is selected when a result appears or the filter changes: every favorite shown as not in the
    /// album, minus those already handed to the share sheet. "Probably" is never selected by default.
    static func defaults(shown: [FavAlbumItem], outcomes: [String: FavAlbumOutcome], sent: Set<String> = []) -> Set<String> {
        Set(shown.filter { outcomes[$0.id]?.status == .notInAlbum && !sent.contains($0.id) }.map(\.id))
    }

    /// After checking the same album again (back from Photos, pull to refresh): a photo whose finding did
    /// not change keeps the choice the person made; a new photo, or one whose finding changed, gets the
    /// default. Otherwise photos they left out on purpose would be shared after all.
    static func afterRecheck(previous: Set<String>, previousOutcomes: [String: FavAlbumOutcome], shown: [FavAlbumItem],
                             outcomes: [String: FavAlbumOutcome], sent: Set<String> = []) -> Set<String> {
        let fresh = defaults(shown: shown, outcomes: outcomes, sent: sent)
        var result = Set<String>()
        for item in shown {
            let before = previousOutcomes[item.id]?.status
            let now = outcomes[item.id]?.status
            if let before, before == now {
                if previous.contains(item.id) { result.insert(item.id) }
            } else if fresh.contains(item.id) {
                result.insert(item.id)
            }
        }
        return result
    }
}

enum FavAlbumWording {
    static let toolTitle = "Favorites Not in an Album"
    static let toolSubtitle = "Find favorites you haven\u{2019}t added to a shared album yet."

    static func quoted(_ title: String) -> String { "\u{201C}\(title)\u{201D}" }

    static func favorites(_ count: Int) -> String {
        count == 1 ? "1 favorite" : "\(LTFormat.count(count)) favorites"
    }

    /// "12 favorites are not in “Trip”", "Every favorite is already in “Trip”."
    static func headline(notIn: Int, probably: Int = 0, album: String, filtered: Bool) -> String {
        if notIn == 0 && probably > 0 {
            return "No favorites are clearly missing from \(quoted(album))."
        }
        if notIn == 0 {
            return filtered ? "Every favorite in this range is already in \(quoted(album))."
                            : "Every favorite is already in \(quoted(album))."
        }
        return notIn == 1 ? "1 favorite is not in \(quoted(album))" : "\(LTFormat.count(notIn)) favorites are not in \(quoted(album))"
    }

    /// "1 is already there.", "1,204 are already there."
    static func alreadyThere(_ count: Int) -> String {
        count == 1 ? "1 is already there." : "\(LTFormat.count(count)) are already there."
    }

    /// "Probably Already There (3)"
    static func probablyHeader(_ count: Int) -> String {
        "Probably Already There (\(LTFormat.count(count)))"
    }

    static let probablyFooter = "These look like items already in the album, but the copy there is not a clear match. They are not selected, so they are not added twice. Open the album in Photos to check, then select any that are missing."

    /// "12 of 14 selected"
    static func selected(_ selected: Int, of total: Int) -> String {
        "\(LTFormat.count(selected)) of \(LTFormat.count(total)) selected"
    }

    /// The share button: "Share 12…", or "Share 100 of 340…" when the selection is larger than a batch.
    static func shareButton(selected: Int, batch: Int) -> String {
        selected > batch ? "Share \(LTFormat.count(batch)) of \(LTFormat.count(selected))\u{2026}" : "Share \(LTFormat.count(selected))\u{2026}"
    }

    static func shareFooter(album: String, selected: Int, batch: Int) -> String {
        var text = "Opens the share sheet. Choose \u{201C}Add to Shared Album\u{201D} and then \(quoted(album))."
        if selected > batch {
            text += " A full-size copy of each item is made on this device first, which is slow for many items, so they go \(LTFormat.count(batch)) at a time, newest first."
        }
        return text
    }

    static let putInAlbumButton = "Put in an Album\u{2026}"

    /// "To Add to Trip"
    static func helperAlbum(_ album: String) -> String { "To Add to \(album)" }

    static func putInAlbumFooter(album: String, selected: Int) -> String {
        "Makes the album \(quoted(helperAlbum(album))) with just these \(LTFormat.count(selected)), so you can open it in Photos, select all, and add them to \(quoted(album))."
    }

    /// "Add 12 to “Trip”" (only where Photos allows apps to add to that album).
    static func addDirectly(selected: Int, album: String) -> String {
        "Add \(LTFormat.count(selected)) to \(quoted(album))"
    }

    /// Confirmation when the helper album holds items from an earlier run that are not selected now:
    /// "Adds 5 and takes out 3 already in “Trip” and 50 not selected now. …" Items still missing are
    /// never called "no longer missing".
    static func updateHelperMessage(adding: Int, removingInAlbum: Int, removingOther: Int, album: String) -> String {
        var parts: [String] = []
        if removingInAlbum > 0 { parts.append("\(LTFormat.count(removingInAlbum)) already in \(quoted(album))") }
        if removingOther > 0 { parts.append("\(LTFormat.count(removingOther)) not selected now") }
        let out = parts.isEmpty ? "" : "takes out " + parts.joined(separator: " and ")
        let change: String
        switch (adding > 0, out.isEmpty) {
        case (true, false): change = "Adds \(LTFormat.count(adding)) and \(out)"
        case (true, true): change = "Adds \(LTFormat.count(adding))"
        case (false, false): change = "T" + out.dropFirst()
        case (false, true): change = "Changes nothing"
        }
        return change + ". Photos stay in your library. You can undo it."
    }

    /// After the helper album is filled: "“To Add to Trip” now has 12 favorites. Open it in Photos, select all, and add them to “Trip”."
    static func helperDone(count: Int, album: String) -> String {
        "\(quoted(helperAlbum(album))) now has \(favorites(count)). In Photos, open it, select all, and add them to \(quoted(album))."
    }

    static func directDone(count: Int, album: String) -> String {
        "Added \(favorites(count)) to \(quoted(album))."
    }

    /// The grid item's label for VoiceOver.
    static func itemLabel(_ item: FavAlbumItem, status: FavAlbumStatus, selected: Bool, sent: Bool, doubt: FavAlbumDoubt?) -> String {
        var parts: [String] = [item.kind == .video ? "Video" : "Photo"]
        if item.kind == .video, item.duration > 0 { parts.append(duration(item.duration)) }
        parts.append(item.date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "No date")
        if status == .probably { parts.append("Probably already in the album") }
        if let doubt, status == .probably { parts.append(doubt.text) }
        if sent { parts.append("Already sent to the share sheet") }
        parts.append(selected ? "Selected" : "Not selected")
        return parts.joined(separator: ", ")
    }

    /// "0:32", "1:04:10"
    static func duration(_ seconds: Double) -> String {
        let total = Int(saturating: seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%ld:%02ld:%02ld", h, m, s) : String(format: "%ld:%02ld", m, s)
    }

    static let noFavoritesTitle = "No Favorites"
    static let noFavoritesMessage = "Tap the heart on a photo in Photos to make it a favorite. Hidden photos are not included."
    static let noAlbumsTitle = "No Albums"
    static let noAlbumsMessage = "There are no shared albums or albums of your own to compare with. Make one in Photos, then come back."
    static let chooseAlbumTitle = "Choose an Album"
}
