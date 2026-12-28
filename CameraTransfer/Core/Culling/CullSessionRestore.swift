import Foundation

/// What the Cull tab had open when the app was last used, so coming back (after iOS ended the app in the
/// background, or after a restart) shows the same source instead of an empty list of sources. Only the
/// kind of source, the Photos scope and the open burst are saved; no photo, path or name is.
struct CullLastSource: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case folder     // the remembered card or folder (its bookmark is kept by `CullFolderBookmark`)
        case library    // photos kept in this app
        case photos     // Apple Photos, with `photosScope`
        case closed     // the person pressed Close: nothing is reopened by itself
    }

    var kind: Kind
    var photosScope: CullPhotosScope?
    var excludeFavorites = false
    /// `CullContentID.rawValue` of the burst that was open (a burst is named by its first frame).
    var openBurst: String?
    /// `CullContentID.rawValue` of the frame of that burst that was on screen.
    var openFrame: String?
    var savedAt = Date()

    /// The record for a source the session just opened; nil for a kind that cannot be reopened.
    static func make(for source: CullSource) -> CullLastSource? {
        switch source.kind {
        case .folder: return CullLastSource(kind: .folder)
        case .library: return CullLastSource(kind: .library)
        case .photos:
            guard let photos = source as? PhotosCullSource else { return nil }
            return CullLastSource(kind: .photos, photosScope: photos.scope, excludeFavorites: photos.excludeFavorites)
        }
    }
}

/// Application Support/Culling/last-source.json.
final class CullLastSourceStore: @unchecked Sendable {
    static let shared = CullLastSourceStore()

    let fileURL: URL
    private let lock = NSLock()

    init(directory: URL? = nil) {
        let base = directory ?? CullStorage.directory
        fileURL = base.appendingPathComponent("last-source.json")
    }

    func load() -> CullLastSource? {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    func save(_ record: CullLastSource) {
        lock.lock()
        defer { lock.unlock() }
        writeLocked(record)
    }

    /// Remembers which burst is open; does nothing when no source is remembered or the person closed it.
    func updateOpenBurst(_ raw: String?) {
        lock.lock()
        defer { lock.unlock() }
        guard var record = loadLocked(), record.kind != .closed, record.openBurst != raw else { return }
        record.openBurst = raw
        // Another burst: the frame saved for the last one does not apply.
        record.openFrame = nil
        writeLocked(record)
    }

    /// Remembers which frame of the open burst is on screen; does nothing when no source is remembered or the
    /// person closed it.
    func updateOpenFrame(_ raw: String?) {
        lock.lock()
        defer { lock.unlock() }
        guard var record = loadLocked(), record.kind != .closed, record.openFrame != raw else { return }
        record.openFrame = raw
        writeLocked(record)
    }

    /// The person pressed Close: the next launch starts on the list of sources.
    func markClosed() {
        lock.lock()
        defer { lock.unlock() }
        writeLocked(CullLastSource(kind: .closed))
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func loadLocked() -> CullLastSource? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(CullLastSource.self, from: data)
    }

    private func writeLocked(_ record: CullLastSource) {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(record).write(to: fileURL, options: .atomic)
        } catch {
            // Only a convenience: the list of sources is still there.
        }
    }
}

/// Whether and what the Cull tab reopens by itself. Pure, so it is tested.
enum CullRestore {
    enum Action: Equatable {
        case none
        case openFolder
        case openLibrary
        case openPhotos(CullPhotosScope, excludeFavorites: Bool)
    }

    /// - Parameters:
    ///   - last: what was open last time (nil: nothing saved yet, e.g. the first launch after an update).
    ///   - folderReachable: the remembered folder's bookmark resolves and the folder exists now.
    ///   - photosCanRead: Photos read access is granted (full or limited).
    ///   - userAsked: the person asked for the last source ("Cull Latest"), which also reopens one that was closed.
    ///
    /// Only a source the person opened before is ever reopened, and reopening only reads: nothing is
    /// rejected, moved or deleted.
    static func decide(last: CullLastSource?, folderReachable: Bool, photosCanRead: Bool, userAsked: Bool = false) -> Action {
        guard let last else { return folderReachable ? .openFolder : .none }
        switch last.kind {
        case .folder:
            return folderReachable ? .openFolder : .none
        case .closed:
            return userAsked && folderReachable ? .openFolder : .none
        case .library:
            return .openLibrary
        case .photos:
            guard photosCanRead, let scope = last.photosScope else { return .none }
            return .openPhotos(scope, excludeFavorites: last.excludeFavorites)
        }
    }

    /// The burst to open again: the saved one while it is still shown, else the one that now holds its first frame.
    static func burstToOpen(saved: String?, shown: [(id: CullContentID, frames: [CullContentID])]) -> CullContentID? {
        guard let saved else { return nil }
        let target = CullContentID(rawValue: saved)
        return shown.first { $0.id == target }?.id ?? shown.first { $0.frames.contains(target) }?.id
    }
}

/// How the analysis progress reads once the photos are listed (docs/STATUS-LANGUAGE.md: a count, digits,
/// title case for status words). The listing phase ("Reading photos…") is in `CullProgressWording.swift`.
extension CullProgressWording {
    /// "Checking saved analysis…" until the saved results have been matched, then "2,340 of 2,400 analyzed".
    static func headline(checkingSaved: Bool, done: Int, total: Int, locale: Locale = .current) -> String {
        if checkingSaved { return "Checking saved analysis\u{2026}" }
        guard total > 0 else { return "Analyzing photos\u{2026}" }
        return "\(number(min(max(0, done), total), locale)) of \(number(total, locale)) analyzed"
    }

    /// Under the headline when the source holds more photos than the analysis covers: single photos that
    /// cannot join a burst are not analyzed, but Finish counts them ("0 of 30 analyzed" beside a Finish
    /// that counts 33). nil when every photo is analyzed.
    static func singlesLine(analyzed total: Int, allPhotos: Int, locale: Locale = .current) -> String? {
        let others = allPhotos - total
        guard total > 0, others > 0 else { return nil }
        return others == 1
            ? "1 single photo is not in a burst, so it is not analyzed."
            : "\(number(others, locale)) single photos are not in a burst, so they are not analyzed."
    }

    /// Under the headline: "2,340 of them from last time"; nil when nothing was saved.
    static func savedLine(saved: Int, total: Int, locale: Locale = .current) -> String? {
        guard saved > 0, total > 0 else { return nil }
        return "\(number(min(saved, total), locale)) of them from last time"
    }

    private static func number(_ value: Int, _ locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}
