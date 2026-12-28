import Foundation

// F6 Library health check (pure): read-only findings over the index. The only action the screens offer
// is "Add to Album" for each list.

enum LTHealthCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    case onlyInApp
    case splitPairs
    case badDates
    case rawWithoutJPEG
    case videosWithoutLocation

    var id: String { rawValue }

    enum Group: String, CaseIterable, Sendable {
        case actionNeeded = "Action Needed"
        case suggestions = "Suggestions"
    }

    var group: Group {
        switch self {
        case .onlyInApp, .badDates: return .actionNeeded
        case .splitPairs, .rawWithoutJPEG, .videosWithoutLocation: return .suggestions
        }
    }

    /// Row title with its count: "9 photos with a possible date error".
    func title(_ count: Int) -> String {
        let n = LTFormat.count(count)
        switch self {
        case .onlyInApp: return count == 1 ? "1 item not yet in Photos" : "\(n) items not yet in Photos"
        case .splitPairs: return count == 1 ? "1 possible RAW pair" : "\(n) possible RAW pairs"
        case .badDates: return count == 1 ? "1 photo with a possible date error" : "\(n) photos with a possible date error"
        case .rawWithoutJPEG: return count == 1 ? "1 RAW without a JPEG" : "\(n) RAWs without a JPEG"
        case .videosWithoutLocation: return count == 1 ? "1 video without location data" : "\(n) videos without location data"
        }
    }

    /// The row's second line.
    var subtitle: String {
        switch self {
        case .onlyInApp: return "Originals are stored in this app"
        case .splitPairs: return "A RAW and a JPEG with the same name and time are separate items"
        case .badDates: return "No date, a future date or a camera's reset date"
        case .rawWithoutJPEG: return "No JPEG or HEIC in the same item"
        case .videosWithoutLocation: return "Photos taken within 30 minutes have location data"
        }
    }

    /// Short screen title (under 15 characters).
    var screenTitle: String {
        switch self {
        case .onlyInApp: return "Not in Photos"
        case .splitPairs: return "RAW Pairs"
        case .badDates: return "Date Errors"
        case .rawWithoutJPEG: return "RAW Only"
        case .videosWithoutLocation: return "No Location"
        }
    }

    var symbol: String {
        switch self {
        case .rawWithoutJPEG: return "r.square"
        case .splitPairs: return "rectangle.split.2x1"
        case .onlyInApp: return "iphone"
        case .badDates: return "calendar.badge.exclamationmark"
        case .videosWithoutLocation: return "location.slash"
        }
    }

    /// The evidence in one paragraph, built from the data.
    func explanation(_ items: [LTHealthItem]) -> String {
        let count = items.count
        switch self {
        case .onlyInApp:
            return count == 1 ? "1 item is stored in this app and no copy of it was found in Photos." : "\(LTFormat.count(count)) items are stored in this app and no copy of them was found in Photos."
        case .splitPairs:
            return count == 1 ? "1 RAW has a JPEG with the same file name, taken within 2 seconds, in a separate item. Where the camera model could be read, it matches." : "\(LTFormat.count(count)) RAWs each have a JPEG with the same file name, taken within 2 seconds, in a separate item. Where the camera model could be read, it matches."
        case .badDates:
            var reasons: [String: Int] = [:]
            for item in items { reasons[item.detail, default: 0] += 1 }
            let parts = reasons.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .map { entry -> String in
                    let phrase = LTDateProblem.allCases.first { $0.label == entry.key }?.phrase ?? entry.key.lowercased()
                    return "\(entry.value) \(phrase)"
                }
            let photos = count == 1 ? "1 photo has a date that may be wrong" : "\(LTFormat.count(count)) photos have a date that may be wrong"
            return "\(photos): \(parts.joined(separator: "; ")). Judged from the date Photos shows."
        case .rawWithoutJPEG:
            return count == 1 ? "1 RAW file has no JPEG or HEIC in the same item. iPhone ProRAW photos are left out." : "\(LTFormat.count(count)) RAW files have no JPEG or HEIC in the same item. iPhone ProRAW photos are left out."
        case .videosWithoutLocation:
            return count == 1 ? "1 video has no location data, though a photo or video taken within 30 minutes of it has." : "\(LTFormat.count(count)) videos have no location data, though a photo or video taken within 30 minutes of each has."
        }
    }

    /// What the drill-down's action changes, and what it doesn't.
    var fixInPhotos: String {
        switch self {
        case .onlyInApp:
            return "Add them to Photos from the In This App tab. Your original files stay in this app until you remove them."
        default:
            return "Add to Album changes album membership only. Your original image files and their details in Photos are not changed. You can undo it."
        }
    }

    /// Album the "Add to Album" action uses (nil: the items are not in Photos).
    var albumTitle: String? {
        switch self {
        case .rawWithoutJPEG: return "RAW Without JPEG"
        case .splitPairs: return "Possible RAW Pairs"
        case .onlyInApp: return nil
        case .badDates: return "Possible Date Errors"
        case .videosWithoutLocation: return "Videos Without Location"
        }
    }
}

