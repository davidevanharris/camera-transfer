import Foundation

// The ONE rule for "all originals are copied": it holds only when, for EVERY session of that card
// (unfinished or just finished), no photo still needs the card. A photo needs the card when it has
// no copy on this device (not staged here, not in Photos, not already imported). Every surface that
// would say "you can remove the card", "All originals copied" or show a green check asks this file.
// Pure and offline: it reads journal states only.

enum CardRemovalSafety {
    enum Verdict: Equatable {
        /// Every photo of every session of this card is off the card.
        case safe
        /// `count` photos exist only on the card.
        case keep(Int)

        var isSafe: Bool { self == .safe }
        var count: Int {
            if case .keep(let count) = self { return count }
            return 0
        }
    }

    /// Photos (units) of one session that exist only on the card: no staged copy kept on this
    /// device and not in Photos. A failed, skipped or never-reached unit counts, whatever the run
    /// was asked to retry.
    static func photosOnlyOnCard(_ state: ImportSessionState) -> Int {
        state.unitIDs.filter { onlyOnCard($0, state: state) }.count
    }

    static func onlyOnCard(_ unitID: String, state: ImportSessionState) -> Bool {
        if state.stagedRecords[unitID] != nil { return false }
        switch state.status(of: unitID) {
        case .done, .alreadyImported, .rawCheckPending, .inPhotosRAWUnconfirmed: return false
        case .pending, .failed, .skippedForSpace, .staged, .delivering: return true
        }
    }

    /// Whether `state` belongs to the card `sourceID` (or, when both know it, the same volume).
    static func isSameCard(_ state: ImportSessionState, sourceID: String, volume: String? = nil) -> Bool {
        if state.header.sourceID == sourceID { return true }
        if let volume, let own = state.header.sourceVolume, own == volume { return true }
        return false
    }

    /// The verdict for a card over all its sessions. Pass every session known for the card: the
    /// unfinished ones from the journal and the one just finished or running.
    static func verdict(sessions: [ImportSessionState], forCard sourceID: String, volume: String? = nil) -> Verdict {
        var seen = Set<String>()
        var total = 0
        let elsewhere = finishedInAnySession(sessions, forCard: sourceID, volume: volume)
        for state in sessions where isSameCard(state, sourceID: sourceID, volume: volume) {
            // The same session can be passed twice (journal copy and live copy): count it once.
            guard seen.insert(state.header.sessionID).inserted else { continue }
            for (index, unitID) in state.unitIDs.enumerated() where onlyOnCard(unitID, state: state) {
                if let key = unitKey(state, index: index), elsewhere.contains(key) { continue }
                total += 1
            }
        }
        return total == 0 ? .safe : .keep(total)
    }

    /// One photo of a session, told apart from another file at the same path: its id, recorded size
    /// and capture time. nil when the session did not record both (then it is never matched).
    static func unitKey(_ state: ImportSessionState, index: Int) -> String? {
        let header = state.header
        guard header.units.indices.contains(index),
              let sizes = header.unitBytes, sizes.indices.contains(index),
              let dates = header.unitCaptureDates, dates.indices.contains(index), let date = dates[index] else { return nil }
        return header.units[index].joined(separator: "+") + "|\(sizes[index])|\(Int64(date.timeIntervalSince1970.rounded(.down)))"
    }

    /// Photos of this card that some session of it put in Photos (done or already imported), by
    /// `unitKey`. A photo an earlier session failed on and a later one imported is no longer "only
    /// on the card" (audit finding 13); only the same id, size and capture time count.
    static func finishedInAnySession(_ sessions: [ImportSessionState], forCard sourceID: String, volume: String? = nil) -> Set<String> {
        var keys = Set<String>()
        for state in sessions where isSameCard(state, sourceID: sourceID, volume: volume) {
            for (index, unitID) in state.unitIDs.enumerated() {
                switch state.status(of: unitID) {
                case .done, .alreadyImported:
                    if let key = unitKey(state, index: index) { keys.insert(key) }
                default: break
                }
            }
        }
        return keys
    }

