import Foundation

// F10 Subject albums (pure): sorts photos into a few subject albums from the on-device classification
// the culling code already uses (faces, the cat / dog recogniser and VNClassifyImageRequest, combined by
// SubjectKindClassifier), refined with the classifier's own labels for birds, fungi and macro. Adding to
// albums is additive only and skips photos already in the album.

enum LTSubject: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case birds
    case otherAnimals
    case plantsFungi
    case people
    case landscapes
    case buildings
    case macro

    var id: String { rawValue }

    static let folderTitle = "Subjects"

    var title: String {
        switch self {
        case .birds: return "Birds"
        case .otherAnimals: return "Other Animals"
        case .plantsFungi: return "Plants & Fungi"
        case .people: return "People"
        case .landscapes: return "Landscapes"
        case .buildings: return "Buildings"
        case .macro: return "Macro"
        }
    }

    /// "Subjects – Birds".
    var albumTitle: String { "\(LTSubject.folderTitle) \u{2013} \(title)" }

    var symbol: String {
        switch self {
        case .birds: return "bird"
        case .otherAnimals: return "pawprint"
        case .plantsFungi: return "leaf"
        case .people: return "person.2"
        case .landscapes: return "mountain.2"
        case .buildings: return "building.2"
        case .macro: return "camera.macro"
        }
    }

    /// The culling code's kind (for "Treat as" and Your taste).
    var subjectKind: SubjectKind {
        switch self {
        case .birds, .otherAnimals: return .animal
        case .plantsFungi, .macro: return .plant
        case .people: return .person
        case .landscapes: return .landscape
        case .buildings: return .architecture
        }
    }
}

/// The stored result for one photo. `subject` nil: none of the albums fits. `confidence` < 0: the photo
/// could not be read on this device (for example only in iCloud), so it was skipped.
struct LTSubjectResult: Codable, Hashable, Sendable {
    static let currentVersion = 1

    var subject: LTSubject?
    var confidence: Double
    var version: Int = LTSubjectResult.currentVersion

    var unreadable: Bool { confidence < 0 }

    static let unavailable = LTSubjectResult(subject: nil, confidence: -1)

    private enum CodingKeys: String, CodingKey {
        case subject = "s", confidence = "c", version = "v"
    }
}

enum LTSubjectClassifier {
    static let birdWords: Set<String> = ["bird", "songbird", "raptor", "owl", "eagle", "hawk", "falcon", "heron", "egret",
                                         "parrot", "penguin", "gull", "seagull", "duck", "goose", "swan", "hummingbird",
                                         "pigeon", "dove", "crow", "raven", "sparrow", "finch", "robin", "woodpecker",
                                         "kingfisher", "pelican", "flamingo", "ostrich", "peacock", "stork", "crane",
                                         "cormorant", "puffin", "vulture", "magpie", "jay", "warbler", "wren", "chicken",
                                         "rooster", "turkey", "waterfowl", "shorebird", "seabird"]
    static let macroWords: Set<String> = ["macro", "insect", "butterfly", "moth", "bee", "dragonfly", "ladybug", "beetle",
                                          "spider", "arachnid", "caterpillar", "ant", "grasshopper", "dew", "droplet"]
    static let fungusWords: Set<String> = ["mushroom", "fungus", "fungi", "toadstool", "lichen"]

    static func words(_ identifier: String) -> [String] {
        identifier.lowercased().split(whereSeparator: { $0 == "_" || $0 == " " || $0 == "-" })
            .map { SubjectKindClassifier.singular(String($0)) }
    }

    /// Strongest confidence among labels containing one of `set`.
    static func score(_ labels: [SubjectLabel], _ set: Set<String>) -> Double {
        labels.filter { words($0.identifier).contains(where: { set.contains($0) }) }.map(\.confidence).max() ?? 0
    }

