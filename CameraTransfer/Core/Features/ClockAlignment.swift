import Foundation

// Clock alignment across cameras. Camera clocks are naive wall-clock readings without a time zone
// (stored as if UTC, see `CaptureTime`). A correction adds an offset to a camera's readings so all
// cameras agree, and can attach the time zone the corrected times are in. Nothing is written here;
// a `CaptureTimeApplier` does that once the user accepts the corrections.

/// Correction for one camera.
struct CameraClockCorrection: Codable, Equatable, Sendable {
    /// Key of the camera (e.g. `CameraModel.rawValue`, or the EXIF model for other cameras).
    var cameraKey: String
    /// Seconds to add to the camera's clock reading to get the corrected local wall-clock time.
    var offset: TimeInterval
    /// Time zone of the corrected times, seconds east of UTC (EXIF OffsetTimeOriginal); nil = unknown.
    var timeZoneSeconds: Int?

    init(cameraKey: String, offset: TimeInterval, timeZoneSeconds: Int? = nil) {
        self.cameraKey = cameraKey
        self.offset = offset
        self.timeZoneSeconds = timeZoneSeconds
    }
}

/// A pair of photos taken at the same moment: one by the camera being corrected, one by the reference.
struct ClockReferencePair: Equatable, Sendable {
    /// The camera's naive clock reading.
    var cameraClock: Date
    /// The reference's naive local wall-clock reading (another camera, or the phone's local time).
    var referenceClock: Date

    init(cameraClock: Date, referenceClock: Date) {
        self.cameraClock = cameraClock
        self.referenceClock = referenceClock
    }

    /// Reference given as a real instant (e.g. a phone photo's creation date) plus the time zone that
    /// was in effect, which turns it into a local wall-clock reading.
    init(cameraClock: Date, referenceInstant: Date, timeZone: TimeZone) {
        self.init(cameraClock: cameraClock,
                  referenceClock: referenceInstant.addingTimeInterval(TimeInterval(timeZone.secondsFromGMT(for: referenceInstant))))
    }

    var offset: TimeInterval { referenceClock.timeIntervalSince(cameraClock) }
}

/// What a set of reference pairs says about a camera's clock.
struct ClockOffsetEstimate: Equatable, Sendable {
    /// Mean offset (reference minus camera).
    var offset: TimeInterval
    /// Largest minus smallest pair offset: how much the pairs disagree (drift or a bad pair).
    var spread: TimeInterval
    var pairCount: Int
    /// When the offset is close to a whole number of hours (within `tolerance`), the camera is
    /// probably set to another time zone: the hours, and what is left over.
    var wholeHours: Int?
    var residual: TimeInterval?
}

/// One photo's corrected time.
struct CaptureTimeCorrection: Equatable, Sendable {
    var itemID: String
    var cameraKey: String
    var original: Date
    /// Corrected naive local wall-clock time.
    var corrected: Date
    /// Real UTC instant, when the correction has a time zone.
    var correctedInstant: Date?
    /// "+02:00" style text for EXIF OffsetTime*, when known.
    var offsetTimeText: String?

    var delta: TimeInterval { corrected.timeIntervalSince(original) }

    /// "yyyy:MM:dd HH:mm:ss" for EXIF DateTimeOriginal.
    var exifDateTime: String { ClockAlignment.exifString(corrected) }
}

/// Writes accepted corrections (to Photos creation dates, sidecars or files). Not implemented here.
protocol CaptureTimeApplier {
    func apply(_ corrections: [CaptureTimeCorrection]) async throws -> [String: Error?]
}

enum ClockAlignment {
    /// Combines pairs. Nil without pairs.
    static func estimate(_ pairs: [ClockReferencePair], wholeHourTolerance: TimeInterval = 120) -> ClockOffsetEstimate? {
        guard !pairs.isEmpty else { return nil }
        let offsets = pairs.map(\.offset)
        let mean = offsets.reduce(0, +) / Double(offsets.count)
        let spread = (offsets.max() ?? 0) - (offsets.min() ?? 0)
        let hours = (mean / 3600).rounded()
        let residual = mean - hours * 3600
        let isWholeHours = hours != 0 && abs(hours) <= 14 && abs(residual) <= wholeHourTolerance
        return ClockOffsetEstimate(offset: mean, spread: spread, pairCount: pairs.count,
                                   wholeHours: isWholeHours ? Int(hours) : nil,
                                   residual: isWholeHours ? residual : nil)
    }

    /// Corrections for items `(id, cameraKey, naive capture time)`. Items of cameras without a
    /// correction, and items whose correction changes nothing (and adds no zone), are left out.
    static func corrections(for items: [(id: String, cameraKey: String, captureDate: Date)],
                            using corrections: [CameraClockCorrection]) -> [CaptureTimeCorrection] {
        let byCamera = Dictionary(corrections.map { ($0.cameraKey, $0) }, uniquingKeysWith: { _, last in last })
        var result: [CaptureTimeCorrection] = []
        for item in items {
            guard let correction = byCamera[item.cameraKey] else { continue }
            if correction.offset == 0 && correction.timeZoneSeconds == nil { continue }
            let corrected = item.captureDate.addingTimeInterval(correction.offset)
            let instant = correction.timeZoneSeconds.map { corrected.addingTimeInterval(-TimeInterval($0)) }
            result.append(CaptureTimeCorrection(itemID: item.id, cameraKey: item.cameraKey, original: item.captureDate,
                                                corrected: corrected, correctedInstant: instant,
                                                offsetTimeText: correction.timeZoneSeconds.map(offsetText)))
        }
        return result
    }

    /// Convenience for importer items; the camera key is the app camera's raw value or the EXIF model.
    static func corrections(for items: [ImportItem], using corrections: [CameraClockCorrection]) -> [CaptureTimeCorrection] {
        let tuples = items.compactMap { item -> (id: String, cameraKey: String, captureDate: Date)? in
            guard let date = item.captureDate else { return nil }
            return (item.id, cameraKey(for: item), date)
        }
        return self.corrections(for: tuples, using: corrections)
    }

    static func cameraKey(for item: ImportItem) -> String {
        if let camera = CameraModel.fromEXIF(make: nil, model: item.cameraModelName) { return camera.rawValue }
        return item.cameraModelName ?? "unknown"
    }

    /// Seconds east of UTC -> "+02:00" / "-05:30".
    static func offsetText(_ seconds: Int) -> String {
        let sign = seconds < 0 ? "-" : "+"
        let total = abs(seconds) / 60
        return String(format: "%@%02d:%02d", sign, total / 60, total % 60)
    }

    static func exifString(_ date: Date) -> String {
        let parts = RawPairing.utcCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d:%02d:%02d %02d:%02d:%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
                      parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }

    /// "+1 h 2 min 5 s" style text for the UI.
    static func describe(_ offset: TimeInterval) -> String {
        let sign = offset < 0 ? "-" : "+"
        var rest = Int(abs(offset).rounded())
        let hours = rest / 3600; rest %= 3600
        let minutes = rest / 60; let seconds = rest % 60
        var parts: [String] = []
        if hours > 0 { parts.append("\(hours) h") }
        if minutes > 0 { parts.append("\(minutes) min") }
        if seconds > 0 || parts.isEmpty { parts.append("\(seconds) s") }
        return sign + parts.joined(separator: " ")
    }
}
