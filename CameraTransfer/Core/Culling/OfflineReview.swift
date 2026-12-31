import Foundation

// Ready for offline review: the photos of every cull waiting for review, kept sharp on this device so they can be
// judged at 100% with no connection. With "Let Photos Download iCloud Originals" on, Photos (not this app) is asked
// for each photo at review size; the app writes that rendering as a HEIC file in its Caches folder (iOS may purge it;
// every file is checked before it counts as ready). No original's bytes are copied and nothing in Photos changes.
// This file is the pure part (order, room, words) and the small store; all of it is unit-tested (OfflineReviewTests).

/// One cull waiting for review, as the preparer sees it.
struct OfflineReviewSession: Equatable, Sendable {
    /// `CullSessionIdentity` of the cull.
    var id: String
    /// When it was last open: the most recent cull comes first.
    var recency: Date
    /// Photos local identifiers in review order (the shot's primary asset, the one the review shows).
    var photos: [String]
    /// The suggested picks, best first (known for the cull that is open).
    var picks: [String] = []
    /// Frames of the burst open now: they come before everything else of this cull.
    var focus: [String] = []
    /// Rejected photos are never fetched.
    var rejected: Set<String> = []

    /// The photos to have ready: all of them but the rejected ones, each once.
    var wanted: [String] {
        var seen = Set<String>()
        return photos.filter { !rejected.contains($0) && seen.insert($0).inserted }
    }
}

/// The order of work. Pure.
enum OfflineReviewPlan {
    struct Step: Equatable, Sendable {
        var session: String
        var photo: String
    }

    /// The cull open now first, then the others, most recent first. Within a cull: the open burst's frames, then the
    /// picks, then the other frames nearest a pick first (in review order when there are no picks). A photo in two
    /// culls is fetched once, for the first of them; ready photos and rejected ones are left out.
    static func steps(sessions: [OfflineReviewSession], openID: String?, ready: Set<String>,
                      skip: Set<String> = []) -> [Step] {
        var result: [Step] = []
        var taken = ready.union(skip)
        for session in ranked(sessions, openID: openID) {
            for photo in order(session) where taken.insert(photo).inserted {
                result.append(Step(session: session.id, photo: photo))
            }
        }
        return result
    }

    /// The culls in priority order: the open one, then the most recent.
    static func ranked(_ sessions: [OfflineReviewSession], openID: String?) -> [OfflineReviewSession] {
        sessions.sorted { lhs, rhs in
            let lOpen = lhs.id == openID, rOpen = rhs.id == openID
            if lOpen != rOpen { return lOpen }
            if lhs.recency != rhs.recency { return lhs.recency > rhs.recency }
            return lhs.id < rhs.id
        }
    }

    /// One cull's photos in the order they are fetched.
    static func order(_ session: OfflineReviewSession) -> [String] {
        let wanted = session.wanted
        let wantedSet = Set(wanted)
        var first: [String] = []
        var seen = Set<String>()
        for photo in session.focus + session.picks where wantedSet.contains(photo) && seen.insert(photo).inserted {
            first.append(photo)
        }
        let position = Dictionary(wanted.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let anchors = first.compactMap { position[$0] }.sorted()
        let rest = wanted.filter { !seen.contains($0) }
        guard !anchors.isEmpty else { return first + rest }
        func distance(_ photo: String) -> Int {
            guard let index = position[photo] else { return Int.max }
            var best = Int.max
            for anchor in anchors { best = min(best, abs(anchor - index)) }
            return best
        }
        let sortedRest = rest.enumerated().sorted { lhs, rhs in
            let l = distance(lhs.element), r = distance(rhs.element)
            return l != r ? l < r : lhs.offset < rhs.offset
        }.map(\.element)
        return first + sortedRest
    }
}

/// Making room under the size limit. Pure.
enum OfflineReviewRoom {
    struct Held: Equatable, Sendable {
        var photo: String
        var bytes: Int
        /// The culls this photo is kept for.
        var sessions: Set<String>
    }

