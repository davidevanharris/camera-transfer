import Foundation

// Travel timeline from iPhone photos: for any instant, which UTC offset the iPhone was in and roughly
// where it was. Pure rules, tested with synthetic data. Offline: offsets come from the photos' own
// metadata (EXIF OffsetTimeOriginal, or DateTimeOriginal compared with the asset's absolute date); a
// longitude estimate is only a last resort and is always marked approximate. No place names, no maps.

/// How a phone photo's UTC offset was found.
enum TravelZoneSource: String, Codable, Sendable {
    /// EXIF OffsetTimeOriginal written by the iPhone.
    case exifOffset
    /// EXIF DateTimeOriginal (local wall time) minus the asset's absolute creation date.
    case derived
    /// Longitude / 15 degrees, rounded: a rough guess, never used to change a time on its own.
    case estimated

    var isExact: Bool { self != .estimated }
}

/// One iPhone photo as the timeline sees it. The instant is absolute (PHAsset.creationDate).
struct PhoneSample: Codable, Equatable, Sendable {
    var id: String
    var instant: Date
    var latitude: Double?
    var longitude: Double?
    /// Seconds east of UTC at `instant`; nil when not read (yet).
    var offsetSeconds: Int?
    var source: TravelZoneSource?

    init(id: String, instant: Date, latitude: Double? = nil, longitude: Double? = nil,
         offsetSeconds: Int? = nil, source: TravelZoneSource? = nil) {
        self.id = id
        self.instant = instant
        self.latitude = latitude
        self.longitude = longitude
        self.offsetSeconds = offsetSeconds
        self.source = source
    }

    /// A usable location: finite, in range, and not the 0,0 a broken GPS fix sometimes leaves.
    var hasValidLocation: Bool {
        guard let latitude, let longitude, latitude.isFinite, longitude.isFinite,
              (-90...90).contains(latitude), (-180...180).contains(longitude) else { return false }
        return !(abs(latitude) < 0.0001 && abs(longitude) < 0.0001)
    }

    var point: LocationPoint? {
        guard hasValidLocation, let latitude, let longitude else { return nil }
        return LocationPoint(date: instant, latitude: latitude, longitude: longitude)
    }
}

/// Why a time zone (or a location) could not be decided.
enum TravelUndecidedReason: String, Codable, Equatable, Sendable {
    case noPhonePhotos
    /// The iPhone photos before and after are in different time zones (a flight, a border).
    case zonesDisagree
    /// Before the first or after the last iPhone photo, too far from it.
    case outsidePhonePhotos
    /// Only a rough longitude estimate is known.
    case onlyEstimated
    /// The location would depend on the camera's unknown time zone.
    case dependsOnCameraZone
    /// The camera's clock zone is not confirmed.
    case cameraNotConfirmed
    /// The camera's clock (following daylight saving) showed this time twice, or never: the hour the
    /// clocks go back or forward. Which instant it was cannot be known.
    case clockHourRepeatedOrSkipped

    var text: String {
        switch self {
        case .noPhonePhotos: return "No iPhone photos around this time"
        case .zonesDisagree: return "iPhone photos before and after are in different time zones"
        case .outsidePhonePhotos: return "Too far from the first or last iPhone photo"
        case .onlyEstimated: return "Time zone only estimated"
        case .dependsOnCameraZone: return "The place depends on the camera\u{2019}s time zone"
        case .cameraNotConfirmed: return "Camera clock not confirmed"
        case .clockHourRepeatedOrSkipped: return "Taken in the hour the clocks changed (daylight saving)"
        }
    }
}

extension TravelUndecidedReason: Error {}

enum TravelZoneDecision: Equatable, Sendable {
    case known(offsetSeconds: Int, approximate: Bool)
    case undecided(TravelUndecidedReason)

    var offsetSeconds: Int? {
        if case .known(let offset, _) = self { return offset }
        return nil
    }
}

/// An approximate location found from iPhone photos.
struct TravelApproxLocation: Codable, Equatable, Sendable {
    enum Method: String, Codable, Sendable { case nearest, interpolated }
    var latitude: Double
    var longitude: Double
    /// Estimated radius in metres (written as the location's horizontal accuracy).
    var radiusMetres: Double
    var method: Method
    /// Time to the nearest iPhone photo used.
    var timeGap: TimeInterval
}