    /// Files the card lists that no import of it holds (no session of the card has them as a unit) and
    /// that no import record covers (`reasons` from the ledger or the old card import). Left out by the
    /// options (JPEG Only, RAW Only, videos off), a RAW skipped for its field JPEG, rejected in Cull,
    /// not selected, or only matched in Photos by name and time: none of them is copied by this app,
    /// so "you can remove the card" never covers them (audit finding 1).
    static func filesNotInAnyImport(listed: [ImportItem], sessions: [ImportSessionState], forCard sourceID: String,
                                    volume: String? = nil, reasons: [String: ImportedReason]) -> Int {
        var inImport = Set<String>()
        for state in sessions where isSameCard(state, sourceID: sourceID, volume: volume) {
            for unit in state.header.units { inImport.formUnion(unit) }
        }
        // A record of an older version names a camera's file by its path from DCIM (audit finding 7).
        let legacy = ImportResumeUnits.legacyIndex(Dictionary(listed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }))
        let legacyCovered = Set(legacy.filter { inImport.contains($0.key) }.map { $0.value.id })
        return listed.filter { item in
            if inImport.contains(item.id) || legacyCovered.contains(item.id) { return false }
            switch reasons[item.id] {
            case .importedByImporter?, .legacyCardImport?: return false
            default: return true
            }
        }.count
    }

    /// The newest copy of each session: `live` replaces the same session in `journal`.
    static func merged(journal: [ImportSessionState], live: ImportSessionState?) -> [ImportSessionState] {
        guard let live else { return journal }
        return journal.filter { $0.header.sessionID != live.header.sessionID } + [live]
    }
}

enum CardRemovalWording {
    private static func photos(_ count: Int) -> String {
        count == 1 ? "1 photo" : "\(count.formatted()) photos"
    }

    /// The one amber line for a card some photo still needs, on every surface (Done screen, Done
    /// notification, import rows, Check Before Formatting): "Keep the card: 188 photos are only on it."
    static func keepLine(_ count: Int) -> String {
        "Keep the card: \(photos(count)) \(count == 1 ? "is" : "are") only on it."
    }

    /// While step 2 runs from copies already on this device (the same words as `keepLine`).
    static func stepTwoLine(_ count: Int) -> String { keepLine(count) }

    /// The calm warning on the import screen and the import rows (the same words as `keepLine`).
    static func warning(_ count: Int) -> String { keepLine(count) }

    /// Every original of this import is on this device. Not a verdict on formatting: that is only ever
    /// given by Check Before Formatting, so this line sends the person there instead of "remove".
    /// "Check the card before you format it" undercut the first sentence and did not say how.
    static let copiedLine = "All originals are copied. Before you format the card, run Check Before Formatting."

    /// A card line shown with the Check Before Formatting button right under it: its own "Check before
    /// formatting." is left out, so the instruction is not said twice.
    static func besideCheckButton(_ line: String) -> String {
        let suffix = " Check before formatting."
        return line.hasSuffix(suffix) ? String(line.dropLast(suffix.count)) : line
    }

    /// The done screen's line, with the Check Before Formatting button right under it.
    static let copiedShort = "All originals from this import are copied."

    /// While step 2 runs with every original already off the card: the card may be unplugged.
    static let unplugLine = "All originals are copied. You can unplug the card. Don\u{2019}t format it yet."

    /// Instead of "you can remove the card" when the card holds files no import took: "Everything in this import
    /// is copied. 12 other files on the card were not imported. Check before formatting."
    static func notImportedLine(_ count: Int) -> String {
        let files = count == 1 ? "1 other file" : "\(count.formatted()) other files"
        return "Everything in this import is copied. \(files) on the card \(count == 1 ? "was" : "were") not imported. Check before formatting."
    }

    /// Instead of "you can remove the card" while the card's listing was cut short.
    /// `percent`: how much of the card's listing was read, or `ImportListingPart.unknown` (still being
    /// read, stopped, or folders that could not be read).
    static func incompleteListingLine(_ percent: Int) -> String {
        if percent < 0 { return "Not all of the card has been read. Keep the card and check it before formatting." }
        return "Only \(percent)% of the card could be read. Keep the card and check it before formatting."
    }

    /// The Done notification body. `notImported`: files on the card no import took; `incompleteListing`:
    /// the percentage of the card listed when its listing was cut short. Either way the card is never
    /// called removable.
    static func doneNotification(added: Int, videos: Int = 0, verdict: CardRemovalSafety.Verdict, notImported: Int = 0,
                                 incompleteListing: Int? = nil) -> String {
        let videos = min(max(0, videos), added)
        let head = "\(ImportCountWording.photosAndVideos(photos: added - videos, videos: videos).capitalizedFirst) added to Photos."
        switch verdict {
        case .keep(let count): return head + " " + keepLine(count)
        case .safe:
            if let incompleteListing { return head + " " + incompleteListingLine(incompleteListing) }
            if notImported > 0 { return head + " " + notImportedLine(notImported) }
            return head + " " + copiedLine
        }
    }

    /// Added to the "not found" screen when the card shows none of the photos that are left.
    static let cardShowsNone = "The card no longer shows these photos. If the card was formatted, stop using it: the photos can often be recovered with a computer until new photos are written over them."
}


/// A card's listing that is not the whole card, for the lines that would otherwise call it removable.
enum ImportListingPart {
    /// Partial by an amount not known: the listing is still running, was stopped, or folders could
    /// not be read. (A cut-short camera catalogue reports its percentage instead.)
    static let unknown = -1
}