/// One finding: one Photos item, or two for a split pair.
struct LTHealthItem: Identifiable, Hashable, Sendable {
    var id: String
    var assetIDs: [String]
    /// Short line under the thumbnail ("No date", "IMG_0001: RAW and JPEG").
    var detail: String
    var created: Int64?
}

enum LTDateProblem: String, CaseIterable, Hashable, Sendable {
    case missing
    case future
    case epoch
    case cameraDefault
    case beforePhotography

    /// After a count: "2 dated in the future".
    var phrase: String {
        switch self {
        case .missing: return "with no date"
        case .future: return "dated in the future"
        case .epoch: return "dated 1 January 1970, a reset clock"
        case .cameraDefault: return "on a date cameras fall back to when their clock is reset"
        case .beforePhotography: return "dated before photography existed"
        }
    }

    var label: String {
        switch self {
        case .missing: return "No date"
        case .future: return "Date in the future"
        case .epoch: return "1 January 1970 (a reset clock)"
        case .cameraDefault: return "A camera's reset date"
        case .beforePhotography: return "Date before photography existed"
        }
    }
}

enum LTHealthRules {
    /// Seconds: 1826-01-01 (the oldest surviving photograph).
    static let firstPhotograph: Int64 = -4_544_208_000
    /// Reset dates cameras fall back to (midnight UTC); a day either side covers time zones.
    static let cameraResetDays: [Int64] = [315_532_800 /* 1980-01-01 */, 946_684_800 /* 2000-01-01 */, 978_307_200 /* 2001-01-01 */]

    static func dateProblem(_ created: Int64?, now: Int64) -> LTDateProblem? {
        guard let created else { return .missing }
        if created > now + 86_400 { return .future }
        if abs(created) <= 2 * 86_400 { return .epoch }
        if cameraResetDays.contains(where: { abs(created - $0) <= 86_400 }) { return .cameraDefault }
        if created < firstPhotograph { return .beforePhotography }
        return nil
    }

    /// A RAW-only item and a separate non-RAW photo are one shot split in two: the same base name, taken
    /// within `tolerance` seconds, and the same camera when both cameras are known.
    static func isSplitPair(raw: LTAsset, other: LTAsset, rawCamera: String? = nil, otherCamera: String? = nil,
                            tolerance: Int64 = 2) -> Bool {
        guard raw.id != other.id, raw.mainIsRAW, raw.kind == .photo, other.kind == .photo, !other.mainIsRAW,
              other.rawName == nil,
              let rawBase = raw.baseName, let otherBase = other.baseName, rawBase == otherBase,
              let a = raw.created, let b = other.created, abs(a - b) <= tolerance else { return false }
        if let rawCamera = normalisedCamera(rawCamera), let otherCamera = normalisedCamera(otherCamera) {
            return rawCamera == otherCamera
        }
        return true
    }

    /// iPhone ProRAW photos are single DNG items named IMG_1234.DNG: RAW without a JPEG by design, so the
    /// check leaves them out.
    static func isLikelyPhoneProRAW(_ asset: LTAsset) -> Bool {
        guard let name = asset.rawName ?? asset.name else { return false }
        return LTFileNames.ext(name) == "DNG" && name.hasPrefix("IMG_")
    }

    static func normalisedCamera(_ camera: String?) -> String? {
        guard let camera else { return nil }
        let cleaned = camera.uppercased().filter { $0.isLetter || $0.isNumber }
        return cleaned.isEmpty ? nil : cleaned
    }

