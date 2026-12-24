import Foundation
import Photos

/// The owner's trip edits (names, joins, splits): one small JSON file in Application Support
/// (Trips/edits.json). Only day keys and names. A missing, unreadable or newer file reads as no edits.
/// Safe to call from any thread.
final class TripEditsStore: @unchecked Sendable {
    static let shared = TripEditsStore()

    let fileURL: URL
    private let lock = NSLock()

    init(directory: URL? = nil) {
        let folder: URL
        if let directory {
            folder = directory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            folder = support.appendingPathComponent("Trips", isDirectory: true)
        }
        fileURL = folder.appendingPathComponent("edits.json")
    }

    func load() -> TripEdits {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL),
              let edits = try? JSONDecoder().decode(TripEdits.self, from: data),
              edits.version <= TripEdits.currentVersion else { return TripEdits() }
        return edits
    }

    @discardableResult
    func save(_ edits: TripEdits) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(edits).write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

/// What the Trips screen shows: the facts per day and where they came from.
struct TripsSnapshot: Equatable, Sendable {
    var days: [TripDayFacts] = []
    /// Photos-library days were read (Full access).
    var usesPhotosLibrary = false
}

/// Reads the app's records (import history, culls, Best Photos days) and, with Full Photos access, the
/// days of the last year in Photos. Read-only, off the main thread; never loads an image.
enum TripsLoader {
    /// How far back the Photos library is read.
    static let libraryDays = 365

    static func load(now: Date = Date(), history: ImportHistoryStore = .shared, culls: CullSessionIndexStore = .shared,
                     bestDays: BestDayStore = .shared) async -> TripsSnapshot {
        await Task.detached(priority: .utility) {
            let full = PhotoAccess.hasFullLibrary()
            let calendar = Calendar.current
            let since = calendar.date(byAdding: .day, value: -libraryDays, to: calendar.startOfDay(for: now)) ?? now
            let library = full ? TripsLibraryReader.days(since: since, calendar: calendar) : [:]
            let days = TripFactsBuilder.build(history: history.entries(), culls: culls.records(),
                                              bestDays: bestDays.load().records, library: library, calendar: calendar)
            return TripsSnapshot(days: days, usesPhotosLibrary: full)
        }.value
    }
}

/// Photos-library facts for Trips. Fetches metadata only (identifiers and creation dates); call off the
/// main thread.
enum TripsLibraryReader {
    static let samplesPerDay = 4

    /// Photos and videos taken since `since`, counted per day of `calendar`, with a few photo identifiers per day.
    static func days(since: Date, calendar: Calendar) -> [BestDayKey: TripLibraryDay] {
        guard PhotoAccess.hasFullLibrary() else { return [:] }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "creationDate >= %@ AND (mediaType == %d OR mediaType == %d)",
                                        since as NSDate, PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.includeAssetSourceTypes = [.typeUserLibrary]
        let result = PHAsset.fetchAssets(with: options)
        var days: [BestDayKey: TripLibraryDay] = [:]
        result.enumerateObjects { asset, _, _ in
            guard let date = asset.creationDate else { return }
            let key = BestDayKey(date, calendar: calendar)
            var day = days[key] ?? TripLibraryDay()
            day.count += 1
            if asset.mediaType == .image, day.sample.count < samplesPerDay { day.sample.append(asset.localIdentifier) }
            days[key] = day
        }
        return days
    }

    /// The photos and videos of `days` (phone calendar), as trip album candidates: identifier and capture
    /// time on the camera's clock (the form trip albums read). Metadata only.
    static func albumCandidates(start: BestDayKey, end: BestDayKey, calendar: Calendar = .current) -> [AlbumCandidate] {
        guard PhotoAccess.hasFullLibrary() else { return [] }
        let from = start.date(calendar: calendar)
        let until = calendar.date(byAdding: .day, value: 1, to: end.date(calendar: calendar)) ?? from
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@ AND (mediaType == %d OR mediaType == %d)",
                                        from as NSDate, until as NSDate,
                                        PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.includeAssetSourceTypes = [.typeUserLibrary]
        var result: [AlbumCandidate] = []
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            let clock = asset.creationDate.map { CaptureTimeReader.cameraClock(fromLocal: $0, timeZone: calendar.timeZone) }
            result.append(AlbumCandidate(id: asset.localIdentifier, captureDate: clock, cameraName: nil))
        }
        return result
    }
}
