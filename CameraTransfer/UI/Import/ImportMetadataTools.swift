import Foundation
import CoreLocation

// Adjust Capture Time (spec 2.13) and Match Locations (spec 2.14): pure rules, tested. Both change
// metadata saved in Photos (capture time, location), never the original image files, and both are
// previewed before anything changes and can be undone.

// MARK: - Adjust Capture Time

enum CaptureTimeShift {
    /// A likely camera clock offset: camera photos compared with iPhone photos taken at about the
    /// same time. `pairs` are (camera time, nearest iPhone time) for photos with an iPhone photo
    /// within 14 hours. Returns the shift in whole hours that brings the camera in line, or nil
    /// when there is no clear whole-hour difference (or it is 0).
    static func detectHours(pairs: [(camera: Date, phone: Date)]) -> Int? {
        guard pairs.count >= 3 else { return nil }
        let differences = pairs.map { $0.phone.timeIntervalSince($0.camera) }.sorted()
        let median = differences[differences.count / 2]
        let hours = Int(saturating: (median / 3600).rounded())
        guard hours != 0, abs(median - Double(hours) * 3600) <= 10 * 60 else { return nil }
        // Most pairs must agree (within 15 min of the whole-hour shift).
        let agreeing = differences.filter { abs($0 - Double(hours) * 3600) <= 15 * 60 }.count
        return agreeing * 3 >= differences.count * 2 ? hours : nil
    }

    /// "+1 hour", "-2 hours 30 min", "+45 min".
    static func amount(hours: Int, minutes: Int) -> String {
        let total = hours * 60 + minutes
        let sign = total < 0 ? "-" : "+"
        let h = abs(total) / 60, m = abs(total) % 60
        var parts: [String] = []
        if h > 0 { parts.append(h == 1 ? "1 hour" : "\(h) hours") }
        if m > 0 { parts.append("\(m) min") }
        return sign + (parts.isEmpty ? "0 min" : parts.joined(separator: " "))
    }

    static func title(card: String, detectedHours: Int?) -> String {
        guard let hours = detectedHours else { return "Shift the capture time of photos from \(NameInText.quoted(card))" }
        let early = hours > 0
        let n = abs(hours)
        return "Photos from \(NameInText.quoted(card)) look \(n == 1 ? "1 hour" : "\(n) hours") \(early ? "early" : "late") compared with photos taken on this \(DeviceWords.word) at about the same time."
    }

    /// The button: "Shift 732 Photos by +1 Hour"; "Choose a Shift" at 0.
    static func buttonLabel(photos: Int, hours: Int, minutes: Int) -> String {
        guard hours * 60 + minutes != 0 else { return "Choose a Shift" }
        let amount = self.amount(hours: hours, minutes: minutes)
            .replacingOccurrences(of: "hours", with: "Hours").replacingOccurrences(of: "hour", with: "Hour")
            .replacingOccurrences(of: "min", with: "Min")
        return "Shift \(photos == 1 ? "1 Photo" : "\(photos.formatted()) Photos") by \(amount)"
    }

    static func footer(photos: Int, card: String) -> String {
        "Changes the capture time saved in Photos (metadata) for the \(ImportCountWording.photos(photos)) imported from \(NameInText.quoted(card)). Your original image files are not changed. You can undo this right after with Undo."
    }

    /// For the Undo banner: "Shifted the capture time of 732 photos by +1 hour."
    static func undoTitle(photos: Int, hours: Int, minutes: Int) -> String {
        "Shifted the capture time of \(ImportCountWording.photos(photos)) by \(amount(hours: hours, minutes: minutes))"
    }
}

// MARK: - Match Locations

struct LocationPoint: Equatable {
    var date: Date
    var latitude: Double
    var longitude: Double
}

struct LocationMatchGroup: Equatable, Identifiable {
    enum Confidence: String, Equatable {
        case high = "High", medium = "Medium", low = "Low"
    }

    var id: Int
    var start: Date
    var end: Date
    /// Camera photos of the group, each with the location it would get.
    var matches: [(photoID: String, point: LocationPoint)]
    /// iPhone photos used.
    var phonePhotos: Int
    /// Largest time difference to the iPhone photo used, in seconds.
    var maxDifference: TimeInterval
    var minDifference: TimeInterval
    /// Distance of the farthest point from the group's centre, in metres.
    var spreadMetres: Double
    var centre: LocationPoint
    var confidence: Confidence

    /// Low confidence is off until switched on.
    var includedByDefault: Bool { confidence != .low }

    static func == (lhs: LocationMatchGroup, rhs: LocationMatchGroup) -> Bool {
        lhs.id == rhs.id && lhs.matches.map { $0.photoID } == rhs.matches.map { $0.photoID } && lhs.confidence == rhs.confidence
    }

    var confidenceReason: String {
        let longest = Int(saturating: (maxDifference / 60).rounded(.up))
        return "Longest gap is \(longest) min"
    }

    var differenceText: String {
        let low = Int(saturating: (minDifference / 60).rounded(.down)), high = Int(saturating: (maxDifference / 60).rounded(.up))
        return low == high ? "\(high) min" : "\(low) to \(high) min"
    }

    var coordinatesText: String {
        LocationMatcher.coordinates(centre)
    }
}

struct LocationMatchResult: Equatable {
    var groups: [LocationMatchGroup]
    /// Photos without an iPhone photo within 30 min.
    var unmatched: Int
}

enum LocationMatcher {
    static let window: TimeInterval = 30 * 60
    static let groupGap: TimeInterval = 30 * 60