    /// Photos to remove so that `incoming` more bytes fit under `cap`, or nil when that cannot be done without
    /// touching a photo of the cull being reviewed (`protected`) or of a cull that comes before (or is) the one the
    /// new photo is for. Photos of the culls that come last go first. `rank` holds each waiting cull's place (0 first);
    /// a photo kept only for culls that are no longer waiting goes before any other.
    static func evictions(held: [Held], incoming: Int, cap: Int, rank: [String: Int], forRank: Int,
                          protected: Set<String>) -> [String]? {
        var used = held.reduce(0) { $0 + $1.bytes }
        if used + incoming <= cap { return [] }
        func place(_ entry: Held) -> Int {
            entry.sessions.compactMap { rank[$0] }.min() ?? Int.max
        }
        let candidates = held
            .filter { entry in entry.sessions.isDisjoint(with: protected) && place(entry) > forRank }
            .sorted { lhs, rhs in
                let l = place(lhs), r = place(rhs)
                return l != r ? l > r : lhs.photo > rhs.photo
            }
        var removed: [String] = []
        for entry in candidates {
            guard used + incoming > cap else { break }
            used -= entry.bytes
            removed.append(entry.photo)
        }
        return used + incoming <= cap ? removed : nil
    }
}

/// Whether the review shows the offline copy. Pure.
enum OfflineReviewLoader {
    /// The copy is used only when Photos gave nothing, or a picture clearly smaller than both what was asked for and
    /// the photo itself (the small local preview of an original in iCloud). A full-size local original wins.
    static func prefersCopy(localLongEdge: Int?, wanted: Int, photoLongEdge: Int, copyLongEdge: Int) -> Bool {
        guard copyLongEdge > 0 else { return false }
        guard let local = localLongEdge, local > 0 else { return true }
        let needed = photoLongEdge > 0 ? min(wanted, photoLongEdge) : wanted
        return local * 10 < needed * 9 && copyLongEdge > local
    }
}

/// How far one cull is.
struct OfflineReviewStatus: Equatable, Sendable {
    enum State: Equatable, Sendable {
        /// Every photo that is wanted is ready.
        case ready
        /// Photos are being fetched now.
        case working
        /// Another cull comes first.
        case waiting
        case needsSwitch
        case noConnection
        case memoryShort
        /// The app is not on screen.
        case inBackground
        case storageFull
        /// Nothing more to try now; some photos Photos could not give.
        case incomplete
    }

    var state: State
    var ready: Int
    var total: Int
    /// Photos Photos could not give this time (not counted ready).
    var failed: Int = 0
}

/// What the status says (sentence case, digits; docs/STATUS-LANGUAGE.md).
enum OfflineReviewWording {
    static let switchName = "Let Photos Download iCloud Originals"
    static let turnOn = "Turn On"
    static let needsSwitchLine = "To review these offline at full size, turn on \(switchName). Photos then downloads them; they use storage and data."

    static func line(_ status: OfflineReviewStatus, cap: Int64 = OfflineReviewStore.defaultCap, locale: Locale = .current) -> String {
        let counts = "\(number(status.ready, locale)) of \(number(status.total, locale))"
        switch status.state {
        case .ready:
            return status.total == 1 ? "Ready offline" : "Ready offline: all \(number(status.total, locale)) photos"
        case .working:
            return "Getting full-size photos: \(counts)"
        case .waiting:
            return "Waiting to get full-size photos: \(counts) ready"
        case .needsSwitch:
            return "Not ready offline: needs \(switchName)"
        case .noConnection:
            return "Paused: no connection. \(counts) ready offline"
        case .memoryShort:
            return "Paused: memory is short. \(counts) ready offline"
        case .inBackground:
            return "Paused until the app is open. \(counts) ready offline"
        case .storageFull:
            return "\(counts) ready offline. The \(ByteCountFormatter.string(fromByteCount: cap, countStyle: .file)) limit is reached"
        case .incomplete:
            let missing = status.failed == 1 ? "1 photo" : "\(number(status.failed, locale)) photos"
            return "\(counts) ready offline. Photos couldn't give \(missing); they are tried again later"
        }
    }

    /// Under the setting: what it does now, the storage and data it uses, and the limit.
    static func settingsFooter(used: Int64, cap: Int64 = OfflineReviewStore.defaultCap) -> String {
        let limit = ByteCountFormatter.string(fromByteCount: cap, countStyle: .file)
        let now = used > 0 ? " (now \(ByteCountFormatter.string(fromByteCount: used, countStyle: .file)))" : ""
        return "Culling runs on this device. With iCloud originals on, Photos (not this app) may download an original, "
            + "and the photos of culls waiting for review are kept on this device at full review size, so you can judge "
            + "them offline. This uses mobile data or Wi-Fi, and storage up to \(limit)\(now); the copies go when a "
            + "review is finished. With it off, photos in iCloud are judged and shown from a smaller copy."
    }

    /// The status word's kind (StatusLabel).
    static func kind(_ state: OfflineReviewStatus.State) -> StatusKind {
        switch state {
        case .ready: return .done
        case .working: return .running
        case .waiting: return .waiting
        case .needsSwitch: return .needsYou
        case .noConnection, .memoryShort, .inBackground: return .paused
        case .storageFull, .incomplete: return .partlyDone
        }
    }

    static func number(_ value: Int, _ locale: Locale) -> String {
        value.formatted(.number.locale(locale))
    }
}

/// Caches/OfflineReview: one HEIC file per photo and index.json, which says which culls each is kept for. Safe from
/// any thread (one lock). A file iOS purged is simply not ready any more.
final class OfflineReviewStore: @unchecked Sendable {
    static let shared = OfflineReviewStore()

    /// The most the copies may take (about 1,300 photos at 3 MB).
    static let defaultCap: Int64 = 4 * 1024 * 1024 * 1024