enum TravelRules {
    /// A location is taken from the nearest iPhone photo only within this time.
    static let nearestWindow: TimeInterval = 30 * 60
    /// Interpolation needs iPhone photos on both sides within this time…
    static let interpolateWindow: TimeInterval = 2 * 3600
    /// …and no farther apart than this.
    static let interpolateMaxDistance: Double = 5_000
    /// Before the first / after the last iPhone photo, its zone is used only this close to it.
    static let edgeWindow: TimeInterval = 6 * 3600
    /// When the photos before and after disagree, the nearer one's zone is used only this close.
    static let disagreeWindow: TimeInterval = 30 * 60
    /// Unknown cameras: alternative clock zones that still match must land this close to agree.
    static let zoneIndependentDistance: Double = 5_000

    /// Radius for a nearest match: grows with the time gap.
    static func nearestRadius(gap: TimeInterval) -> Double { 200 + 50 * gap / 60 }
}

struct TravelTimeline: Sendable {
    /// All samples, oldest first.
    let samples: [PhoneSample]
    private let exactZoned: [PhoneSample]
    private let estimatedZoned: [PhoneSample]
    private let located: [PhoneSample]

    init(samples: [PhoneSample]) {
        let sorted = samples.sorted { $0.instant < $1.instant }
        self.samples = sorted
        exactZoned = sorted.filter { $0.offsetSeconds != nil && ($0.source?.isExact ?? false) }
        estimatedZoned = sorted.filter { $0.offsetSeconds != nil && $0.source == .estimated }
        located = sorted.filter(\.hasValidLocation)
    }

    var isEmpty: Bool { samples.isEmpty }
    var start: Date? { samples.first?.instant }
    var end: Date? { samples.last?.instant }

    // MARK: Zone

    /// The UTC offset the iPhone was in at `instant`. Exact offsets first; a longitude estimate only when
    /// no exact one decides, and then marked approximate.
    func zone(at instant: Date) -> TravelZoneDecision {
        let exact = Self.decide(instant, in: exactZoned)
        if case .known = exact { return exact }
        if case .known(let offset, _) = Self.decide(instant, in: estimatedZoned) {
            return .known(offsetSeconds: offset, approximate: true)
        }
        return exact
    }

    private static func decide(_ t: Date, in list: [PhoneSample]) -> TravelZoneDecision {
        guard !list.isEmpty else { return .undecided(.noPhonePhotos) }
        let index = firstIndex(atOrAfter: t, in: list)
        let after = index < list.count ? list[index] : nil
        let before = index > 0 ? list[index - 1] : nil
        if let after, after.instant == t, let offset = after.offsetSeconds { return .known(offsetSeconds: offset, approximate: false) }
        switch (before, after) {
        case let (b?, a?):
            guard let bo = b.offsetSeconds, let ao = a.offsetSeconds else { return .undecided(.noPhonePhotos) }
            if bo == ao { return .known(offsetSeconds: bo, approximate: false) }
            let gapBefore = t.timeIntervalSince(b.instant), gapAfter = a.instant.timeIntervalSince(t)
            if gapBefore <= disagreeWindowFor(gapBefore, gapAfter) { return .known(offsetSeconds: bo, approximate: false) }
            if gapAfter <= disagreeWindowFor(gapAfter, gapBefore) { return .known(offsetSeconds: ao, approximate: false) }
            return .undecided(.zonesDisagree)
        case let (b?, nil):
            guard let bo = b.offsetSeconds else { return .undecided(.noPhonePhotos) }
            return t.timeIntervalSince(b.instant) <= TravelRules.edgeWindow ? .known(offsetSeconds: bo, approximate: false)
                : .undecided(.outsidePhonePhotos)
        case let (nil, a?):
            guard let ao = a.offsetSeconds else { return .undecided(.noPhonePhotos) }
            return a.instant.timeIntervalSince(t) <= TravelRules.edgeWindow ? .known(offsetSeconds: ao, approximate: false)
                : .undecided(.outsidePhonePhotos)
        case (nil, nil):
            return .undecided(.noPhonePhotos)
        }
    }

