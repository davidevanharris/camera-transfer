import Foundation

/// One unit of work: the files of one Photos item (a RAW+JPEG pair is one unit).
struct ImportUnit: Identifiable, Hashable, Sendable {
    /// Primary file first (the JPEG of a pair).
    let items: [ImportItem]

    var id: String { items.map(\.id).joined(separator: "+") }
    var primary: ImportItem { items[0] }
    var name: String { items.map(\.filename).joined(separator: " + ") }
    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
    var isPair: Bool { items.count > 1 }
    var isVideo: Bool { primary.kind == .video }
    var sortDate: Date { items.map(\.sortDate).min() ?? primary.sortDate }
}

/// Per-kind totals shown before an import.
struct ImportKindTotals: Equatable, Sendable {
    var count = 0
    var bytes: Int64 = 0
}

enum ImportPlanner {
    /// Capture-time order (then path), the order items are imported and shown in.
    static func ordered(_ items: [ImportItem]) -> [ImportItem] {
        items.sorted { lhs, rhs in
            let l = lhs.sortDate, r = rhs.sortDate
            if l != r { return l < r }
            return lhs.relativePath.uppercased() < rhs.relativePath.uppercased()
        }
    }

    /// Builds the work units for the chosen items. With `.pairAsOne`, a JPEG and a RAW with the same
    /// folder and name become one unit (ORF preferred over ORI; a leftover ORI is its own unit).
    /// Units come out in capture-time order.
    static func units(for chosen: [ImportItem], options: ImportOptions) -> [ImportUnit] {
        let candidates = chosen.filter { options.what.includes($0) }
        guard options.rawJPEG == .pairAsOne else {
            return ordered(candidates).map { ImportUnit(items: [$0]) }
        }
        func key(_ item: ImportItem) -> String { item.directory + "|" + item.stem }
        var jpegByKey: [String: ImportItem] = [:]
        for item in ordered(candidates) where item.isJPEG {
            if jpegByKey[key(item)] == nil { jpegByKey[key(item)] = item }
        }
        var rawForJPEG: [String: ImportItem] = [:]
        for item in candidates where item.kind == .raw {
            guard let jpeg = jpegByKey[key(item)] else { continue }
            if let current = rawForJPEG[jpeg.id],
               RawPairing.rawPriority(current.filename) <= RawPairing.rawPriority(item.filename) {
                continue
            }
            rawForJPEG[jpeg.id] = item
        }
        let paired = Set(rawForJPEG.values.map(\.id))
        var units: [ImportUnit] = []
        for item in candidates where !paired.contains(item.id) {
            if let raw = rawForJPEG[item.id] {
                units.append(ImportUnit(items: [item, raw]))
            } else {
                units.append(ImportUnit(items: [item]))
            }
        }
        return units.sorted { lhs, rhs in
            if lhs.sortDate != rhs.sortDate { return lhs.sortDate < rhs.sortDate }
            return lhs.primary.relativePath.uppercased() < rhs.primary.relativePath.uppercased()
        }
    }

    static func totals(_ items: [ImportItem]) -> [ImportMediaKind: ImportKindTotals] {
        var result: [ImportMediaKind: ImportKindTotals] = [:]
        for item in items {
            var totals = result[item.kind] ?? ImportKindTotals()
            totals.count += 1
            totals.bytes += item.size
            result[item.kind] = totals
        }
        return result
    }

    static func totalSize(_ units: [ImportUnit]) -> Int64 {
        units.reduce(0) { $0 + $1.totalSize }
    }
}

// MARK: - Filtering

struct ImportFilter: Equatable, Sendable {
    var kinds: Set<ImportMediaKind> = Set(ImportMediaKind.allCases)
    /// Lowercased extensions; empty means all.
    var extensions: Set<String> = []
    /// EXIF camera model names; empty means all. "" stands for "unknown camera".
    var cameraModels: Set<String> = []
    /// Inclusive day range in the naive camera-clock representation.
    var from: Date?
    var to: Date?
    var notYetImported = true
    /// "Import Rejected Too": photos rejected in Cull earlier are shown and imported. Off by default,
    /// also with All Photos: a rejected photo is only imported on purpose.
    var includeRejectedEarlier = false

    var isDefault: Bool { self == ImportFilter() }