    /// Candidate split pairs among `assets` (no camera check yet). Each RAW pairs with at most one photo.
    static func splitPairCandidates(_ assets: [LTAsset], tolerance: Int64 = 2) -> [(raw: LTAsset, other: LTAsset)] {
        var raws: [String: [LTAsset]] = [:]
        var others: [String: [LTAsset]] = [:]
        for asset in assets where asset.kind == .photo {
            guard let base = asset.baseName else { continue }
            if asset.mainIsRAW {
                raws[base, default: []].append(asset)
            } else if asset.rawName == nil {
                others[base, default: []].append(asset)
            }
        }
        var result: [(raw: LTAsset, other: LTAsset)] = []
        var used: Set<String> = []
        for base in raws.keys.sorted() {
            guard let candidates = others[base] else { continue }
            for raw in raws[base] ?? [] {
                let match = candidates
                    .filter { !used.contains($0.id) && isSplitPair(raw: raw, other: $0, tolerance: tolerance) }
                    .min { abs(($0.created ?? 0) - (raw.created ?? 0)) < abs(($1.created ?? 0) - (raw.created ?? 0)) }
                if let match {
                    used.insert(match.id)
                    result.append((raw, match))
                }
            }
        }
        return result
    }

    /// Videos without a location whose neighbours (any item taken within `window` seconds before or
    /// after) have one. `sorted` must be in time order.
    static func videosMissingLocation(_ sorted: [LTAsset], window: Int64 = 1800) -> [String] {
        var result: [String] = []
        for (index, item) in sorted.enumerated() where item.kind == .video && !item.hasLocation {
            guard let created = item.created else { continue }
            var found = false
            var back = index - 1
            while back >= 0, let other = sorted[back].created, created - other <= window {
                if sorted[back].hasLocation { found = true; break }
                back -= 1
            }
            var ahead = index + 1
            while !found, ahead < sorted.count, let other = sorted[ahead].created, other - created <= window {
                if sorted[ahead].hasLocation { found = true; break }
                ahead += 1
            }
            if found { result.append(item.id) }
        }
        return result
    }
}

/// Builds the report one month of the index at a time (months in time order, "undated" anywhere).
struct LTHealthAccumulator {
    var now: Int64
    var neighbourWindow: Int64 = 1800
    private(set) var rawOnly: [LTHealthItem] = []
    private(set) var splitCandidates: [(raw: LTAsset, other: LTAsset)] = []
    private(set) var badDates: [LTHealthItem] = []
    private(set) var videosWithoutLocation: [LTHealthItem] = []
    private(set) var scanned = 0
    /// The end of the previous month: neighbours for the first videos of the next one.
    private var tail: [LTAsset] = []
    /// Unpaired RAWs and photos in the last seconds of the previous month: a shot taken at a month's
    /// last second can have its JPEG in the next month. A RAW here is listed as RAW-only only once the
    /// next month has been looked at.
    private var carryRaws: [LTAsset] = []
    private var carryOthers: [LTAsset] = []
    static let pairTolerance: Int64 = 2

    init(now: Int64) {
        self.now = now
    }