    /// The nearer side wins only when it is within the window and clearly nearer than the other side.
    private static func disagreeWindowFor(_ near: TimeInterval, _ far: TimeInterval) -> TimeInterval {
        near < far ? TravelRules.disagreeWindow : -1
    }

    // MARK: Location

    /// An approximate location at `instant`: interpolated between iPhone photos on both sides (within 2 h,
    /// under 5 km apart), else the nearest iPhone photo within 30 min, else nil.
    func location(at instant: Date) -> TravelApproxLocation? {
        guard !located.isEmpty else { return nil }
        let index = Self.firstIndex(atOrAfter: instant, in: located)
        let after = index < located.count ? located[index].point : nil
        let before = index > 0 ? located[index - 1].point : nil
        let gapBefore = before.map { instant.timeIntervalSince($0.date) }
        let gapAfter = after.map { $0.date.timeIntervalSince(instant) }

        if let after, gapAfter == 0 {
            return TravelApproxLocation(latitude: after.latitude, longitude: after.longitude,
                                        radiusMetres: TravelRules.nearestRadius(gap: 0), method: .nearest, timeGap: 0)
        }
        if let before, let after, let gb = gapBefore, let ga = gapAfter,
           gb <= TravelRules.interpolateWindow, ga <= TravelRules.interpolateWindow {
            let distance = LocationMatcher.distance(before, after)
            if distance <= TravelRules.interpolateMaxDistance {
                let span = after.date.timeIntervalSince(before.date)
                let f = span > 0 ? gb / span : 0
                var deltaLon = after.longitude - before.longitude
                if deltaLon > 180 { deltaLon -= 360 } else if deltaLon < -180 { deltaLon += 360 }
                var longitude = before.longitude + deltaLon * f
                if longitude > 180 { longitude -= 360 } else if longitude < -180 { longitude += 360 }
                let gap = min(gb, ga)
                return TravelApproxLocation(latitude: before.latitude + (after.latitude - before.latitude) * f,
                                            longitude: longitude,
                                            radiusMetres: 200 + distance / 2 + 20 * gap / 60,
                                            method: .interpolated, timeGap: gap)
            }
        }
        var best: (LocationPoint, TimeInterval)?
        if let before, let gb = gapBefore, gb <= TravelRules.nearestWindow { best = (before, gb) }
        if let after, let ga = gapAfter, ga <= TravelRules.nearestWindow, ga < (best?.1 ?? .infinity) { best = (after, ga) }
        guard let (point, gap) = best else { return nil }
        return TravelApproxLocation(latitude: point.latitude, longitude: point.longitude,
                                    radiusMetres: TravelRules.nearestRadius(gap: gap), method: .nearest, timeGap: gap)
    }

    /// For a photo whose clock zone is unknown: its location only when every plausible clock zone (whole
    /// and half hours, ±14 h) that finds iPhone photos at all lands within 5 km of the same place.
    func zoneIndependentLocation(atClockDate date: Date) -> Result<TravelApproxLocation?, TravelUndecidedReason> {
        let direct = location(at: date)
        var found: [TravelApproxLocation] = []
        for step in -28...28 where step != 0 {
            if let other = location(at: date.addingTimeInterval(TimeInterval(step) * 1800)) { found.append(other) }
        }
        guard let direct else { return found.isEmpty ? .success(nil) : .failure(.dependsOnCameraZone) }
        let centre = LocationPoint(date: date, latitude: direct.latitude, longitude: direct.longitude)
        var spread = 0.0
        for other in found {
            let d = LocationMatcher.distance(centre, LocationPoint(date: date, latitude: other.latitude, longitude: other.longitude))
            if d > TravelRules.zoneIndependentDistance { return .failure(.dependsOnCameraZone) }
            spread = max(spread, d)
        }
        var result = direct
        result.radiusMetres = max(direct.radiusMetres, spread)
        return .success(result)
    }

    // MARK: Helpers

    private static func firstIndex(atOrAfter t: Date, in list: [PhoneSample]) -> Int {
        var low = 0, high = list.count
        while low < high {
            let mid = (low + high) / 2
            if list[mid].instant < t { low = mid + 1 } else { high = mid }
        }
        return low
    }
}

