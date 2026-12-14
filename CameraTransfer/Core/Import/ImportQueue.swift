import Foundation

/// When a second card may be opened and imported while an import runs.
///
/// An import reads the card first and adds to Photos alongside; once every file is off the card
/// (`cardFinished`, also always true for an import of files already copied), the card is free. From
/// then on another card can be opened and browsed, and its import is queued: it starts by itself as
/// soon as the running import has finished adding to Photos. Two imports never run their stages at
/// the same time (one Photos stage at a time keeps the journal, the space checks and the progress
/// simple and safe).
enum ImportQueuePolicy {
    enum Decision: Equatable {
        case startNow
        case queue
        case refuse(String)
    }

    /// Whether another card or folder may be opened (listed, browsed) now.
    static func canOpenAnotherSource(isImporting: Bool, cardFinished: Bool) -> Bool {
        !isImporting || cardFinished
    }

    /// What "Import" does for `sourceID`.
    static func decide(isImporting: Bool, cardFinished: Bool, sourceID: String,
                       runningSourceID: String?, queuedSourceIDs: [String]) -> Decision {
        if queuedSourceIDs.contains(sourceID) {
            return .refuse("This card is already waiting to be imported.")
        }
        guard isImporting else { return queuedSourceIDs.isEmpty ? .startNow : .queue }
        if sourceID == runningSourceID {
            return .refuse("This card is being imported now. When it has finished, import it again for anything left.")
        }
        guard cardFinished else {
            return .refuse("Wait until the running import has copied everything off its card; then this card can be queued.")
        }
        return .queue
    }

    /// One line per queued import for the progress panel.
    static func waitingLine(sourceName: String, items: Int, position: Int) -> String {
        let count = items == 1 ? "1 item" : "\(items.formatted()) items"
        return position == 0
            ? "\(sourceName): waiting, \(count). Starts when the import above has finished."
            : "\(sourceName): waiting, \(count). Number \(position + 1) in line."
    }

    /// The compact title of the running import: "OM SYSTEM: adding to Photos, 16 of 1,342".
    static func runningTitle(sourceName: String?, cardFinished: Bool, done: Int, total: Int) -> String {
        let stage = cardFinished ? "adding to Photos" : "importing"
        let counts = "\(done.formatted()) of \(total.formatted())"
        guard let sourceName, !sourceName.isEmpty else {
            return (cardFinished ? "Adding to Photos" : "Importing") + ", " + counts
        }
        return "\(sourceName): \(stage), \(counts)"
    }
}