    /// The album for a photo from the culling code's evidence (which carries the strongest labels).
    static func decide(_ evidence: SubjectKindEvidence, labels: [SubjectLabel]? = nil) -> LTSubjectResult {
        let labels = labels ?? evidence.labels
        let confidence = max(0, min(1, evidence.confidence))
        switch evidence.kind {
        case .person:
            return LTSubjectResult(subject: .people, confidence: confidence)
        case .animal:
            let bird = score(labels, birdWords)
            let small = score(labels, macroWords)
            if bird >= 0.3 && bird >= small {
                return LTSubjectResult(subject: .birds, confidence: min(1, max(bird, confidence * 0.9)))
            }
            if small >= 0.3 {
                return LTSubjectResult(subject: .macro, confidence: max(small, confidence * 0.8))
            }
            return LTSubjectResult(subject: .otherAnimals, confidence: confidence)
        case .plant:
            let macro = score(labels, ["macro", "dew", "droplet"])
            if macro >= 0.3 {
                return LTSubjectResult(subject: .macro, confidence: max(macro, confidence * 0.8))
            }
            return LTSubjectResult(subject: .plantsFungi, confidence: confidence)
        case .landscape:
            return LTSubjectResult(subject: .landscapes, confidence: confidence)
        case .architecture:
            return LTSubjectResult(subject: .buildings, confidence: confidence)
        case .object, .unknown:
            // Mushrooms and insects the kind classifier left unsure still have an album.
            let fungus = score(labels, fungusWords)
            if fungus >= 0.3 { return LTSubjectResult(subject: .plantsFungi, confidence: fungus) }
            let small = score(labels, macroWords)
            if small >= 0.3 { return LTSubjectResult(subject: .macro, confidence: small) }
            return LTSubjectResult(subject: nil, confidence: confidence)
        }
    }
}

/// How sure a photo must be to go into an album.
enum LTSubjectCertainty: String, CaseIterable, Identifiable, Sendable {
    case confident
    case likely
    case allGuesses

    var id: String { rawValue }

    var minimum: Double {
        switch self {
        case .confident: return 0.7
        case .likely: return 0.5
        case .allGuesses: return 0.3
        }
    }

    var title: String {
        switch self {
        case .confident: return "Confident (70%+)"
        case .likely: return "Likely (50%+)"
        case .allGuesses: return "All guesses (30%+)"
        }
    }
}

/// One photo in the preview.
struct LTSubjectEntry: Identifiable, Hashable, Sendable {
    var id: String
    var confidence: Double
    /// You chose this album yourself.
    var corrected: Bool
    var created: Int64?
}

/// The preview: which photos would go into which album.
struct LTSubjectPlan: Equatable, Sendable {
    var entries: [LTSubject: [LTSubjectEntry]] = [:]
    /// Photos classified (readable) in the scope.
    var classified = 0
    /// Photos that could not be read on this device.
    var unreadable = 0
    /// Classified photos that fit no album or are below the certainty.
    var unsorted = 0

    func count(_ subject: LTSubject) -> Int { entries[subject]?.count ?? 0 }

    func averageConfidence(_ subject: LTSubject) -> Double? {
        guard let list = entries[subject], !list.isEmpty else { return nil }
        return list.map(\.confidence).reduce(0, +) / Double(list.count)
    }

    var total: Int { entries.values.reduce(0) { $0 + $1.count } }
}

enum LTSubjectPlanner {
    /// Builds the plan from stored results and your corrections ("none" removes a photo from every album).
    /// Corrections always count, whatever the certainty.
    static func plan(results: [String: LTSubjectResult], corrections: [String: LTSubjectCorrection],
                     created: [String: Int64?] = [:], certainty: LTSubjectCertainty) -> LTSubjectPlan {
        var plan = LTSubjectPlan()
        for (id, result) in results {
            if result.unreadable && corrections[id] == nil {
                plan.unreadable += 1
                continue
            }
            plan.classified += 1
            let entryCreated = created[id] ?? nil
            if let correction = corrections[id] {
                if let subject = correction.subject {
                    plan.entries[subject, default: []].append(LTSubjectEntry(id: id, confidence: 1, corrected: true, created: entryCreated))
                } else {
                    plan.unsorted += 1
                }
                continue
            }
            guard let subject = result.subject, result.confidence >= certainty.minimum else {
                plan.unsorted += 1
                continue
            }
            plan.entries[subject, default: []].append(LTSubjectEntry(id: id, confidence: result.confidence, corrected: false,
                                                                     created: entryCreated))
        }
        for subject in plan.entries.keys {
            plan.entries[subject]?.sort { ($0.created ?? 0, $0.id) < ($1.created ?? 0, $1.id) }
        }
        return plan
    }
}

/// Your correction for one photo: an album, or none.
struct LTSubjectCorrection: Codable, Hashable, Sendable {
    var subject: LTSubject?
    /// What the app had decided (for Your taste).
    var detected: LTSubject?
}

// MARK: - Adding to albums (additive, never duplicates)