    func includes(_ item: ImportItem, alreadyImported: Bool, rejectedEarlier: Bool = false) -> Bool {
        if notYetImported && alreadyImported { return false }
        if rejectedEarlier && !alreadyImported && !includeRejectedEarlier { return false }
        if !kinds.contains(item.kind) { return false }
        if !extensions.isEmpty && !extensions.contains(item.ext) { return false }
        if !cameraModels.isEmpty && !cameraModels.contains(item.cameraModelName ?? "") { return false }
        let day = RawPairing.utcCalendar.startOfDay(for: item.sortDate)
        if let from, day < RawPairing.utcCalendar.startOfDay(for: from) { return false }
        if let to, day > RawPairing.utcCalendar.startOfDay(for: to) { return false }
        return true
    }
}

// MARK: - Grouping

enum ImportGrouping: String, Sendable {
    case day, month, year
}

struct ImportSection: Identifiable, Equatable, Sendable {
    let id: String
    let date: Date
    let grouping: ImportGrouping
    var itemIDs: [String]
    /// A section named for a state ("Already in Photos") instead of a date.
    var fixedTitle: String? = nil
}

/// Where an item belongs in the grid: new items by date first, then one section per state, as Photos'
/// own Import does with "Already Imported".
enum ImportSectionState: Hashable, Sendable {
    case new
    case inPhotos
    case importedBefore
    /// Imported by this app, then deleted from Photos: shown apart so it never looks safely in Photos.
    case deletedFromPhotos
    /// Rejected in Cull earlier (shown only with "Import Rejected Too").
    case rejectedEarlier

    init(reason: ImportedReason?, rejectedEarlier: Bool = false) {
        switch reason {
        case nil: self = rejectedEarlier ? .rejectedEarlier : .new
        case .inPhotosLibrary?: self = .inPhotos
        case .deletedByUser?: self = .deletedFromPhotos
        case .importedByImporter?, .legacyCardImport?, .addedByApp?: self = .importedBefore
        }
    }
}

enum ImportSections {
    /// Groups already-ordered items by day, month or year of their (naive) capture date.
    static func group(_ items: [ImportItem], by grouping: ImportGrouping) -> [ImportSection] {
        let calendar = RawPairing.utcCalendar
        var sections: [ImportSection] = []
        var indexByKey: [String: Int] = [:]
        for item in items {
            let parts = calendar.dateComponents([.year, .month, .day], from: item.sortDate)
            let key: String
            var components = DateComponents()
            components.year = parts.year
            switch grouping {
            case .day:
                key = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
                components.month = parts.month
                components.day = parts.day
            case .month:
                key = String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
                components.month = parts.month
                components.day = 1
            case .year:
                key = String(format: "%04d", parts.year ?? 0)
                components.month = 1
                components.day = 1
            }
            if let index = indexByKey[key] {
                sections[index].itemIDs.append(item.id)
            } else {
                indexByKey[key] = sections.count
                sections.append(ImportSection(id: key,
                                              date: calendar.date(from: components) ?? item.sortDate,
                                              grouping: grouping,
                                              itemIDs: [item.id]))
            }
        }
        return sections
    }

    /// New items grouped by date, then "Already in Photos", "Imported Before" and "Deleted from Photos
    /// Since Importing" sections (in that order, each only when it has items).
    static func groupByState(_ items: [ImportItem], by grouping: ImportGrouping,
                             state: (ImportItem) -> ImportSectionState) -> [ImportSection] {
        var fresh: [ImportItem] = []
        var buckets: [ImportSectionState: [String]] = [:]
        for item in items {
            let value = state(item)
            if value == .new { fresh.append(item) } else { buckets[value, default: []].append(item.id) }
        }
        var sections = group(fresh, by: grouping)
        let tail: [(ImportSectionState, String, String)] = [
            (.inPhotos, "state-in-photos", "Already in Photos"),
            (.importedBefore, "state-imported", "Imported Before"),
            (.deletedFromPhotos, "state-deleted", "Deleted from Photos Since Importing"),
            (.rejectedEarlier, "state-rejected", "Rejected Earlier")
        ]
        for (value, id, title) in tail {
            if let ids = buckets[value], !ids.isEmpty {
                sections.append(ImportSection(id: id, date: .distantPast, grouping: grouping, itemIDs: ids, fixedTitle: title))
            }
        }
        return sections
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.setLocalizedDateFormatFromTemplate(format)
        return formatter
    }

