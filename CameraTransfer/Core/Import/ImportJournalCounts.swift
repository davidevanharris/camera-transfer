import Foundation

/// ONE set of numbers for an import session, derived only from its journal (`ImportSessionState`).
/// The headline, the details list, the stop screens, History and the Live Activity all read these, so
/// they cannot disagree, cannot lose a count when a run stops or the app is relaunched, and never need
/// the card to be connected.
///
/// Definitions (units are photos: a RAW+JPEG pair is one unit of two files):
/// - `total`: units in the import.
/// - `copied`: units off the card: their copy is kept on this device, or they are already in Photos.
/// - `added`: units in Photos (asset created: done, found already there, or a pair whose RAW is still
///   to be checked). Never a unit that failed.
/// - `confirmed`: of `added`, the ones read back from Photos (a pair with its RAW). The rest wait for
///   a read-back (add-only access, or a pair whose RAW check is pending).
/// - `failed`: units Photos did not take, or that were skipped for space.
/// - `stillToDo`: neither added nor failed.
/// - `needCard`: of `stillToDo` and `failed`, units with no copy on this device: only these need the card.
struct ImportJournalCounts: Equatable, Sendable {
    var total = 0
    var copied = 0
    var added = 0
    var confirmed = 0
    var failed = 0
    var stillToDo = 0
    var needCard = 0
    /// Units still to do whose copy is already on this device (go to Photos without the card).
    var stagedToAdd = 0
    /// Failed units whose copy is kept on this device.
    var failedKept = 0
    /// Of `added`, pairs whose RAW could not be confirmed (their copies are kept on this device).
    var rawUnconfirmed = 0
    var totalFiles = 0
    var copiedFiles = 0
    /// Bytes of the import and of what is in Photos; nil for a record written before sizes were kept.
    var totalBytes: Int64?
    var addedBytes: Int64?

    init() {}

    init(_ state: ImportSessionState) {
        let sizes = state.header.unitBytes
        let hasSizes = sizes?.count == state.header.units.count
        var bytesTotal: Int64 = 0
        var bytesAdded: Int64 = 0
        for (index, files) in state.header.units.enumerated() {
            let id = files.joined(separator: "+")
            let status = state.status(of: id)
            let hasCopy = state.stagedRecords[id] != nil
            let size = hasSizes ? (sizes?[index] ?? 0) : 0
            total += 1
            totalFiles += files.count
            bytesTotal += size
            if ImportCardStage.isOffTheCard(id, state: state) {
                copied += 1
                copiedFiles += files.count
            }
            switch status {
            case .done:
                added += 1
                bytesAdded += size
                if state.header.options.destination != .photos || state.confirmedUnitIDs.contains(id) { confirmed += 1 }
            case .alreadyImported:
                added += 1
                confirmed += 1
                bytesAdded += size
            case .rawCheckPending:
                added += 1
                bytesAdded += size
            case .inPhotosRAWUnconfirmed:
                added += 1
                rawUnconfirmed += 1
                bytesAdded += size
            case .failed, .skippedForSpace:
                failed += 1
                if hasCopy { failedKept += 1 } else { needCard += 1 }
            case .pending, .staged, .delivering:
                stillToDo += 1
                if hasCopy { stagedToAdd += 1 } else { needCard += 1 }
            }
        }
        if hasSizes {
            totalBytes = bytesTotal
            addedBytes = bytesAdded
        }
    }
}

extension ImportSessionState {
    /// Units still to do that have no copy on this device: the only ones that need the card.
    var remainingNeedingCardIDs: [String] {
        remaining(includingFailed: false).filter { stagedRecords[$0] == nil }
    }
}
