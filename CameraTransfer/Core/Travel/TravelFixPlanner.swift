import Foundation

// Fix Times and Add Locations from iPhone Photos: what would change, decided before anything is written.
// Pure rules, tested with synthetic data.
// - Time: only photos from a camera whose clock zone is confirmed. The camera reading (naive) is turned
//   into the true instant with that setting; the photo's date in Photos is set to that instant when it
//   differs. Computed from the camera reading, never from the current date, so running twice changes
//   nothing. The local time there (the iPhone's zone at that instant) is shown; when it cannot be decided
//   the photo is listed under "Could not decide" (its instant is still right).
// - Location: only photos without one. Known cameras use the instant above; iPhone photos their own
//   date; other cameras only when the place does not depend on their unknown clock zone.

struct TravelItem: Equatable, Sendable {
    var id: String
    /// `CameraModel.rawValue` when the photo came from one of the app's cameras (from its import record).
    var cameraKey: String?
    /// The camera's clock reading (naive, see `CaptureTime`), when known exactly.
    var cameraClock: Date?
    /// Taken with the iPhone: its date in Photos is the true instant.
    var isPhone: Bool
    /// The date Photos holds now.
    var currentDate: Date?
    var hasLocation: Bool
    var isVideo: Bool

    init(id: String, cameraKey: String? = nil, cameraClock: Date? = nil, isPhone: Bool = false, currentDate: Date?,
         hasLocation: Bool, isVideo: Bool = false) {
        self.id = id
        self.cameraKey = cameraKey
        self.cameraClock = cameraClock
        self.isPhone = isPhone
        self.currentDate = currentDate
        self.hasLocation = hasLocation
        self.isVideo = isVideo
    }
}

struct TravelOptions: Equatable, Sendable {
    var fixTimes = true
    var addLocations = true
}

struct TravelChange: Equatable, Sendable, Identifiable {
    var id: String
    var cameraKey: String?
    var previousDate: Date?
    /// New date (true instant) for Photos; nil: the date stays.
    var newDate: Date?
    /// The iPhone's offset at the true instant (for the local time shown), when known.
    var localOffsetSeconds: Int?
    /// Only a longitude estimate is known for the local time.
    var localOffsetApproximate: Bool
    var location: TravelApproxLocation?

    var shift: TimeInterval? {
        guard let newDate, let previousDate else { return nil }
        return newDate.timeIntervalSince(previousDate)
    }

    /// Local wall-clock time there (naive, as `CaptureTime` stores it).
    var localClock: Date? {
        guard let localOffsetSeconds, let instant = newDate ?? previousDate else { return nil }
        return instant.addingTimeInterval(TimeInterval(localOffsetSeconds))
    }
}

struct TravelUndecided: Equatable, Sendable, Identifiable {
    var id: String
    var reason: TravelUndecidedReason
    /// True when a change for this photo is still planned (its instant is right; only the local time is unknown).
    var stillChanged: Bool
}

struct TravelPlan: Equatable, Sendable {
    var changes: [TravelChange] = []
    var undecided: [TravelUndecided] = []
    var total = 0
    /// Photos whose camera clock is not confirmed (not changed at all).
    var unconfirmedCameras: Set<String> = []
    /// Photos whose time would move although their date was changed since import, by hand in Photos or by
    /// another app (`TravelFixPlanner.dateChangedByHand`). Shown in the preview; the person may leave them out.
    var changedByHand: Set<String> = []

    var timeMoves: Int { changes.filter { $0.newDate != nil }.count }
    var locationsAdded: Int { changes.filter { $0.location != nil }.count }
    var isEmpty: Bool { changes.isEmpty }

    /// The plan with the dates of `ids` left as they are (a location is still added: it comes from the
    /// true instant, which the date does not change).
    func leavingDates(of ids: Set<String>) -> TravelPlan {
        guard !ids.isEmpty else { return self }
        var plan = self
        plan.changes = changes.compactMap { change in
            guard ids.contains(change.id), change.newDate != nil else { return change }
            var kept = change
            kept.newDate = nil
            return kept.location == nil ? nil : kept
        }
        plan.changedByHand.subtract(ids)
        return plan
    }

    /// The most common shift, rounded to the quarter hour, with its count.
    var mainShift: (seconds: TimeInterval, count: Int)? {
        var counts: [Int: Int] = [:]
        for change in changes { if let shift = change.shift { counts[Int((shift / 900).rounded()) * 900, default: 0] += 1 } }
        guard let best = counts.max(by: { $0.value == $1.value ? abs($0.key) > abs($1.key) : $0.value < $1.value }) else { return nil }
        return (TimeInterval(best.key), best.value)
    }
}

enum TravelFixPlanner {
    /// Dates within this many seconds count as the same (Photos rounds).
    static let sameDate: TimeInterval = 1

    /// Whether a camera photo's date in Photos was changed since import by something other than this app.
    /// Photos dates an imported photo as its camera reading in some time zone, so the gap between the two
    /// is whole quarter hours within ±14 h; another gap means the date was changed. A date this app wrote
    /// last (`appWritten`, from Fix Times or Adjust Capture Time) is compared with that instead. A change
    /// by whole hours made before this app ever wrote the photo cannot be told from a time zone.
    static func dateChangedByHand(current: Date, cameraClock: Date, appWritten: Date?) -> Bool {
        if let appWritten { return abs(current.timeIntervalSince(appWritten)) >= sameDate }
        let gap = abs(current.timeIntervalSince(cameraClock))
        guard gap <= 14 * 3600 + sameDate else { return true }
        let remainder = gap.truncatingRemainder(dividingBy: 900)
        return min(remainder, 900 - remainder) >= sameDate
    }