/// What the album code needs from Photos (PhotoKit in the app, a fake in tests). There is no way to
/// delete a photo here: Undo takes the photos it added out of the album again. Removing an album that
/// the add created and that is empty is asked of the writer, which does not do it yet (owner decision).
protocol LTAlbumWriting {
    /// The album's identifier when an album with this title exists (inside `folder` when given).
    func findAlbum(title: String, inFolder folder: String?) async -> String?
    /// Creates the album (and the folder when missing); returns its identifier.
    func createAlbum(title: String, inFolder folder: String?) async throws -> String
    /// Of `identifiers`, those already in the album.
    func members(ofAlbum albumID: String, among identifiers: [String]) async -> Set<String>
    /// Adds what can go in an album; returns the identifiers really added (items from shared albums or
    /// no longer in the library are left out and not counted).
    func add(_ identifiers: [String], toAlbum albumID: String) async throws -> [String]
    /// Takes photos out of an album (Undo). The photos stay in the library.
    func remove(_ identifiers: [String], fromAlbum albumID: String) async throws
    /// Removes the album only when it holds no item at all (the photos are never touched). Returns whether
    /// it was removed.
    func removeAlbumIfEmpty(_ albumID: String) async throws -> Bool
}

struct LTAlbumAddResult: Equatable, Sendable {
    var albumTitle: String
    var albumID: String?
    /// The album did not exist before.
    var createdAlbum = false
    /// The photos this run put in the album (not those that were there already): what Undo takes out.
    var addedIDs: [String] = []
    var alreadyThere = 0
    /// Items Photos would not put in an album (from a shared album, or no longer in the library).
    var notAdded = 0

    var added: Int { addedIDs.count }

    /// "Added 46 photos to the album “Similar Photos to Review”."
    var line: String {
        var text = "Added \(LTFormat.photos(added)) to the album \u{201C}\(albumTitle)\u{201D}."
        if alreadyThere > 0 { text += " \(LTFormat.count(alreadyThere)) were in it already." }
        return text
    }
}

enum LTAlbumAdder {
    /// Adds the items that are not yet in the album, in chunks. Re-running adds nothing twice. The album
    /// is created only when there is something to add. `soFar` gets what this run has changed after the
    /// album is found or made and after every chunk, so a stop part-way (Pause, an error) can still be
    /// undone.
    static func add(_ identifiers: [String], toAlbumTitled title: String, inFolder folder: String? = nil,
                    writer: LTAlbumWriting, chunkSize: Int = 400,
                    isCancelled: () -> Bool = { false },
                    progress: (Int, Int) -> Void = { _, _ in },
                    soFar: (LTAlbumAddResult) -> Void = { _ in }) async throws -> LTAlbumAddResult {
        var seen: Set<String> = []
        let unique = identifiers.filter { seen.insert($0).inserted }
        var result = LTAlbumAddResult(albumTitle: title)
        guard !unique.isEmpty else { return result }
        let albumID: String
        if let found = await writer.findAlbum(title: title, inFolder: folder) {
            albumID = found
        } else {
            albumID = try await writer.createAlbum(title: title, inFolder: folder)
            result.createdAlbum = true
        }
        result.albumID = albumID
        soFar(result)
        var start = 0
        while start < unique.count {
            if isCancelled() { throw CancellationError() }
            let chunk = Array(unique[start..<min(start + max(1, chunkSize), unique.count)])
            let existing = await writer.members(ofAlbum: albumID, among: chunk)
            let missing = chunk.filter { !existing.contains($0) }
            if !missing.isEmpty {
                let added = try await writer.add(missing, toAlbum: albumID)
                let taken = Set(added)
                result.addedIDs.append(contentsOf: missing.filter { taken.contains($0) })
                result.notAdded += missing.count - taken.intersection(missing).count
            }
            result.alreadyThere += chunk.count - missing.count
            start += chunk.count
            soFar(result)
            progress(start, unique.count)
        }
        return result
    }

    /// Undo: takes exactly the photos a run added out of its album again. An album that one of these runs
    /// created is removed too, but only when it is empty now; an album that existed before, or still
    /// holds other items, stays.
    static func undo(_ results: [LTAlbumAddResult], writer: LTAlbumWriting, chunkSize: Int = 400) async throws -> Int {
        var removed = 0
        var createdAlbums: [String] = []
        for result in results {
            if result.createdAlbum, let albumID = result.albumID, !createdAlbums.contains(albumID) {
                createdAlbums.append(albumID)
            }
            guard let albumID = result.albumID, !result.addedIDs.isEmpty else { continue }
            var start = 0
            while start < result.addedIDs.count {
                let chunk = Array(result.addedIDs[start..<min(start + max(1, chunkSize), result.addedIDs.count)])
                try await writer.remove(chunk, fromAlbum: albumID)
                removed += chunk.count
                start += chunk.count
            }
        }
        // After every run is undone, so a later run that added to the same album is out of it first.
        for albumID in createdAlbums { _ = try await writer.removeAlbumIfEmpty(albumID) }
        return removed
    }
}