    /// Each camera photo (without a location) gets the location of the iPhone photo nearest in
    /// time, within 30 min. Photos close in time form a group with one confidence.
    static func match(photos: [(id: String, date: Date)], phone: [LocationPoint]) -> LocationMatchResult {
        // A broken fix (0,0, out of range) is never passed on to a camera photo.
        let sortedPhone = phone.filter(isUsable).sorted { $0.date < $1.date }
        var matched: [(id: String, date: Date, point: LocationPoint, diff: TimeInterval)] = []
        var unmatched = 0
        for photo in photos.sorted(by: { $0.date < $1.date }) {
            guard let nearest = nearest(to: photo.date, in: sortedPhone) else { unmatched += 1; continue }
            let diff = abs(nearest.date.timeIntervalSince(photo.date))
            if diff <= window {
                matched.append((photo.id, photo.date, nearest, diff))
            } else {
                unmatched += 1
            }
        }
        var groups: [LocationMatchGroup] = []
        var current: [(id: String, date: Date, point: LocationPoint, diff: TimeInterval)] = []
        func close() {
            guard let first = current.first, let last = current.last else { return }
            let points = current.map { $0.point }
            let centre = LocationPoint(date: first.date,
                                       latitude: points.map(\.latitude).reduce(0, +) / Double(points.count),
                                       longitude: points.map(\.longitude).reduce(0, +) / Double(points.count))
            let spread = points.map { distance($0, centre) }.max() ?? 0
            let maxDiff = current.map { $0.diff }.max() ?? 0
            let minDiff = current.map { $0.diff }.min() ?? 0
            let confidence: LocationMatchGroup.Confidence = maxDiff <= 5 * 60 && spread <= 1_000 ? .high
                : (maxDiff <= 15 * 60 ? .medium : .low)
            let phoneUsed = Set(points.map { "\($0.date.timeIntervalSince1970)|\($0.latitude)|\($0.longitude)" }).count
            groups.append(LocationMatchGroup(id: groups.count, start: first.date, end: last.date,
                                             matches: current.map { (photoID: $0.id, point: $0.point) }, phonePhotos: phoneUsed,
                                             maxDifference: maxDiff, minDifference: minDiff, spreadMetres: spread,
                                             centre: centre, confidence: confidence))
            current = []
        }
        for entry in matched {
            if let last = current.last, entry.date.timeIntervalSince(last.date) > groupGap { close() }
            current.append(entry)
        }
        close()
        return LocationMatchResult(groups: groups, unmatched: unmatched)
    }

    /// Finite, in range, and not the 0,0 a broken GPS fix sometimes leaves.
    static func isUsable(_ point: LocationPoint) -> Bool {
        guard point.latitude.isFinite, point.longitude.isFinite,
              (-90...90).contains(point.latitude), (-180...180).contains(point.longitude) else { return false }
        return !(abs(point.latitude) < 0.0001 && abs(point.longitude) < 0.0001)
    }

    /// Smallest radius written with a matched location: it is borrowed from another photo, never exact.
    static let minimumRadiusMetres: Double = 100

    /// The location written to Photos: marked approximate by its radius (the group's spread, at least
    /// 100 m), never as an exact fix.
    static func clLocation(for point: LocationPoint, in group: LocationMatchGroup) -> CLLocation {
        let radius = max(minimumRadiusMetres, group.spreadMetres.isFinite ? group.spreadMetres : 0)
        return CLLocation(coordinate: CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude), altitude: 0,
                          horizontalAccuracy: radius, verticalAccuracy: -1, timestamp: point.date)
    }

    static func nearest(to date: Date, in sorted: [LocationPoint]) -> LocationPoint? {
        guard !sorted.isEmpty else { return nil }
        var low = 0, high = sorted.count
        while low < high {
            let mid = (low + high) / 2
            if sorted[mid].date < date { low = mid + 1 } else { high = mid }
        }
        let candidates = [low - 1, low].filter { $0 >= 0 && $0 < sorted.count }.map { sorted[$0] }
        return candidates.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    /// Metres between two points (haversine).
    static func distance(_ a: LocationPoint, _ b: LocationPoint) -> Double {
        let radius = 6_371_000.0
        let dLat = (b.latitude - a.latitude) * .pi / 180, dLon = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2)
            + cos(a.latitude * .pi / 180) * cos(b.latitude * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * radius * asin(min(1, sqrt(h)))
    }

    /// "12.3456° N, 98.7654° E".
    static func coordinates(_ point: LocationPoint) -> String {
        let lat = String(format: "%.4f\u{00B0} %@", abs(point.latitude), point.latitude >= 0 ? "N" : "S")
        let lon = String(format: "%.4f\u{00B0} %@", abs(point.longitude), point.longitude >= 0 ? "E" : "W")
        return "\(lat), \(lon)"
    }

    /// "9 points within 600 m" (rounded up to 100 m; km from 1 km).
    static func spreadText(points: Int, metres: Double) -> String {
        let within: String
        if metres < 1_000 {
            within = "\(max(100, Int(saturating: (metres / 100).rounded(.up)) * 100)) m"
        } else {
            within = String(format: "%.1f km", (metres / 1_000 * 10).rounded(.up) / 10)
        }
        return "\(points) \(points == 1 ? "point" : "points") within \(within)"
    }

    static func buttonLabel(photos: Int) -> String {
        photos == 0 ? "Choose a Group" : "Add Location to \(photos == 1 ? "1 Photo" : "\(photos.formatted()) Photos")"
    }

    static func headline(matchable: Int, total: Int) -> String {
        "\(matchable.formatted()) of \(ImportCountWording.photos(total)) can get a location from photos taken with this \(DeviceWords.word) at about the same time."
    }

    static let footer = "Only photos without a location are included. Adds the location saved in Photos (metadata); your original image files are not changed. You can undo this right after with Undo."

    static func undoTitle(photos: Int) -> String {
        "Added a location to \(ImportCountWording.photos(photos))"
    }
}
