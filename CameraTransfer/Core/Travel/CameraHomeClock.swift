import Foundation

// "This camera's clock is always set to: <zone>". One setting per camera body (by `CameraModel`), so a
// camera reading (naive wall-clock time, see `CaptureTime`) turns into a true instant. Suggested from the
// device's own zone or from camera frames compared with iPhone photos; used only once the user confirms.

struct CameraHomeClock: Codable, Equatable, Sendable, Identifiable {
    /// `CameraModel.rawValue`.
    var cameraKey: String
    /// The zone the clock was set in (for the name shown, and for daylight saving when it follows it).
    var zoneIdentifier: String
    /// Most cameras never change for daylight saving on their own: off means the clock stays on
    /// `fixedOffsetSeconds` all year.
    var followsDaylightSaving: Bool
    /// Seconds east of UTC the clock shows when it does not follow daylight saving.
    var fixedOffsetSeconds: Int
    /// How many seconds the camera clock is fast (negative: slow). Subtracted before anything else.
    var driftSeconds: TimeInterval
    /// Only a confirmed setting is used to change anything.
    var confirmed: Bool

    var id: String { cameraKey }

    init(cameraKey: String, zoneIdentifier: String, followsDaylightSaving: Bool = false, fixedOffsetSeconds: Int,
         driftSeconds: TimeInterval = 0, confirmed: Bool = false) {
        self.cameraKey = cameraKey
        self.zoneIdentifier = zoneIdentifier
        self.followsDaylightSaving = followsDaylightSaving
        self.fixedOffsetSeconds = fixedOffsetSeconds
        self.driftSeconds = driftSeconds
        self.confirmed = confirmed
    }

    var timeZone: TimeZone? { TimeZone(identifier: zoneIdentifier) }

    /// The true instant of a camera reading.
    func instant(fromCameraClock clock: Date) -> Date {
        let corrected = clock.addingTimeInterval(-driftSeconds)
        guard followsDaylightSaving, let zone = timeZone else {
            return corrected.addingTimeInterval(-TimeInterval(fixedOffsetSeconds))
        }
        // Two steps: the offset near the reading, then the offset at the instant it gives.
        let guess = corrected.addingTimeInterval(-TimeInterval(zone.secondsFromGMT(for: corrected)))
        return corrected.addingTimeInterval(-TimeInterval(zone.secondsFromGMT(for: guess)))
    }

    /// True for a reading this clock showed twice (the hour daylight saving ends) or never (the hour it
    /// starts): `instant` would have to guess which instant it was.
    func isAmbiguous(_ clock: Date) -> Bool {
        guard followsDaylightSaving, let zone = timeZone else { return false }
        let corrected = clock.addingTimeInterval(-driftSeconds)
        let offsets = Set([-43_200.0, 0, 43_200].map { zone.secondsFromGMT(for: corrected.addingTimeInterval($0)) })
        let instants = offsets.filter { offset in
            zone.secondsFromGMT(for: corrected.addingTimeInterval(-TimeInterval(offset))) == offset
        }
        return instants.count != 1
    }

    /// The camera reading this clock shows at an instant (inverse of `instant`).
    func cameraClock(at instant: Date) -> Date {
        let offset = followsDaylightSaving ? (timeZone?.secondsFromGMT(for: instant) ?? fixedOffsetSeconds) : fixedOffsetSeconds
        return instant.addingTimeInterval(TimeInterval(offset) + driftSeconds)
    }

    /// "UTC+1" / "UTC−3:30" for the offset the clock shows (now, when it follows daylight saving).
    func offsetLabel(at date: Date = Date()) -> String {
        let offset = followsDaylightSaving ? (timeZone?.secondsFromGMT(for: date) ?? fixedOffsetSeconds) : fixedOffsetSeconds
        return CameraHomeClock.utcLabel(offset)
    }

    static func utcLabel(_ seconds: Int) -> String {
        guard seconds != 0 else { return "UTC" }
        let sign = seconds < 0 ? "\u{2212}" : "+"
        let minutes = abs(seconds) / 60
        return minutes % 60 == 0 ? "UTC\(sign)\(minutes / 60)" : String(format: "UTC%@%d:%02d", sign, minutes / 60, minutes % 60)
    }

    /// A setting for a zone as it is now (offset fixed at today's).
    static func make(cameraKey: String, zone: TimeZone, at date: Date = Date(), confirmed: Bool = false) -> CameraHomeClock {
        CameraHomeClock(cameraKey: cameraKey, zoneIdentifier: zone.identifier, followsDaylightSaving: false,
                        fixedOffsetSeconds: zone.secondsFromGMT(for: date), confirmed: confirmed)
    }
}

/// What the camera frames and iPhone photos suggest about a camera's clock.
struct CameraClockSuggestion: Equatable, Sendable {
    /// Seconds east of UTC the camera clock shows.
    var offsetSeconds: Int
    /// The camera is fast by this much (beyond the offset), within ±7.5 min.
    var driftSeconds: TimeInterval
    /// Camera frames that had an iPhone photo within minutes at this offset.
    var support: Int
}