    /// `appWritten`: the date this app last wrote to each photo (a change not undone).
    static func plan(items: [TravelItem], timeline: TravelTimeline, clocks: [String: CameraHomeClock],
                     options: TravelOptions, appWritten: [String: Date] = [:]) -> TravelPlan {
        var plan = TravelPlan(total: items.count)
        for item in items {
            var change = TravelChange(id: item.id, cameraKey: item.cameraKey, previousDate: item.currentDate, newDate: nil,
                                      localOffsetSeconds: nil, localOffsetApproximate: false, location: nil)
            var reason: TravelUndecidedReason?
            var instant: Date?

            if let key = item.cameraKey {
                guard let clock = clocks[key], clock.confirmed else {
                    plan.unconfirmedCameras.insert(key)
                    plan.undecided.append(TravelUndecided(id: item.id, reason: .cameraNotConfirmed, stillChanged: false))
                    continue
                }
                if let reading = item.cameraClock, clock.isAmbiguous(reading) {
                    // Never a guessed hour: left as it is, and listed.
                    plan.undecided.append(TravelUndecided(id: item.id, reason: .clockHourRepeatedOrSkipped, stillChanged: false))
                    continue
                }
                if let reading = item.cameraClock {
                    let trueInstant = clock.instant(fromCameraClock: reading)
                    instant = trueInstant
                    if options.fixTimes, let current = item.currentDate, abs(current.timeIntervalSince(trueInstant)) >= sameDate {
                        change.newDate = trueInstant
                        if dateChangedByHand(current: current, cameraClock: reading, appWritten: appWritten[item.id]) {
                            plan.changedByHand.insert(item.id)
                        }
                    }
                    switch timeline.zone(at: trueInstant) {
                    case .known(let offset, let approximate):
                        change.localOffsetSeconds = offset
                        change.localOffsetApproximate = approximate
                        if approximate, change.newDate != nil { reason = .onlyEstimated }
                    case .undecided(let why):
                        if change.newDate != nil { reason = why }
                    }
                }
                if options.addLocations, !item.hasLocation, let instant {
                    change.location = timeline.location(at: instant)
                }
            } else if item.isPhone {
                if options.addLocations, !item.hasLocation, let date = item.currentDate {
                    change.location = timeline.location(at: date)
                }
            } else if options.addLocations, !item.hasLocation, let date = item.currentDate {
                switch timeline.zoneIndependentLocation(atClockDate: date) {
                case .success(let location): change.location = location
                case .failure(let why): reason = why
                }
            }

            let changes = change.newDate != nil || change.location != nil
            if let reason { plan.undecided.append(TravelUndecided(id: item.id, reason: reason, stillChanged: changes)) }
            if changes { plan.changes.append(change) }
        }
        return plan
    }

    // MARK: Words

    static func photos(_ n: Int) -> String { n == 1 ? "1 photo" : "\(n.formatted()) photos" }

    /// "+7 h", "−5 h 30 min", "+12 min".
    static func shiftText(_ seconds: TimeInterval) -> String {
        let total = Int((seconds / 60).rounded())
        let sign = total < 0 ? "\u{2212}" : "+"
        let h = abs(total) / 60, m = abs(total) % 60
        if h == 0 { return "\(sign)\(m) min" }
        return m == 0 ? "\(sign)\(h) h" : "\(sign)\(h) h \(m) min"
    }

    /// "412 photos: 380 move +7 h to match iPhone photos; 395 get an approximate location."
    static func summary(_ plan: TravelPlan) -> String {
        guard plan.total > 0 else { return "No photos to check." }
        var parts: [String] = []
        if plan.timeMoves > 0 {
            if let main = plan.mainShift, main.count == plan.timeMoves {
                parts.append("\(plan.timeMoves.formatted()) move \(shiftText(main.seconds)) to match iPhone photos")
            } else {
                parts.append("\(plan.timeMoves.formatted()) get a corrected time")
            }
        }
        if plan.locationsAdded > 0 { parts.append("\(plan.locationsAdded.formatted()) get an approximate location") }
        if parts.isEmpty { return "\(photos(plan.total)): nothing to change." }
        return "\(photos(plan.total)): " + parts.joined(separator: "; ") + "."
    }

    static func buttonLabel(_ plan: TravelPlan) -> String {
        let n = plan.changes.count
        return n == 0 ? "Nothing to Change" : (n == 1 ? "Change 1 Photo" : "Change \(n.formatted()) Photos")
    }

    static func undoTitle(_ plan: TravelPlan) -> String {
        "Fixed times and locations of \(photos(plan.changes.count))"
    }
}

// MARK: - Metadata fields for written files

/// EXIF fields for a file written with a fixed time and an approximate location. The app does not rewrite
/// image files today (originals are copied as they are); these are the values a writer would use:
/// DateTimeOriginal is the local wall time there with OffsetTimeOriginal, so the true instant stays right,
/// and the GPS block says the position is approximate (GPSHPositioningError in metres, and a
/// GPSProcessingMethod text).
enum TravelMetadataFields {
    static let processingMethod = "APPROXIMATE FROM PHONE PHOTOS"

    static func exif(localClock: Date, offsetSeconds: Int) -> [String: String] {
        ["DateTimeOriginal": ClockAlignment.exifString(localClock),
         "OffsetTimeOriginal": ClockAlignment.offsetText(offsetSeconds)]
    }

    static func gps(_ location: TravelApproxLocation) -> [String: Any] {
        ["Latitude": abs(location.latitude), "LatitudeRef": location.latitude >= 0 ? "N" : "S",
         "Longitude": abs(location.longitude), "LongitudeRef": location.longitude >= 0 ? "E" : "W",
         "HPositioningError": location.radiusMetres.rounded(),
         "ProcessingMethod": processingMethod]
    }
}