    struct Entry: Codable, Equatable, Sendable {
        var file: String
        var bytes: Int
        var longEdge: Int
        var sessions: Set<String>
    }

    struct Contents: Codable, Equatable {
        static let currentVersion = 1
        var version = Contents.currentVersion
        var entries: [String: Entry] = [:]
    }

    let folder: URL
    let cap: Int64
    private let lock = NSLock()
    private var cached: Contents?
    private let fileExists: @Sendable (URL) -> Bool

    init(folder: URL? = nil, cap: Int64 = OfflineReviewStore.defaultCap,
         fileExists: @escaping @Sendable (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        self.folder = folder ?? caches.appendingPathComponent("OfflineReview", isDirectory: true)
        self.cap = cap
        self.fileExists = fileExists
    }

    var indexURL: URL { folder.appendingPathComponent("index.json") }

    /// Where a photo's copy goes (named by a hash of its identifier, never by the photo's name).
    func fileURL(for photo: String) -> URL {
        folder.appendingPathComponent(CullSessionIdentity.stableHash(photo) + ".heic")
    }

    /// The copy of a photo, when it is there.
    func copy(for photo: String) -> (url: URL, longEdge: Int)? {
        lock.lock()
        let entry = loadLocked().entries[photo]
        lock.unlock()
        guard let entry else { return nil }
        let url = folder.appendingPathComponent(entry.file)
        return fileExists(url) ? (url, entry.longEdge) : nil
    }

    /// Photos whose copy is there (an entry whose file iOS purged is dropped).
    func readyPhotos() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        var contents = loadLocked()
        let gone = contents.entries.filter { !fileExists(folder.appendingPathComponent($0.value.file)) }.map(\.key)
        if !gone.isEmpty {
            for photo in gone { contents.entries[photo] = nil }
            saveLocked(contents)
        }
        return Set(contents.entries.keys)
    }

    func held() -> [OfflineReviewRoom.Held] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked().entries.map { OfflineReviewRoom.Held(photo: $0.key, bytes: $0.value.bytes, sessions: $0.value.sessions) }
    }

    /// The ready photos kept for one cull.
    func photos(inSession id: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked().entries.filter { $0.value.sessions.contains(id) }.map(\.key).sorted()
    }

    var usedBytes: Int64 {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked().entries.values.reduce(Int64(0)) { $0 + Int64($1.bytes) }
    }

    /// A copy was written at `fileURL(for:)`.
    func add(photo: String, bytes: Int, longEdge: Int, session: String) {
        mutate { contents in
            var sessions = contents.entries[photo]?.sessions ?? []
            sessions.insert(session)
            contents.entries[photo] = Entry(file: fileURL(for: photo).lastPathComponent, bytes: bytes, longEdge: longEdge,
                                            sessions: sessions)
        }
    }

    /// Records which waiting culls each ready photo belongs to, and removes the copies no waiting cull wants (its
    /// review finished, or it was removed from the list). Returns how many were removed.
    @discardableResult
    func reconcile(wanted: [String: Set<String>]) -> Int {
        var removed: [String] = []
        mutate { contents in
            for (photo, entry) in contents.entries {
                let sessions = wanted[photo] ?? []
                if sessions.isEmpty {
                    removed.append(entry.file)
                    contents.entries[photo] = nil
                } else if sessions != entry.sessions {
                    contents.entries[photo]?.sessions = sessions
                }
            }
        }
        for file in removed { try? FileManager.default.removeItem(at: folder.appendingPathComponent(file)) }
        return removed.count
    }

    func remove(photos: [String]) {
        var files: [String] = []
        mutate { contents in
            for photo in photos {
                if let entry = contents.entries.removeValue(forKey: photo) { files.append(entry.file) }
            }
        }
        for file in files { try? FileManager.default.removeItem(at: folder.appendingPathComponent(file)) }
    }

    /// Every copy goes ("Clear analysis cache").
    func clear() {
        lock.lock()
        defer { lock.unlock() }
        cached = Contents()
        try? FileManager.default.removeItem(at: folder)
    }

    private func mutate(_ change: (inout Contents) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var contents = loadLocked()
        let before = contents
        change(&contents)
        guard contents != before else { return }
        saveLocked(contents)
    }

    private func saveLocked(_ contents: Contents) {
        cached = contents
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(contents).write(to: indexURL, options: .atomic)
        } catch {
            // Kept in memory; written with the next change.
        }
    }

    /// A missing or unreadable index reads as empty: the copies it named are then not counted (and are written
    /// again when wanted, over the same file names).
    private func loadLocked() -> Contents {
        if let cached { return cached }
        var loaded = Contents()
        if let data = try? Data(contentsOf: indexURL),
           let decoded = try? JSONDecoder().decode(Contents.self, from: data),
           decoded.version <= Contents.currentVersion {
            loaded = decoded
        }
        cached = loaded
        return loaded
    }
}
