import Foundation

/// What the card screen's More menu offers, as plain values. The menu is rebuilt only when this changes
/// (`StableMenu`), so import progress, which changes many other values, cannot close it while it is open.
struct ImportMoreMenuState: Equatable {
    var isImporting = false
    var canCullWhileImporting = false
    var canEndImport = false
    var hasUnfinishedImport = false
    var hasSource = false
    var hasFolder = false
    var canUseCardTools = false
    var isScanning = false
    var hasImportedPhotos = false
    var canReadCardAgain = false
    /// Photos kept in the app's folder that did not reach Photos (0: nothing to offer).
    var notAddedCount = 0
    /// Files that can be deleted from the card after a finished import (0: the item is not offered).
    var deletableCount = 0
    /// Some photo exists only on this card (the list of them is offered).
    var hasMissingPhotos = false

    /// The items of the first section: the running import, or the ways to start one.
    enum Item: Hashable {
        case cullWhileImporting, endImport, discardUnfinished
        case selectPhotos, importOptions, cullBeforeImporting
    }

    var firstSection: [Item] {
        if isImporting || canEndImport {
            var items: [Item] = []
            if isImporting, canCullWhileImporting { items.append(.cullWhileImporting) }
            if canEndImport { items.append(.endImport) }
            if !isImporting, hasUnfinishedImport { items.append(.discardUnfinished) }
            return items
        }
        if hasSource { return [.selectPhotos, .importOptions, .cullBeforeImporting] }
        return []
    }
}