enum CameraClockSuggester {
    /// Tries every whole and quarter hour from −14 h to +14 h: for each, how many camera frames have an
    /// iPhone photo within `tolerance` of the instant they would then be. The best offset needs at least
    /// 3 frames and half again as many as any other offset more than 30 min away.
    static func suggest(cameraClocks: [Date], phoneInstants: [Date], tolerance: TimeInterval = 5 * 60) -> CameraClockSuggestion? {
        let phone = phoneInstants.sorted()
        guard !phone.isEmpty, !cameraClocks.isEmpty else { return nil }
        let sample = stride(from: 0, to: cameraClocks.count, by: max(1, cameraClocks.count / 300)).map { cameraClocks[$0] }
        var scores: [(offset: Int, hits: Int)] = []
        for step in -56...56 {
            let offset = step * 900
            var hits = 0
            for clock in sample where nearestGap(clock.addingTimeInterval(-TimeInterval(offset)), in: phone) <= tolerance { hits += 1 }
            if hits > 0 { scores.append((offset, hits)) }
        }
        guard let best = scores.max(by: { $0.hits < $1.hits }), best.hits >= 3 else { return nil }
        let rival = scores.filter { abs($0.offset - best.offset) > 1800 }.map(\.hits).max() ?? 0
        guard Double(best.hits) >= Double(rival) * 1.5 else { return nil }
        // Drift: median of the remaining difference for the frames that matched.
        var residuals: [TimeInterval] = []
        for clock in sample {
            let instant = clock.addingTimeInterval(-TimeInterval(best.offset))
            if let near = nearest(instant, in: phone), abs(near.timeIntervalSince(instant)) <= tolerance {
                residuals.append(instant.timeIntervalSince(near))
            }
        }
        residuals.sort()
        let drift = residuals.isEmpty ? 0 : residuals[residuals.count / 2]
        return CameraClockSuggestion(offsetSeconds: best.offset, driftSeconds: abs(drift) < 60 ? 0 : drift.rounded(), support: best.hits)
    }

    /// A zone for a suggested offset: the device's own zone when it shows that offset at `date`, else a
    /// fixed-offset zone.
    static func zone(forOffset offset: Int, device: TimeZone = .current, at date: Date) -> TimeZone {
        if device.secondsFromGMT(for: date) == offset { return device }
        return TimeZone(secondsFromGMT: offset) ?? device
    }

    private static func nearest(_ t: Date, in sorted: [Date]) -> Date? {
        var low = 0, high = sorted.count
        while low < high {
            let mid = (low + high) / 2
            if sorted[mid] < t { low = mid + 1 } else { high = mid }
        }
        return [low - 1, low].filter { $0 >= 0 && $0 < sorted.count }.map { sorted[$0] }
            .min { abs($0.timeIntervalSince(t)) < abs($1.timeIntervalSince(t)) }
    }

    private static func nearestGap(_ t: Date, in sorted: [Date]) -> TimeInterval {
        nearest(t, in: sorted).map { abs($0.timeIntervalSince(t)) } ?? .infinity
    }
}

/// Settings for camera clocks and the travel step, in UserDefaults.
enum TravelSettings {
    static let clocksKey = "travel.cameraClocks"
    static let autoStepKey = "travel.autoStep"
    static let addLocationsKey = "travel.addLocations"
    static let useAlbumKey = "travel.useApproximateAlbum"
    static let albumTitle = "Approximate Locations"

    static func clocks(_ defaults: UserDefaults = .standard) -> [String: CameraHomeClock] {
        guard let data = defaults.data(forKey: clocksKey),
              let list = try? JSONDecoder().decode([CameraHomeClock].self, from: data) else { return [:] }
        return Dictionary(list.map { ($0.cameraKey, $0) }, uniquingKeysWith: { _, last in last })
    }

    static func save(_ clock: CameraHomeClock, _ defaults: UserDefaults = .standard) {
        var all = clocks(defaults)
        all[clock.cameraKey] = clock
        saveAll(all, defaults)
    }

    static func remove(cameraKey: String, _ defaults: UserDefaults = .standard) {
        var all = clocks(defaults)
        all[cameraKey] = nil
        saveAll(all, defaults)
    }

    private static func saveAll(_ all: [String: CameraHomeClock], _ defaults: UserDefaults) {
        let list = all.values.sorted { $0.cameraKey < $1.cameraKey }
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: clocksKey) }
    }

    static func confirmedClocks(_ defaults: UserDefaults = .standard) -> [String: CameraHomeClock] {
        clocks(defaults).filter { $0.value.confirmed }
    }

    /// The import step is on by default once any camera clock is confirmed.
    static func autoStepOn(_ defaults: UserDefaults = .standard) -> Bool {
        guard !confirmedClocks(defaults).isEmpty else { return false }
        return defaults.object(forKey: autoStepKey) as? Bool ?? true
    }

    static func addLocations(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: addLocationsKey) as? Bool ?? true
    }

    static func useAlbum(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: useAlbumKey) as? Bool ?? true
    }
}