    private static let dayFormatter = formatter("EEEyMMMd")
    private static let monthFormatter = formatter("yMMMM")
    private static let yearFormatter = formatter("y")

    static func title(for section: ImportSection) -> String {
        if let fixed = section.fixedTitle { return fixed }
        switch section.grouping {
        case .day: return dayFormatter.string(from: section.date)
        case .month: return monthFormatter.string(from: section.date)
        case .year: return yearFormatter.string(from: section.date)
        }
    }

    /// Pinch zoom levels: thumbnail size in points and grouping. Smallest sizes group by month, then year.
    static let zoomSizes: [Double] = [180, 120, 84, 56, 34, 22]

    static func grouping(forZoomLevel level: Int) -> ImportGrouping {
        switch level {
        case ..<4: return .day
        case 4: return .month
        default: return .year
        }
    }
}

// MARK: - Free space

enum FreeSpaceDecision: Equatable, Sendable {
    case fits
    case doesNotFit(needed: Int64, available: Int64)
    /// The volume did not report its capacity; the copy itself will fail if space runs out.
    case unknown

    var fits: Bool {
        if case .doesNotFit = self { return false }
        return true
    }
}

enum ImportSpace {
    static let margin: Int64 = 300 * 1024 * 1024

    /// Bytes needed on the phone for one unit: the staged copy, plus Photos' own copy when it goes to
    /// Photos, plus a kept copy in the app folder, plus a safety margin.
    static func required(size: Int64, destination: ImportDestinationKind, keepCopy: Bool) -> Int64 {
        var multiplier: Int64 = 1
        if destination == .photos {
            multiplier += 1
            if keepCopy { multiplier += 1 }
        }
        return size * multiplier + margin
    }

    /// Not even the smallest item of the import fits: the device is full (stop and say so), as opposed
    /// to one large video that does not fit while the photos still would (skip it and go on).
    static func isFull(available: Int64, smallestItem: Int64, destination: ImportDestinationKind, keepCopy: Bool) -> Bool {
        available < required(size: max(0, smallestItem), destination: destination, keepCopy: keepCopy)
    }

    static func decide(size: Int64, available: Int64?, destination: ImportDestinationKind, keepCopy: Bool) -> FreeSpaceDecision {
        guard let available else { return .unknown }
        let needed = required(size: size, destination: destination, keepCopy: keepCopy)
        return available >= needed ? .fits : .doesNotFit(needed: needed, available: available)
    }

    /// Up-front information only: the whole import vs. what is free now.
    static func estimate(units: [ImportUnit], available: Int64?, destination: ImportDestinationKind, keepCopy: Bool) -> (needed: Int64, available: Int64?) {
        let sizes = units.map(\.totalSize)
        let total = sizes.reduce(0, +)
        let peakStaging = sizes.max() ?? 0
        // Photos keeps its own copy of everything; the staging copy is reused per item.
        var needed = total
        if destination == .photos {
            needed = total + peakStaging + (keepCopy ? total : 0)
        }
        return (needed + (units.isEmpty ? 0 : margin), available)
    }

    /// The device's total capacity (for the 10 % staging reserve).
    static func totalCapacity() -> Int64? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? home.resourceValues(forKeys: [.volumeTotalCapacityKey]),
              let capacity = values.volumeTotalCapacity else { return nil }
        return Int64(capacity)
    }

    /// Screenshot mode only (`-SampleScreen import-storage`): invented free space, so Not Enough Storage
    /// shows its figures on a simulator with plenty of room. nil (always, in normal use): the device's own.
    static var sampleAvailableBytes: Int64?

    static func availableBytes() -> Int64? {
        if let sampleAvailableBytes { return sampleAvailableBytes }
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let capacity = values.volumeAvailableCapacityForImportantUsage else {
            return nil
        }
        return capacity
    }
}

// MARK: - Delete eligibility

enum ImportDeletePolicy {
    /// Items that may be deleted from the source: only files whose import was verified in this
    /// session, never for the Share destination.
    static func eligible(_ items: [ImportItem], verifiedIDs: Set<String>, destination: ImportDestinationKind) -> [ImportItem] {
        guard destination != .share else { return [] }
        return items.filter { verifiedIDs.contains($0.id) }
    }
}
