import Foundation

// Library Tools (duplicate finder, health check, subject albums) work on a compact on-device index of
// the Photos library: one small record per item, stored by month in Application Support. No image
// data, no file contents and no location values are kept, only what the tools need (sizes, dates,
// flags and original file names). Everything here is pure and unit-tested; PhotoKit lives in
// LibraryToolsPhotoKit.swift.

/// One Photos item as the library tools see it.
struct LTAsset: Codable, Hashable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable {
        case photo = "p"
        case video = "v"
        case other = "o"
    }

    var id: String
    var kind: Kind
    /// Creation date in whole seconds since 1970; nil when Photos has none.
    var created: Int64?
    var width: Int
    var height: Int
    /// Videos: seconds (0 for photos).
    var duration: Double = 0
    var favorite: Bool = false
    var hidden: Bool = false
    /// Edited in Photos or another editor (`PHAsset.hasAdjustments`).
    var edited: Bool = false
    /// From a shared album or another shared source. iOS has no public way to tell whether an item is in
    /// an iCloud Shared Library, so that cannot be recorded here.
    var shared: Bool = false
    var hasLocation: Bool = false
    /// Uppercased original file name of the main resource ("IMG_0001.JPG").
    var name: String?
    /// Uppercased name of the RAW resource (main or alternate), if any.
    var rawName: String?
    /// The main resource is a RAW file: a RAW with no JPEG or HEIC beside it in the same item.
    var mainIsRAW: Bool = false
    /// Bytes of the item's original resources (0 when unknown).
    var bytes: Int64 = 0

    var hasRAW: Bool { rawName != nil }
    var pixels: Int { max(0, width) * max(0, height) }

    /// Base name without extension ("IMG_0001"), uppercased.
    var baseName: String? {
        guard let name = name ?? rawName else { return nil }
        return LTFileNames.base(name)
    }

    private enum CodingKeys: String, CodingKey {
        case id = "i", kind = "k", created = "c", width = "w", height = "h", duration = "d", favorite = "f"
        case hidden = "x", edited = "e", shared = "s", hasLocation = "l", name = "n", rawName = "r"
        case mainIsRAW = "m", bytes = "b"
    }

    init(id: String, kind: Kind, created: Int64?, width: Int, height: Int, duration: Double = 0,
         favorite: Bool = false, hidden: Bool = false, edited: Bool = false, shared: Bool = false,
         hasLocation: Bool = false, name: String? = nil, rawName: String? = nil, mainIsRAW: Bool = false,
         bytes: Int64 = 0) {
        self.id = id
        self.kind = kind
        self.created = created
        self.width = width
        self.height = height
        self.duration = duration
        self.favorite = favorite
        self.hidden = hidden
        self.edited = edited
        self.shared = shared
        self.hasLocation = hasLocation
        self.name = name
        self.rawName = rawName
        self.mainIsRAW = mainIsRAW
        self.bytes = bytes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = (try? c.decode(Kind.self, forKey: .kind)) ?? .other
        created = try c.decodeIfPresent(Int64.self, forKey: .created)
        width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 0
        height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 0
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        favorite = try c.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
        edited = try c.decodeIfPresent(Bool.self, forKey: .edited) ?? false
        shared = try c.decodeIfPresent(Bool.self, forKey: .shared) ?? false
        hasLocation = try c.decodeIfPresent(Bool.self, forKey: .hasLocation) ?? false
        name = try c.decodeIfPresent(String.self, forKey: .name)
        rawName = try c.decodeIfPresent(String.self, forKey: .rawName)
        mainIsRAW = try c.decodeIfPresent(Bool.self, forKey: .mainIsRAW) ?? false
        bytes = try c.decodeIfPresent(Int64.self, forKey: .bytes) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encodeIfPresent(created, forKey: .created)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        // Defaults are left out to keep the index small.
        if duration != 0 { try c.encode(duration, forKey: .duration) }
        if favorite { try c.encode(true, forKey: .favorite) }
        if hidden { try c.encode(true, forKey: .hidden) }
        if edited { try c.encode(true, forKey: .edited) }
        if shared { try c.encode(true, forKey: .shared) }
        if hasLocation { try c.encode(true, forKey: .hasLocation) }
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(rawName, forKey: .rawName)
        if mainIsRAW { try c.encode(true, forKey: .mainIsRAW) }
        if bytes != 0 { try c.encode(bytes, forKey: .bytes) }
    }
}

/// Why an item is never suggested for removal.
enum LTProtection: String, Codable, CaseIterable, Hashable, Sendable {
    case edited
    case favorite
    case shared
    case hidden

    var label: String {
        switch self {
        case .edited: return "Edited"
        case .favorite: return "Favorite"
        case .shared: return "Shared"
        case .hidden: return "Hidden"
        }
    }
}

extension LTAsset {
    /// Edited, favorite, shared and hidden items are never suggested.
    var protections: [LTProtection] {
        var result: [LTProtection] = []
        if edited { result.append(.edited) }
        if favorite { result.append(.favorite) }
        if shared { result.append(.shared) }
        if hidden { result.append(.hidden) }
        return result
    }

