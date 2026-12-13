import Foundation

// Geotagging from a location track recorded on this device (opt-in). Pure matching: capture times are
// turned into real instants, then interpolated between the two nearest track points when both are
// close enough in time. Nothing is written; a `LocationApplier` does that.

struct LocationTrackPoint: Codable, Equatable, Sendable {
    /// Real instant (UTC).
    var timestamp: Date
    var latitude: Double
    var longitude: Double
    /// Metres (68% confidence radius); negative = invalid, as in Core Location.
    var horizontalAccuracy: Double
    var altitude: Double?

    init(timestamp: Date, latitude: Double, longitude: Double, horizontalAccuracy: Double, altitude: Double? = nil) {
        self.timestamp = timestamp
        self.latitude = latitude
        self.longitude = longitude
        self.horizontalAccuracy = horizontalAccuracy
        self.altitude = altitude
    }

    var isValid: Bool {
        horizontalAccuracy >= 0 && (-90...90).contains(latitude) && (-180...180).contains(longitude)
            && latitude.isFinite && longitude.isFinite
    }
}

/// A recorded track: valid points in time order.
struct LocationTrack: Codable, Equatable, Sendable {
    private(set) var points: [LocationTrackPoint] = []

    init(points: [LocationTrackPoint] = []) {
        for point in points { append(point) }
    }

    /// Adds a point, keeping time order; invalid points are dropped.
    mutating func append(_ point: LocationTrackPoint) {
        guard point.isValid else { return }
        if let last = points.last, last.timestamp > point.timestamp {
            let index = points.firstIndex { $0.timestamp > point.timestamp } ?? points.endIndex
            points.insert(point, at: index)
        } else {
            points.append(point)
        }
    }

    var start: Date? { points.first?.timestamp }
    var end: Date? { points.last?.timestamp }
}

struct GeotagOptions: Equatable, Sendable {
    /// A capture is matched only to track points at most this far away in time.
    var maxTimeGap: TimeInterval = 300
    /// Points less accurate than this (metres) are ignored.
    var maxAccuracy: Double = 200

    init() {}
}

/// A capture to locate.
struct GeotagCapture: Equatable, Sendable {
    var id: String
    /// Real instant of the capture.
    var instant: Date

    init(id: String, instant: Date) {
        self.id = id
        self.instant = instant
    }

    /// From a naive camera-clock time: the clock correction (see `ClockAlignment`) is added first, then
    /// the time zone the corrected clock shows turns it into an instant.
    init(id: String, cameraClock: Date, clockOffset: TimeInterval = 0, timeZone: TimeZone) {
        let local = cameraClock.addingTimeInterval(clockOffset)
        // secondsFromGMT for the instant near `local` (good except within an hour of a DST change).
        let guess = local.addingTimeInterval(-TimeInterval(timeZone.secondsFromGMT(for: local)))
        self.init(id: id, instant: local.addingTimeInterval(-TimeInterval(timeZone.secondsFromGMT(for: guess))))
    }
}

enum GeotagMethod: Equatable, Sendable {
    /// Between two points, both within the time gap.
    case interpolated
    /// Only one point is within the time gap.
    case nearest
}

struct GeotagResult: Equatable, Sendable {
    var captureID: String
    var latitude: Double
    var longitude: Double
    var altitude: Double?
    /// Estimated accuracy in metres (worst of the points used).
    var horizontalAccuracy: Double
    var method: GeotagMethod
    /// Time distance to the nearest point used.
    var timeGap: TimeInterval
}

/// Writes coordinates (Photos asset location, EXIF GPS). Not implemented here.
protocol LocationApplier {
    func apply(_ results: [GeotagResult]) async throws
}

enum GeotagMatcher {
    /// Results for captures that can be located; the others are listed in `unmatched`.
    static func match(_ captures: [GeotagCapture], track: LocationTrack,
                      options: GeotagOptions = GeotagOptions()) -> (results: [GeotagResult], unmatched: [String]) {
        let points = track.points.filter { $0.horizontalAccuracy <= options.maxAccuracy }
        var results: [GeotagResult] = []
        var unmatched: [String] = []
        for capture in captures {
            if let result = locate(capture, points: points, maxGap: options.maxTimeGap) {
                results.append(result)
            } else {
                unmatched.append(capture.id)
            }
        }
        return (results, unmatched)
    }

