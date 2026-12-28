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
    /// Rejected in Cull earlier (on this card, in a folder or while importing): not new, left out of
    /// the default import, still importable on purpose ("Import Rejected Too").
    case rejectedEarlier

    /// `rejectedEarlier`: the file (or its RAW + JPEG partner) was rejected in Cull. Being in Photos
    /// or imported before wins: that is where the file is.
    init(reason: ImportedReason?, pending: Bool, rejectedEarlier: Bool = false) {
        switch reason {
        case .inPhotosLibrary?:
            self = .inLibrary
        case .importedByImporter?, .legacyCardImport?, .addedByApp?, .deletedByUser?:
            self = .importedByApp
        case nil:
            if rejectedEarlier {
                self = .rejectedEarlier
            } else {
                self = pending ? .checking : .new
            }
        }
    }

    var label: String {
        switch self {
        case .checking: return "Checking"
        case .new: return "New"
        case .inLibrary: return "Already in Photos"
        case .importedByApp: return "Imported before"
        case .rejectedEarlier: return "Rejected earlier"
        }
    }
}

/// Running counts for the top of the Import grid ("312 found · 280 new · 32 already in Photos").
struct ImportScanCounts: Equatable, Sendable {
    var found = 0
    var new = 0
    var inLibrary = 0
    var importedByApp = 0
    var rejectedEarlier = 0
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
            case .rejectedEarlier: counts.rejectedEarlier += 1
            }
        }
        return counts
    }

    /// The answer first: "46 new photos" ("Finding photos…" while reading and nothing is known yet).
    /// `listIncomplete`: the card's list was cut short or part of it could not be read, so "nothing" is
    /// only known for the part read.
    func headline(isScanning: Bool, listIncomplete: Bool = false) -> String {
        if found == 0 { return isScanning ? "Finding photos\u{2026}" : (listIncomplete ? "List incomplete" : "No photos or videos") }
        if new == 0 && checking == 0 { return listIncomplete ? "Nothing new in the part read" : "Nothing new" }
        if new == 0 { return "Checking \(checking) \(checking == 1 ? "item" : "items")\u{2026}" }
        return new == 1 ? "1 new item" : "\(new) new items"
    }

    /// The detail, on demand: "60 in all · 9 already in Photos · 5 imported before".
    var detail: String {
        var parts = ["\(found.formatted()) in all"]
        if inLibrary > 0 { parts.append("\(inLibrary.formatted()) already in Photos") }
        if importedByApp > 0 { parts.append("\(importedByApp.formatted()) imported before") }
        if rejectedEarlier > 0 { parts.append("\(rejectedEarlier.formatted()) rejected earlier") }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// One line; parts that are zero are left out (except "found").
    var summary: String {
        var parts = ["\(found) found"]
        if new > 0 { parts.append("\(new) new") }
        if inLibrary > 0 { parts.append("\(inLibrary) already in Photos") }
        if importedByApp > 0 { parts.append("\(importedByApp) imported before") }
        if rejectedEarlier > 0 { parts.append("\(rejectedEarlier) rejected earlier") }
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