    var isProtected: Bool { edited || favorite || shared || hidden }
}

enum LTFileNames {
    /// RAW extensions the cameras this app supports (and common others) use.
    static let rawExtensions: Set<String> = ["DNG", "ARW", "ORF", "ORI", "CR2", "CR3", "CRW", "NEF", "NRW", "RAF",
                                             "RW2", "RWL", "PEF", "SRW", "3FR", "IIQ", "ERF", "MRW", "X3F", "GPR"]

    static func ext(_ name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
        return String(name[name.index(after: dot)...]).uppercased()
    }

    static func base(_ name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return name.uppercased() }
        return String(name[..<dot]).uppercased()
    }

    static func isRAW(_ name: String) -> Bool { rawExtensions.contains(ext(name)) }
}

// MARK: - Months (index shards)

/// The index is stored by month (UTC) of the creation date; items without a date go to "undated".
enum LTShardKey {
    static let undated = "undated"

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    static func key(for created: Int64?) -> String {
        guard let created else { return undated }
        let parts = calendar.dateComponents([.year, .month], from: Date(timeIntervalSince1970: TimeInterval(created)))
        return format(year: parts.year ?? 1970, month: parts.month ?? 1)
    }

    static func format(year: Int, month: Int) -> String {
        func padded(_ value: Int, _ width: Int) -> String {
            let text = String(value)
            return String(repeating: "0", count: max(0, width - text.count)) + text
        }
        return padded(max(0, year), 4) + "-" + padded(min(12, max(1, month)), 2)
    }

    /// (year, month) of a key; nil for "undated" or malformed keys.
    static func parse(_ key: String) -> (year: Int, month: Int)? {
        let parts = key.split(separator: "-")
        guard parts.count == 2, let year = Int(parts[0]), let month = Int(parts[1]), (1...12).contains(month),
              (1...9999).contains(year) else { return nil }  // a damaged saved key near Int.max overflowed `year + 1`
        return (year, month)
    }

    /// First second of the month after `key` (UTC).
    static func startOfNextMonth(after key: String) -> Int64? {
        guard let (year, month) = parse(key) else { return nil }
        var components = DateComponents()
        components.year = month == 12 ? year + 1 : year
        components.month = month == 12 ? 1 : month + 1
        components.day = 1
        guard let date = calendar.date(from: components) else { return nil }
        return Int64(date.timeIntervalSince1970)
    }

    /// First second of the month of `key` (UTC).
    static func startOfMonth(_ key: String) -> Int64? {
        guard let (year, month) = parse(key) else { return nil }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = 1
        guard let date = calendar.date(from: components) else { return nil }
        return Int64(date.timeIntervalSince1970)
    }

    /// Dated keys in chronological order ("undated" left out).
    static func sortedDated(_ keys: some Sequence<String>) -> [String] {
        keys.filter { $0 != undated && parse($0) != nil }.sorted()
    }

    /// Whether the month of `key` can hold items created in `range` (inclusive; nil = everything).
    static func overlaps(_ key: String, range: ClosedRange<Int64>?) -> Bool {
        guard let range else { return true }
        guard let start = startOfMonth(key), let end = startOfNextMonth(after: key) else { return false }
        return start <= range.upperBound && end > range.lowerBound
    }
}

// MARK: - Scope

/// Which part of the library a scan covers.
enum LTScope: Hashable, Sendable {
    case whole
    case range(ClosedRange<Int64>)

    var range: ClosedRange<Int64>? {
        switch self {
        case .whole: return nil
        case .range(let range): return range
        }
    }

    func contains(_ created: Int64?) -> Bool {
        guard let range else { return true }
        guard let created else { return false }
        return range.contains(created)
    }

    /// Seconds range from two dates, whole days in `calendar` (start of the first, end of the last).
    static func days(from start: Date, to end: Date, calendar: Calendar = .current) -> LTScope {
        let lower = calendar.startOfDay(for: min(start, end))
        let upperDay = calendar.startOfDay(for: max(start, end))
        let upper = calendar.date(byAdding: .day, value: 1, to: upperDay) ?? upperDay
        return .range(Int64(lower.timeIntervalSince1970)...(Int64(upper.timeIntervalSince1970) - 1))
    }
}

// MARK: - Progress and time remaining

/// What a running tool reports.
struct LTProgress: Equatable, Sendable {
    /// The verb: "Checking", "Reading", "Adding".
    var title: String
    var done: Int = 0
    var total: Int = 0
    /// What for: "for similar photos", "your library".
    var purpose: String?
    /// "About 4 min left", "Paused while the phone cools down".
    var detail: String?

    /// "Checking 4,210 of 12,480" (the verb alone before counts are known).
    var line: String {
        guard total > 1 else { return purpose.map { "\(title) \($0)" } ?? title }
        return "\(title) \(LTFormat.count(min(done, total))) of \(LTFormat.count(total))"
    }

    /// "for similar photos · About 3 min left".
    var subline: String? {
        let parts = [total > 1 ? purpose : nil, detail].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }

    var fraction: Double? {
        guard total > 0 else { return nil }
        return min(1, max(0, Double(done) / Double(total)))
    }
}

/// Time remaining from a smoothed rate (items per second). Pure.
struct LTETAEstimator: Equatable, Sendable {
    /// No estimate before this much time or this many items.
    var minimumSeconds: TimeInterval = 5
    var minimumItems = 5
    /// Weight of the newest rate sample (exponential smoothing).
    var smoothing = 0.3

    private(set) var start: (date: Date, done: Int)?
    private(set) var last: (date: Date, done: Int)?
    private(set) var rate: Double?

    init() {}

    static func == (lhs: LTETAEstimator, rhs: LTETAEstimator) -> Bool {
        lhs.rate == rhs.rate && lhs.start?.done == rhs.start?.done && lhs.last?.done == rhs.last?.done
    }

    mutating func reset() {
        start = nil
        last = nil
        rate = nil
    }

    /// Feeds progress; returns seconds left when an estimate is available.
    @discardableResult
    mutating func update(done: Int, total: Int, now: Date) -> TimeInterval? {
        guard let begin = start else {
            start = (now, done)
            last = (now, done)
            return nil
        }
        if let previous = last, done > previous.done {
            let elapsed = now.timeIntervalSince(previous.date)
            if elapsed > 0 {
                let sample = Double(done - previous.done) / elapsed
                rate = rate.map { $0 * (1 - smoothing) + sample * smoothing } ?? sample
            }
            last = (now, done)
        }
        return estimate(done: done, total: total, now: now, begin: begin)
    }

    private func estimate(done: Int, total: Int, now: Date, begin: (date: Date, done: Int)) -> TimeInterval? {
        guard total > done else { return total > 0 ? 0 : nil }
        guard now.timeIntervalSince(begin.date) >= minimumSeconds, done - begin.done >= minimumItems,
              let rate, rate > 0 else { return nil }
        // Blend with the average since the start, so one slow chunk does not swing the estimate.
        let average = Double(done - begin.done) / max(0.001, now.timeIntervalSince(begin.date))
        let blended = (rate + average) / 2
        return Double(total - done) / blended
    }

    /// "About 3 min left", "Less than a minute left", "About 2 h 10 min left".
    static func text(_ seconds: TimeInterval?) -> String? {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return nil }
        if seconds < 60 { return "Less than a minute left" }
        let minutes = Int(saturating: (seconds / 60).rounded())
        if minutes < 60 { return "About \(minutes) min left" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "About \(hours) h left" : "About \(hours) h \(rest) min left"
    }
}

// MARK: - Pacing (low power and heat)

/// How hard a scan may work, from the device state. Pure.
enum LTPacer {
    enum Thermal: Int, Sendable {
        case nominal, fair, serious, critical
    }

    enum Decision: Equatable, Sendable {
        /// Go on after this pause (seconds) between chunks.
        case proceed(pause: TimeInterval)
        /// Too hot: wait and check again.
        case wait(reason: String)
    }

    static func decide(thermal: Thermal, lowPower: Bool) -> Decision {
        switch thermal {
        case .critical:
            return .wait(reason: "Paused while this device cools down")
        case .serious:
            return .proceed(pause: lowPower ? 2 : 1)
        case .fair:
            return .proceed(pause: lowPower ? 0.5 : 0.15)
        case .nominal:
            return .proceed(pause: lowPower ? 0.25 : 0)
        }
    }

    /// Items per chunk: smaller in Low Power Mode or when warm, so the work yields more often.
    static func chunkSize(base: Int, thermal: Thermal, lowPower: Bool) -> Int {
        var size = base
        if lowPower { size /= 2 }
        if thermal.rawValue >= Thermal.serious.rawValue { size /= 2 }
        return max(1, size)
    }

    /// Words shown under the progress bar while the scan is slowed down (nil: full speed).
    static func note(thermal: Thermal, lowPower: Bool) -> String? {
        if thermal == .critical { return "Paused while this device cools down" }
        if thermal == .serious { return "Going slowly: this device is warm" }
        if lowPower { return "Going slowly: Low Power Mode is on" }
        return nil
    }
}

enum LTFormat {
    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, count), countStyle: .file)
    }

    static func count(_ value: Int) -> String {
        NumberFormatter.localizedString(from: NSNumber(value: value), number: .decimal)
    }

    static func items(_ value: Int) -> String {
        value == 1 ? "1 item" : "\(count(value)) items"
    }

    static func photos(_ value: Int) -> String {
        value == 1 ? "1 photo" : "\(count(value)) photos"
    }

    static func percent(_ value: Double) -> String {
        "\(Int((min(1, max(0, value)) * 100).rounded()))%"
    }
}

extension LTAsset {
    /// The same picture for prints and subject results: same size, same edit state, same month.
    func samePicture(as other: LTAsset) -> Bool {
        width == other.width && height == other.height && edited == other.edited
            && LTShardKey.key(for: created) == LTShardKey.key(for: other.created)
    }
}
