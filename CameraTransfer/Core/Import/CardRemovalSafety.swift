import Foundation

// The ONE rule for "you can remove the card": it holds only when, for EVERY session of that card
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
        for state in sessions where isSameCard(state, sourceID: sourceID, volume: volume) {
            // The same session can be passed twice (journal copy and live copy): count it once.
            guard seen.insert(state.header.sessionID).inserted else { continue }
            total += photosOnlyOnCard(state)
        }
        return total == 0 ? .safe : .keep(total)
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

    /// Under a result: "Keep the card. 188 photos are only on it."
    static func keepLine(_ count: Int) -> String {
        "Keep the card. \(photos(count)) \(count == 1 ? "is" : "are") only on it."
    }

    /// While step 2 runs from copies already on this device.
    static func stepTwoLine(_ count: Int) -> String {
        "Keep the card in. \(photos(count)) still \(count == 1 ? "has" : "have") to be read from it."
    }

    /// The calm warning on the import screen and the import rows.
    static func warning(_ count: Int) -> String {
        "Don\u{2019}t format this card yet. \(photos(count)) \(count == 1 ? "is" : "are") only on it."
    }

    /// The Done notification body.
    static func doneNotification(added: Int, verdict: CardRemovalSafety.Verdict) -> String {
        let head = "\(ImportCountWording.photos(added).capitalizedFirst) added to Photos."
        switch verdict {
        case .safe: return head + " All originals copied: you can remove the card."
        case .keep(let count): return head + " " + keepLine(count)
        }
    }

    /// Added to the "not found" screen when the card shows none of the photos that are left.
    static let cardShowsNone = "The card no longer shows these photos. If the card was formatted, stop using it: the photos can often be recovered with a computer until new photos are written over them."
}
