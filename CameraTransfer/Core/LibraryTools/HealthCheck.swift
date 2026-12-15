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
        case needsYou = "Needs You"
        case worthALook = "Worth a Look"
    }

    var group: Group {
        switch self {
        case .onlyInApp, .splitPairs, .badDates: return .needsYou
        case .rawWithoutJPEG, .videosWithoutLocation: return .worthALook
        }
    }

    /// Row title with its count: "9 photos with a wrong date".
    func title(_ count: Int) -> String {
        let n = LTFormat.count(count)
        switch self {
        case .onlyInApp: return count == 1 ? "1 photo only in this app" : "\(n) photos only in this app"
        case .splitPairs: return count == 1 ? "1 RAW and JPEG split in two" : "\(n) RAW and JPEG pairs split in two"
        case .badDates: return count == 1 ? "1 photo with a wrong date" : "\(n) photos with a wrong date"
        case .rawWithoutJPEG: return count == 1 ? "1 RAW without a JPEG" : "\(n) RAWs without a JPEG"
        case .videosWithoutLocation: return count == 1 ? "1 video without a location" : "\(n) videos without a location"
        }
    }

    /// The row's second line.
    var subtitle: String {
        switch self {
        case .onlyInApp: return "Not in Photos yet"
        case .splitPairs: return "Same shot, two separate items in Photos"
        case .badDates: return "Camera clock was probably reset"
        case .rawWithoutJPEG: return "Some apps and shared albums can't show them"
        case .videosWithoutLocation: return "Photos taken just before or after have one"
        }
    }

    /// Short screen title (under 15 characters).
    var screenTitle: String {
        switch self {
        case .onlyInApp: return "Only in App"
        case .splitPairs: return "Split Pairs"
        case .badDates: return "Wrong Dates"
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

    /// One sentence built from the data.
    func explanation(_ items: [LTHealthItem]) -> String {
        let count = items.count
        switch self {
        case .onlyInApp:
            return count == 1 ? "1 photo is kept in this app but is not in your Photos library." : "\(LTFormat.count(count)) photos are kept in this app but are not in your Photos library."
        case .splitPairs:
            return count == 1 ? "1 shot has its RAW and its JPEG as two separate items: same camera, same moment, same file name." : "\(LTFormat.count(count)) shots have their RAW and their JPEG as two separate items: same camera, same moment, same file name."
        case .badDates:
            let missing = items.filter { $0.created == nil }.count
            let odd = count - missing
            var parts: [String] = []
            if odd > 0 { parts.append(odd == 1 ? "1 photo has a date in the future or a camera's reset date" : "\(LTFormat.count(odd)) photos have a date in the future or a camera's reset date") }
            if missing > 0 { parts.append(missing == 1 ? "1 has no date at all" : "\(LTFormat.count(missing)) have no date at all") }
            return parts.joined(separator: ", and ") + ". They sort in the wrong place in Photos."
        case .rawWithoutJPEG:
            return count == 1 ? "1 RAW file has no JPEG or HEIC beside it." : "\(LTFormat.count(count)) RAW files have no JPEG or HEIC beside them."
        case .videosWithoutLocation:
            return count == 1 ? "1 video has no location, though photos taken within half an hour of it do." : "\(LTFormat.count(count)) videos have no location, though photos taken within half an hour of them do."
        }
    }

    /// How to fix it in Photos (this app never edits a photo).
    var fixInPhotos: String {
        switch self {
        case .onlyInApp:
            return "Add them to Photos from the On iPhone tab. This app never edits a photo."
        case .splitPairs:
            return "Both items stay in Photos. To have one RAW+JPEG item, import the pair again from the card, then delete the two old items in Photos if you want to. This app never edits a photo."
        case .badDates:
            return "In Photos, open the album, select the photos, then choose Adjust Date & Time. This app never edits a photo."
        case .rawWithoutJPEG:
            return "Nothing is wrong with them. If you shot RAW+JPEG, the JPEG may still be on the card. This app never edits a photo."
        case .videosWithoutLocation:
            return "In Photos, open the album, select the videos, then choose Adjust Location. This app never edits a photo."
        }
    }

    /// Album the "Add to Album" action uses (nil: the items are not in Photos).
    var albumTitle: String? {
        switch self {
        case .rawWithoutJPEG: return "RAW Without JPEG"
        case .splitPairs: return "Split RAW and JPEG"
        case .onlyInApp: return nil
        case .badDates: return "Wrong Date"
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

enum LTDateProblem: String, Hashable, Sendable {
    case missing
    case future
    case epoch
    case cameraDefault
    case beforePhotography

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

    init(now: Int64) {
        self.now = now
    }

    mutating func add(month assets: [LTAsset]) {
        scanned += assets.count
        // Items from shared albums are someone else's: not listed.
        let sorted = assets.filter { !$0.shared }.sorted { ($0.created ?? Int64.min, $0.id) < ($1.created ?? Int64.min, $1.id) }
        for asset in sorted {
            if let problem = LTHealthRules.dateProblem(asset.created, now: now) {
                badDates.append(LTHealthItem(id: asset.id, assetIDs: [asset.id], detail: problem.label, created: asset.created))
            }
        }
        let pairs = LTHealthRules.splitPairCandidates(sorted)
        splitCandidates.append(contentsOf: pairs)
        let paired = Set(pairs.map(\.raw.id))
        for asset in sorted where asset.kind == .photo && asset.mainIsRAW && !paired.contains(asset.id)
            && !LTHealthRules.isLikelyPhoneProRAW(asset) {
            rawOnly.append(LTHealthItem(id: asset.id, assetIDs: [asset.id], detail: asset.rawName ?? asset.name ?? "RAW",
                                        created: asset.created))
        }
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
    func report(cameras: [String: String] = [:], onlyInApp: [LTHealthItem] = []) -> LTHealthReport {
        var split: [LTHealthItem] = []
        var raws = rawOnly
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
    var needsYou: Bool { LTHealthCategory.allCases.contains { $0.group == .needsYou && count($0) > 0 } }
    var checkedAt: Date?
}