    mutating func add(month assets: [LTAsset]) {
        scanned += assets.count
        // Items from shared albums are someone else's, and hidden items stay hidden: not listed.
        let sorted = assets.filter { !$0.shared && !$0.hidden }.sorted { ($0.created ?? Int64.min, $0.id) < ($1.created ?? Int64.min, $1.id) }
        for asset in sorted {
            if let problem = LTHealthRules.dateProblem(asset.created, now: now) {
                badDates.append(LTHealthItem(id: asset.id, assetIDs: [asset.id], detail: problem.label, created: asset.created))
            }
        }
        let pairs = LTHealthRules.splitPairCandidates(carryRaws + carryOthers + sorted, tolerance: Self.pairTolerance)
        splitCandidates.append(contentsOf: pairs)
        let paired = Set(pairs.map(\.raw.id))
        let used = Set(pairs.map(\.other.id))
        let lastCreated = sorted.compactMap(\.created).max()
        func nearEnd(_ asset: LTAsset) -> Bool {
            guard let created = asset.created, let lastCreated else { return false }
            return created >= lastCreated - Self.pairTolerance
        }
        var nextRaws: [LTAsset] = []
        let thisMonth = Set(sorted.map(\.id))
        for asset in carryRaws + sorted where asset.kind == .photo && asset.mainIsRAW && !paired.contains(asset.id)
            && !LTHealthRules.isLikelyPhoneProRAW(asset) {
            if thisMonth.contains(asset.id) && nearEnd(asset) {
                nextRaws.append(asset)
            } else {
                rawOnly.append(Self.rawItem(asset))
            }
        }
        carryRaws = nextRaws
        carryOthers = sorted.filter { $0.kind == .photo && !$0.mainIsRAW && $0.rawName == nil && !used.contains($0.id) && nearEnd($0) }
        let dated = sorted.filter { $0.created != nil }
        let tailIDs = Set(tail.map(\.id))
        let missing = LTHealthRules.videosMissingLocation(tail + dated, window: neighbourWindow).filter { !tailIDs.contains($0) }
        let byID = Dictionary(dated.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in missing {
            videosWithoutLocation.append(LTHealthItem(id: id, assetIDs: [id], detail: "Nearby photos have a location",
                                                      created: byID[id]?.created))
        }
        if let last = dated.last?.created {
            tail = dated.filter { last - ($0.created ?? 0) <= neighbourWindow }
        }
    }

    /// Final lists. `cameras`: camera model per asset where it was read (pairs whose cameras are both known
    /// and differ are dropped and their RAW counted as RAW-only).
    private static func rawItem(_ asset: LTAsset) -> LTHealthItem {
        LTHealthItem(id: asset.id, assetIDs: [asset.id], detail: asset.rawName ?? asset.name ?? "RAW", created: asset.created)
    }

    func report(cameras: [String: String] = [:], onlyInApp: [LTHealthItem] = []) -> LTHealthReport {
        var split: [LTHealthItem] = []
        var raws = rawOnly + carryRaws.map(Self.rawItem)
        for pair in splitCandidates {
            if LTHealthRules.isSplitPair(raw: pair.raw, other: pair.other, rawCamera: cameras[pair.raw.id],
                                         otherCamera: cameras[pair.other.id]) {
                let confirmed = cameras[pair.raw.id] != nil && cameras[pair.other.id] != nil
                let name = pair.raw.baseName ?? "Shot"
                split.append(LTHealthItem(id: pair.raw.id + "|" + pair.other.id, assetIDs: [pair.raw.id, pair.other.id],
                                          detail: confirmed ? "\(name): same camera and moment" : "\(name): same name and moment",
                                          created: pair.raw.created))
            } else {
                raws.append(LTHealthItem(id: pair.raw.id, assetIDs: [pair.raw.id], detail: pair.raw.rawName ?? "RAW",
                                         created: pair.raw.created))
            }
        }
        var report = LTHealthReport()
        report.lists[.rawWithoutJPEG] = raws.sorted { ($0.created ?? 0) < ($1.created ?? 0) }
        report.lists[.splitPairs] = split
        report.lists[.badDates] = badDates
        report.lists[.videosWithoutLocation] = videosWithoutLocation
        report.lists[.onlyInApp] = onlyInApp
        report.scanned = scanned
        report.checkedAt = Date()
        return report
    }
}

struct LTHealthReport: Equatable, Sendable {
    var lists: [LTHealthCategory: [LTHealthItem]] = [:]
    var scanned = 0

    func items(_ category: LTHealthCategory) -> [LTHealthItem] { lists[category] ?? [] }
    func count(_ category: LTHealthCategory) -> Int { items(category).count }
    var isClean: Bool { LTHealthCategory.allCases.allSatisfy { count($0) == 0 } }
    var actionNeeded: Bool { LTHealthCategory.allCases.contains { $0.group == .actionNeeded && count($0) > 0 } }
    var checkedAt: Date?
}

/// Items marked "not a problem" in one Library Check finding. Kept per finding: the same photo can be in
/// several (a RAW-only photo from a camera whose clock was reset is in Date Errors and RAW Without JPEG),
/// and marking it in one must not hide it from the others. Entries saved before this were bare ids, and
/// only Date Errors could be marked then.
enum LTHealthDismissals {
    static func key(_ id: String, _ category: LTHealthCategory) -> String { category.rawValue + "|" + id }

    static func isDismissed(_ id: String, in category: LTHealthCategory, saved: Set<String>) -> Bool {
        saved.contains(key(id, category)) || (category == .badDates && saved.contains(id))
    }
}
