import Foundation

// Automatic album naming: per trip (shots separated by less than a gap belong together), per day,
// optionally split per camera. Produces names and membership only; an `AlbumApplier` does the writing.

/// A photo to sort into albums.
struct AlbumCandidate: Identifiable, Hashable, Sendable {
    var id: String
    /// Naive camera-clock capture time (see `CaptureTime`); nil = unknown.
    var captureDate: Date?
    /// Display name of the camera ("OM-3"); nil = unknown.
    var cameraName: String?

    init(id: String, captureDate: Date?, cameraName: String?) {
        self.id = id
        self.captureDate = captureDate
        self.cameraName = cameraName
    }

    init(_ item: ImportItem) {
        let camera = CameraModel.fromEXIF(make: nil, model: item.cameraModelName)
        self.init(id: item.id, captureDate: item.captureDate, cameraName: camera?.shortName ?? item.cameraModelName)
    }
}

enum AlbumGrouping: Equatable, Sendable {
    /// Consecutive shots less than `gap` apart are one trip.
    case trip(gap: TimeInterval)
    /// One album per calendar day of the capture time.
    case day
    /// One album per camera (no date split).
    case camera
}

struct AlbumRule: Equatable, Sendable {
    var grouping: AlbumGrouping
    /// With `.trip` or `.day`: one album per camera within each trip/day.
    var splitByCamera = false
    /// Put before every name, e.g. "Trip" -> "Trip 2026-05-01 to 2026-05-03". Empty for none.
    var prefix = ""
    /// Album name for shots without a capture time; nil leaves them out.
    var undatedAlbumName: String? = "Undated"

    init(grouping: AlbumGrouping, splitByCamera: Bool = false, prefix: String = "", undatedAlbumName: String? = "Undated") {
        self.grouping = grouping
        self.splitByCamera = splitByCamera
        self.prefix = prefix
        self.undatedAlbumName = undatedAlbumName
    }

    static let defaultTripGap: TimeInterval = 12 * 3600
}

struct AlbumPlan: Equatable, Sendable {
    var name: String
    var memberIDs: [String]
    var start: Date?
    var end: Date?
    var cameraName: String?
}

/// Where planned albums are written (Photos albums, folders...). Not implemented here.
protocol AlbumApplier {
    /// `assetIDs` maps candidate ids to the identifiers the applier understands.
    func apply(_ plans: [AlbumPlan], assetIDs: [String: String]) async throws
}

enum AlbumPlanner {
    static let unknownCamera = "Other camera"

    static func plan(_ candidates: [AlbumCandidate], rule: AlbumRule) -> [AlbumPlan] {
        let dated = candidates.filter { $0.captureDate != nil }
            .sorted { ($0.captureDate!, $0.id) < ($1.captureDate!, $1.id) }
        let undated = candidates.filter { $0.captureDate == nil }

        var plans: [AlbumPlan] = []
        switch rule.grouping {
        case .camera:
            plans = byCamera(candidates.sorted { ($0.captureDate ?? .distantPast, $0.id) < ($1.captureDate ?? .distantPast, $1.id) })
                .map { name, members in
                    let dates = members.compactMap(\.captureDate)
                    return AlbumPlan(name: join(rule.prefix, name), memberIDs: members.map(\.id),
                                     start: dates.min(), end: dates.max(), cameraName: name)
                }
            return unique(plans)
        case .day:
            var groups: [[AlbumCandidate]] = []
            for candidate in dated {
                if let last = groups.last?.last, RawPairing.utcCalendar.isDate(last.captureDate!, inSameDayAs: candidate.captureDate!) {
                    groups[groups.count - 1].append(candidate)
                } else {
                    groups.append([candidate])
                }
            }
            plans = expand(groups, rule: rule)
        case .trip(let gap):
            var groups: [[AlbumCandidate]] = []
            for candidate in dated {
                if let last = groups.last?.last, candidate.captureDate!.timeIntervalSince(last.captureDate!) < max(gap, 0) {
                    groups[groups.count - 1].append(candidate)
                } else {
                    groups.append([candidate])
                }
            }
            plans = expand(groups, rule: rule)
        }
        if let undatedName = rule.undatedAlbumName, !undated.isEmpty {
            plans.append(AlbumPlan(name: undatedName, memberIDs: undated.map(\.id), start: nil, end: nil, cameraName: nil))
        }
        return unique(plans)
    }

    // MARK: Helpers

    private static func expand(_ groups: [[AlbumCandidate]], rule: AlbumRule) -> [AlbumPlan] {
        var plans: [AlbumPlan] = []
        for group in groups {
            guard let start = group.first?.captureDate, let end = group.last?.captureDate else { continue }
            let range = dateRangeName(start: start, end: end)
            if rule.splitByCamera {
                for (camera, members) in byCamera(group) {
                    plans.append(AlbumPlan(name: join(rule.prefix, range + " · " + camera), memberIDs: members.map(\.id),
                                           start: members.first?.captureDate, end: members.last?.captureDate, cameraName: camera))
                }
            } else {
                plans.append(AlbumPlan(name: join(rule.prefix, range), memberIDs: group.map(\.id), start: start, end: end, cameraName: nil))
            }
        }
        return plans
    }

    /// Groups by camera name in order of first appearance.
    private static func byCamera(_ candidates: [AlbumCandidate]) -> [(String, [AlbumCandidate])] {
        var order: [String] = []
        var groups: [String: [AlbumCandidate]] = [:]
        for candidate in candidates {
            let raw = candidate.cameraName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let name = raw.isEmpty ? unknownCamera : raw
            if groups[name] == nil { order.append(name) }
            groups[name, default: []].append(candidate)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    static func dayString(_ date: Date) -> String {
        let parts = RawPairing.utcCalendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// "2026-05-01" or "2026-05-01 to 2026-05-03".
    static func dateRangeName(start: Date, end: Date) -> String {
        let first = dayString(start), last = dayString(end)
        return first == last ? first : first + " to " + last
    }

    private static func join(_ prefix: String, _ name: String) -> String {
        let trimmed = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? name : trimmed + " " + name
    }

    /// Two albums with the same name (e.g. two trips on one day) get " (2)", " (3)".
    private static func unique(_ plans: [AlbumPlan]) -> [AlbumPlan] {
        var seen: [String: Int] = [:]
        return plans.map { plan in
            var copy = plan
            let key = plan.name.uppercased()
            let count = (seen[key] ?? 0) + 1
            seen[key] = count
            if count > 1 { copy.name = plan.name + " (\(count))" }
            return copy
        }
    }
}