    private static func locate(_ capture: GeotagCapture, points: [LocationTrackPoint], maxGap: TimeInterval) -> GeotagResult? {
        guard !points.isEmpty else { return nil }
        let t = capture.instant
        // First point at or after t (binary search).
        var low = 0, high = points.count
        while low < high {
            let mid = (low + high) / 2
            if points[mid].timestamp < t { low = mid + 1 } else { high = mid }
        }
        let after = low < points.count ? points[low] : nil
        let before = low > 0 ? points[low - 1] : nil
        let beforeOK = before.map { t.timeIntervalSince($0.timestamp) <= maxGap } ?? false
        let afterOK = after.map { $0.timestamp.timeIntervalSince(t) <= maxGap } ?? false

        if let after, after.timestamp == t {
            return GeotagResult(captureID: capture.id, latitude: after.latitude, longitude: after.longitude, altitude: after.altitude,
                                horizontalAccuracy: after.horizontalAccuracy, method: .interpolated, timeGap: 0)
        }
        if let before, let after, beforeOK, afterOK {
            let span = after.timestamp.timeIntervalSince(before.timestamp)
            let f = span > 0 ? t.timeIntervalSince(before.timestamp) / span : 0
            var deltaLon = after.longitude - before.longitude
            // Across the antimeridian take the short way.
            if deltaLon > 180 { deltaLon -= 360 } else if deltaLon < -180 { deltaLon += 360 }
            var longitude = before.longitude + deltaLon * f
            if longitude > 180 { longitude -= 360 } else if longitude < -180 { longitude += 360 }
            let altitude: Double?
            if let a = before.altitude, let b = after.altitude { altitude = a + (b - a) * f } else { altitude = nil }
            return GeotagResult(captureID: capture.id,
                                latitude: before.latitude + (after.latitude - before.latitude) * f,
                                longitude: longitude, altitude: altitude,
                                horizontalAccuracy: max(before.horizontalAccuracy, after.horizontalAccuracy),
                                method: .interpolated,
                                timeGap: min(t.timeIntervalSince(before.timestamp), after.timestamp.timeIntervalSince(t)))
        }
        let nearest: LocationTrackPoint?
        if beforeOK, afterOK {
            nearest = nil  // handled above
        } else if beforeOK {
            nearest = before
        } else if afterOK {
            nearest = after
        } else {
            nearest = nil
        }
        guard let point = nearest else { return nil }
        return GeotagResult(captureID: capture.id, latitude: point.latitude, longitude: point.longitude, altitude: point.altitude,
                            horizontalAccuracy: point.horizontalAccuracy, method: .nearest,
                            timeGap: abs(point.timestamp.timeIntervalSince(t)))
    }
}

/// Saves tracks as JSON files in Application Support/Tracks (on this device only).
final class LocationTrackStore: @unchecked Sendable {
    static let enabledKey = "features.geotag.enabled"
    let directory: URL
    private let lock = NSLock()

    init(directory: URL) {
        self.directory = directory
    }

    static let shared: LocationTrackStore = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return LocationTrackStore(directory: support.appendingPathComponent("Tracks", isDirectory: true))
    }()

    /// Geotagging is opt-in; off unless the user turned it on.
    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: enabledKey) }

    func save(_ track: LocationTrack, name: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let url = directory.appendingPathComponent(FileNameCleaner.clean(name, fallback: "track") + ".json")
        try encoder.encode(track).write(to: url, options: [.atomic, .completeFileProtection])
    }

    func load(name: String) -> LocationTrack? {
        lock.lock()
        defer { lock.unlock() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let url = directory.appendingPathComponent(FileNameCleaner.clean(name, fallback: "track") + ".json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(LocationTrack.self, from: data)
    }

    func names() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }

    /// Deletes a saved track (only the user's explicit "Delete track" should call this).
    func delete(name: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try FileManager.default.removeItem(at: directory.appendingPathComponent(FileNameCleaner.clean(name, fallback: "track") + ".json"))
    }
}
