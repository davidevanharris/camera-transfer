import Foundation

/// What the Import grid shows on each thumbnail while a card is read and compared with what is
/// already in Photos or imported by this app.
enum ImportScanStatus: Equatable, Sendable {
    /// Not decided yet (its date is still being read, or the Photos index is still being built).
    case checking
    case new
    /// Found in the Photos library itself (Full library access).
    case inLibrary
    /// Imported or added to Photos by this app before (or deleted from Photos after it was added).
    case importedByApp

    init(reason: ImportedReason?, pending: Bool) {
        switch reason {
        case .inPhotosLibrary?:
            self = .inLibrary
        case .importedByImporter?, .legacyCardImport?, .addedByApp?, .deletedByUser?:
            self = .importedByApp
        case nil:
            self = pending ? .checking : .new
        }
    }

    var label: String {
        switch self {
        case .checking: return "Checking"
        case .new: return "New"
        case .inLibrary: return "Already in Photos"
        case .importedByApp: return "Imported before"
        }
    }
}

/// Running counts for the top of the Import grid ("312 found · 280 new · 32 already in Photos").
struct ImportScanCounts: Equatable, Sendable {
    var found = 0
    var new = 0
    var inLibrary = 0
    var importedByApp = 0
    var checking = 0

    static func count(_ items: [ImportItem], status: (ImportItem) -> ImportScanStatus) -> ImportScanCounts {
        var counts = ImportScanCounts()
        counts.found = items.count
        for item in items {
            switch status(item) {
            case .checking: counts.checking += 1
            case .new: counts.new += 1
            case .inLibrary: counts.inLibrary += 1
            case .importedByApp: counts.importedByApp += 1
            }
        }
        return counts
    }

    /// One line; parts that are zero are left out (except "found").
    var summary: String {
        var parts = ["\(found) found"]
        if new > 0 { parts.append("\(new) new") }
        if inLibrary > 0 { parts.append("\(inLibrary) already in Photos") }
        if importedByApp > 0 { parts.append("\(importedByApp) imported before") }
        if checking > 0 { parts.append("\(checking) checking") }
        return parts.joined(separator: " · ")
    }
}

/// Collects items handed over in batches while a source is read: keeps the first copy of each id
/// and reports which items of a batch are new.
struct ImportScanAccumulator {
    private(set) var items: [ImportItem] = []
    private var ids: Set<String> = []

    init(existing: [ImportItem] = []) {
        for item in existing where !ids.contains(item.id) {
            ids.insert(item.id)
            items.append(item)
        }
    }

    /// Adds the items not seen before and returns them.
    @discardableResult
    mutating func add(_ batch: [ImportItem]) -> [ImportItem] {
        var fresh: [ImportItem] = []
        for item in batch where !ids.contains(item.id) {
            ids.insert(item.id)
            items.append(item)
            fresh.append(item)
        }
        return fresh
    }

    func contains(_ id: String) -> Bool { ids.contains(id) }
}