// MARK: - Which phone photos to read

/// Reading a photo's metadata costs a local file read, so only some are read: one every few hours or
/// after a long move, then more between two read photos whose offsets differ (halving the gap) until
/// the change is pinned between neighbours. Photos that cannot be read (not on this device) are skipped.
enum TravelZoneSampling {
    static let minimumGap: TimeInterval = 3 * 3600
    static let minimumDistance: Double = 50_000

    /// Fills `offsetSeconds` / `source` of the samples it reads. `read` returns nil when the photo's
    /// metadata is not on this device. Returns how many reads were attempted.
    @discardableResult
    static func resolve(_ samples: inout [PhoneSample], read: (PhoneSample) -> (offset: Int, source: TravelZoneSource)?) -> Int {
        samples.sort { $0.instant < $1.instant }
        var tried = Set<Int>()
        var reads = 0
        func attempt(_ index: Int) {
            guard !tried.contains(index) else { return }
            tried.insert(index)
            if samples[index].offsetSeconds != nil, samples[index].source?.isExact == true { return }
            reads += 1
            if let result = read(samples[index]) {
                samples[index].offsetSeconds = result.offset
                samples[index].source = result.source
            }
        }
        // Coarse pass.
        var lastRead: PhoneSample?
        for index in samples.indices {
            let sample = samples[index]
            if let last = lastRead {
                let farInTime = sample.instant.timeIntervalSince(last.instant) >= minimumGap
                var farAway = false
                if let a = last.point, let b = sample.point { farAway = LocationMatcher.distance(a, b) >= minimumDistance }
                guard farInTime || farAway || index == samples.count - 1 else { continue }
            }
            attempt(index)
            if samples[index].offsetSeconds != nil { lastRead = samples[index] }
        }
        // Refine between read neighbours that disagree.
        var changed = true
        while changed {
            changed = false
            let known = samples.indices.filter { samples[$0].offsetSeconds != nil && samples[$0].source?.isExact == true }
            for (i, j) in zip(known, known.dropFirst()) where samples[i].offsetSeconds != samples[j].offsetSeconds {
                let open = (i + 1..<j).filter { !tried.contains($0) }
                guard !open.isEmpty else { continue }
                attempt(open[open.count / 2])
                changed = true
            }
        }
        // Last resort: longitude estimate for located photos that could not be read at all.
        for index in samples.indices where samples[index].offsetSeconds == nil {
            if tried.contains(index), let longitude = samples[index].longitude, samples[index].hasValidLocation {
                samples[index].offsetSeconds = estimatedOffset(longitude: longitude)
                samples[index].source = .estimated
            }
        }
        return reads
    }

    /// Longitude / 15°, rounded to whole hours: a rough guess (time zones follow borders, not meridians).
    static func estimatedOffset(longitude: Double) -> Int {
        Int((longitude / 15).rounded()) * 3600
    }

    /// The offset from EXIF: OffsetTimeOriginal text ("+05:30") when present, else DateTimeOriginal (naive)
    /// minus the absolute instant, rounded to 15 min and within ±14 h.
    static func offset(offsetText: String?, dateTimeOriginal: Date?, instant: Date) -> (offset: Int, source: TravelZoneSource)? {
        if let offsetText, let seconds = parseOffset(offsetText) { return (seconds, .exifOffset) }
        guard let local = dateTimeOriginal else { return nil }
        let raw = local.timeIntervalSince(instant)
        let quarter = (raw / 900).rounded() * 900
        guard abs(raw - quarter) <= 120, abs(quarter) <= 14 * 3600 else { return nil }
        return (Int(quarter), .derived)
    }

    /// "+05:30" / "-03:00" / "Z" → seconds east of UTC.
    static func parseOffset(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        if trimmed == "Z" { return 0 }
        guard trimmed.count == 6, let sign = trimmed.first, sign == "+" || sign == "-" else { return nil }
        let parts = trimmed.dropFirst().split(separator: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]), h <= 14, m < 60 else { return nil }
        let seconds = h * 3600 + m * 60
        return sign == "-" ? -seconds : seconds
    }
}