// MARK: - Wording of album changes (pure)

/// Where a proposed subject album's photos would go.
struct LTSubjectDestination: Equatable, Sendable {
    var exists: Bool
    /// Photos of the proposal already in that album.
    var alreadyIn: Int
}

enum LTSubjectWording {
    /// "New album", "Adds 12 to your album “Animals”; 112 are already in it", "Not selected".
    static func destination(selected: Bool, title: String, count: Int, destination: LTSubjectDestination?) -> String {
        guard selected else { return "Not selected" }
        guard let destination, destination.exists else { return "New album" }
        let adds = max(0, count - destination.alreadyIn)
        var text = "Adds \(LTFormat.count(adds)) to your album \u{201C}\(title)\u{201D}"
        if destination.alreadyIn > 0 {
            text += destination.alreadyIn == 1 ? "; 1 is already in it" : "; \(LTFormat.count(destination.alreadyIn)) are already in it"
        }
        return text
    }

    /// "Add 450 photos to 4 albums?"
    static func confirmTitle(photos: Int, albums: Int) -> String {
        "Add \(LTFormat.photos(photos)) to \(LTUndoWording.albums(albums))?"
    }

    /// Says what changes (album membership only) and counts entries and photos separately.
    static func confirmMessage(photos: Int, entries: Int) -> String {
        let counts = entries == photos
            ? "\(LTFormat.count(entries)) album \(entries == 1 ? "entry" : "entries")"
            : "\(LTFormat.count(entries)) album entries for \(LTFormat.photos(photos))"
        return "This changes album membership only: \(counts). No photo is moved, edited or deleted. You can undo it."
    }
}

/// The message in the slot after an album change, with Undo.
enum LTUndoWording {
    /// "11 photos added to Review Album.", "450 photos added to 4 albums."
    static func message(_ results: [LTAlbumAddResult], subjects: Bool) -> String {
        let added = results.reduce(0) { $0 + $1.added }
        let already = results.reduce(0) { $0 + $1.alreadyThere }
        if subjects && results.count > 1 {
            return "\(LTFormat.photos(added)) added to \(albums(results.count))."
        }
        guard let first = results.first else { return "Nothing was added." }
        if added == 0 { return "All \(LTFormat.photos(already)) were in \(first.albumTitle) already." }
        return "\(LTFormat.photos(added)) added to \(first.albumTitle)."
    }

    static func albums(_ count: Int) -> String { count == 1 ? "1 album" : "\(LTFormat.count(count)) albums" }

    /// An add that stopped part-way (Pause or an error): "Stopped. 120 of 450 photos added to Review Album."
    static func stopped(_ results: [LTAlbumAddResult], total: Int) -> String {
        let added = results.reduce(0) { $0 + $1.added }
        let albumCount = results.filter { $0.added > 0 }.count
        let place = albumCount == 1 ? (results.first { $0.added > 0 }?.albumTitle ?? albums(1)) : albums(albumCount)
        return "Stopped. \(LTFormat.count(added)) of \(LTFormat.photos(total)) added to \(place)."
    }
}

/// What an album add has changed so far, across albums, kept while the add runs off the main thread so
/// a stop part-way still offers Undo for exactly that.
final class LTAlbumAddLedger: @unchecked Sendable {
    private let lock = NSLock()
    private var finished: [LTAlbumAddResult] = []
    private var current: LTAlbumAddResult?

    /// The album being filled now has changed (its running result).
    func update(_ result: LTAlbumAddResult) {
        lock.lock(); defer { lock.unlock() }
        current = result
    }

    /// The album being filled is done.
    func finishCurrent() {
        lock.lock(); defer { lock.unlock() }
        if let current { finished.append(current) }
        current = nil
    }

    /// Every album touched so far (with the one in progress).
    var results: [LTAlbumAddResult] {
        lock.lock(); defer { lock.unlock() }
        return finished + (current.map { [$0] } ?? [])
    }
}
