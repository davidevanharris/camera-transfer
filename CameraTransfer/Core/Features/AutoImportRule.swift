import Foundation

// "Import new photos as soon as this card connects": a per-card switch (off by default). When it is
// on, a checked card with new photos starts importing with the choices saved for that card, and the
// start sheet does not appear. Anything that needs the person, or could lose something, holds the
// automatic start and shows the start sheet instead, saying why.

/// Why a trusted card was not imported automatically.
enum AutoImportHold: Equatable, Sendable {
    /// The saved choices (or the options in effect) delete originals from the card.
    case deletesFromCard
    /// An earlier import of this card is unfinished.
    case unfinishedImport
    /// The last import of this card stopped or had problems.
    case lastImportFailed
    /// Another import is running.
    case importRunning
    /// An unfinished import of another card is waiting for that card.
    case otherCardWaiting
    /// No choices were saved for this card itself (a camera model's choices do not count).
    case noSavedChoices
    /// The destination needs a choice or a permission (the Share Sheet, Photos access not asked yet).
    case destinationNeedsChoice
    /// Not everything fits, or the free space is unknown.
    case spaceShort

    /// Said on the start sheet, under the card's name.
    var note: String {
        switch self {
        case .deletesFromCard:
            return "Not imported automatically: these options delete originals from the card."
        case .unfinishedImport:
            return "Not imported automatically: an earlier import of this card is unfinished."
        case .lastImportFailed:
            return "Not imported automatically: the last import of this card did not finish cleanly."
        case .importRunning:
            return "Not imported automatically: another import is running."
        case .otherCardWaiting:
            return "Not imported automatically: another card\u{2019}s import is waiting."
        case .noSavedChoices:
            return "Not imported automatically: no options are saved for this card yet. Import once to save them."
        case .destinationNeedsChoice:
            return "Not imported automatically: where the photos go needs a choice."
        case .spaceShort:
            return "Not imported automatically: there may not be enough space."
        }
    }
}

enum AutoImportDecision: Equatable, Sendable {
    /// The switch is off for this card: the start sheet works as before.
    case off
    /// Nothing new on the card: nothing to start and no sheet.
    case nothingNew
    /// Start importing in the background now.
    case start
    /// Show the start sheet, with the reason.
    case hold(AutoImportHold)
}

struct AutoImportInput: Equatable {
    var switchOn: Bool
    /// Photos (units) the saved choices would import.
    var newPhotos: Int
    var hasUnfinishedImport: Bool
    var lastImportFailed: Bool
    var importRunning: Bool
    var otherCardWaiting: Bool
    /// Not everything fits; also true when the free space is unknown.
    var spaceShort: Bool
    /// The choices saved for this card (nil when there are none).
    var savedChoices: RememberedImportChoices?
    /// The options in effect now.
    var currentOptions: ImportOptions
    /// Photos may not take photos yet: access not asked (iOS would ask mid-import), or refused.
    var photosCannotAdd: Bool
}

enum AutoImportRule {
    /// Start automatically? Nothing destructive is ever started automatically.
    static func decide(_ input: AutoImportInput) -> AutoImportDecision {
        guard input.switchOn else { return .off }
        guard input.newPhotos > 0 else { return .nothingNew }
        if deletes(input.currentOptions) || input.savedChoices.map({ deletes($0.options) }) == true {
            return .hold(.deletesFromCard)
        }
        if input.hasUnfinishedImport { return .hold(.unfinishedImport) }
        if input.lastImportFailed { return .hold(.lastImportFailed) }
        if input.importRunning { return .hold(.importRunning) }
        if input.otherCardWaiting { return .hold(.otherCardWaiting) }
        guard let saved = input.savedChoices else { return .hold(.noSavedChoices) }
        if destinationNeedsChoice(saved.options.destination, photosCannotAdd: input.photosCannotAdd)
            || saved.options.destination != input.currentOptions.destination {
            return .hold(.destinationNeedsChoice)
        }
        if input.spaceShort { return .hold(.spaceShort) }
        return .start
    }

    static func deletes(_ options: ImportOptions) -> Bool {
        options.deleteAfterImport || options.rememberDelete
    }

    /// The Share Sheet needs the person; Photos needs its access granted first.
    static func destinationNeedsChoice(_ destination: ImportDestinationKind, photosCannotAdd: Bool) -> Bool {
        switch destination {
        case .share: return true
        case .photos: return photosCannotAdd
        case .appFolder: return false
        }
    }

    /// Whether the last import of a card stopped or had problems. `history` is newest first. An entry
    /// that kept the card's stable id matches by id only (`cardIDs`: the card's id and its former ids),
    /// so a renamed card is still recognised; older entries without an id match by any of the card's
    /// names. Wi-Fi sessions are not card imports and are skipped.
    static func lastImportFailed(history: [ImportHistoryEntry], cardIDs: Set<String>, cardNames: Set<String>) -> Bool {
        let last = history.first { entry in
            guard !entry.isWireless else { return false }
            if let id = entry.cardID { return cardIDs.contains(id) }
            return cardNames.contains(entry.sourceName)
        }
        guard let last else { return false }
        return last.outcome != .finished
    }
}
