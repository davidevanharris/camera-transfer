import SwiftUI

// The Import screens' status, as pure values (Import spec v2, sections 1.2 to 1.5 and 2.5 to 2.9):
// one status block (status word, step, title, count, bar, one line), up to three sentences in a fixed
// order (what happened, what is safe, what to do) and one button. Every rule has a unit test.

// MARK: - Status model

// The shell's `StatusKind` (docs/STATUS-LANGUAGE.md) is the one status model; colours and symbols come
// from `StatusStyle` / `StatusLabel`. Running work is reported to `ActivityCenter` by `ActivityBridge`,
// which reads `ImporterModel.statusBlock` (the pill carries the same step and count as the screen).

// MARK: - Counting words (spec 1.4)

enum ImportCountWording {
    static func photos(_ count: Int) -> String {
        count == 1 ? "1 photo" : "\(count.formatted()) photos"
    }

    static func videos(_ count: Int) -> String {
        count == 1 ? "1 video" : "\(count.formatted()) videos"
    }

    static func files(_ count: Int) -> String {
        count == 1 ? "1 file" : "\(count.formatted()) files"
    }

    /// "732 photos", "12 videos", "732 photos and 12 videos".
    static func photosAndVideos(photos: Int, videos: Int) -> String {
        switch (photos, videos) {
        case (_, 0): return self.photos(photos)
        case (0, _): return self.videos(videos)
        default: return "\(self.photos(photos)) and \(self.videos(videos))"
        }
    }

    /// Title case for buttons: "Import 732 Photos", "Import 732 Photos and 12 Videos".
    static func importButton(photos: Int, videos: Int) -> String {
        func cap(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(n.formatted()) \(many)" }
        switch (photos, videos) {
        case (_, 0): return "Import \(cap(photos, "Photo", "Photos"))"
        case (0, _): return "Import \(cap(videos, "Video", "Videos"))"
        default: return "Import \(cap(photos, "Photo", "Photos")) and \(cap(videos, "Video", "Videos"))"
        }
    }
}

// MARK: - Time left (spec 2.16)

enum ImportTimeLeft {
    /// "Took 11 min" (at least 1 min; hours as "1 h 5 min", as TimeEstimate writes them).
    static func took(seconds: Double) -> String {
        let minutes = max(1, Int(saturating: (seconds / 60).rounded()))
        if minutes < 60 { return "Took \(minutes) min" }
        let rest = minutes % 60
        return rest == 0 ? "Took \(minutes / 60) h" : "Took \(minutes / 60) h \(rest) min"
    }
}

// MARK: - The status block, sentences and button

/// The one button of an Import screen (spec 1.5).
enum ImportSlotAction: Equatable {
    case pause
    case resume
    /// Stopped: imports the rest (resumes the session).
    case importRemaining(Int)
    case resumeLater
    case readAgain
    case tryAgain(photos: Int)
    case done
    case openSettings
    /// After an import: review (cull) the photos it just added.
    case review(photos: Int)
    /// Finish screen: another card's import is waiting.
    case resumeOther(card: String, sessionID: String)
    /// Different card connected: start a new import from this one.
    case openThisCard(String)
    /// Pairs whose RAW check is pending: check them now.
    case checkRAWs(pairs: Int)
    /// Pairs in Photos whose RAW could not be confirmed: ask Photos again.
    case checkRAWsAgain(pairs: Int)
    /// The same pairs: save their originals (kept in this app) to Files.
    case exportOriginals(pairs: Int)

    var label: String {
        switch self {
        case .pause: return "Pause"
        case .resume: return "Resume"
        case .importRemaining(let n): return n == 1 ? "Import 1 Photo" : "Import \(n.formatted()) Photos"
        case .resumeLater: return "Resume Later"
        case .readAgain: return "Try Again"
        case .tryAgain(let n): return n == 1 ? "Try 1 Photo Again" : "Try \(n.formatted()) Photos Again"
        case .done: return "Done"
        case .openSettings: return "Open Settings"
        case .review(let n): return n == 1 ? "Review 1 Photo" : "Review \(n.formatted()) Photos"
        case .resumeOther(let card, _): return "Resume \(card)"
        case .openThisCard(let card): return "Open \(card)"
        case .checkRAWs: return "Check RAWs Now"
        case .checkRAWsAgain: return "Check RAWs Again"
        case .exportOriginals: return "Export Originals to Files\u{2026}"
        }
    }

    /// Secondary weight (Pause, Resume Later, Export); the others are primary. Done is the primary
    /// button of a finished import.
    var isSecondary: Bool {
        switch self {
        case .pause, .resumeLater, .exportOriginals: return true
        default: return false
        }
    }

    var symbol: String? {
        switch self {
        case .pause: return "pause.fill"
        case .readAgain, .tryAgain: return "arrow.clockwise"
        default: return nil
        }
    }
}

struct ImportStatusBlock: Equatable {
    var status: StatusKind
    var word: String
    var step: String?
    var title: String
    var count: String?
    /// 0...1; nil: no bar.
    var fraction: Double?
    var line: String?
    /// Check line under the block ("All originals are copied. Check the card before you format it.").
    var cardDoneLine: String?
    /// What happened, what is safe, what to do (each optional, in that order).
    var sentences: [String]
    var button: ImportSlotAction?
    /// A plain text button under the button (Different Card: "Resume Later").
    var secondaryButton: ImportSlotAction? = nil
    /// Figures under the sentences (spec 2.7, 2.9: storage, why nothing was imported, the cards).
    var lists: [ImportFigureList] = []
    /// Replaces `cardDoneLine` whenever some photo of this card still exists only on it: "Keep the
    /// card: 188 photos are only on it." Never a green check.
    var cardKeepLine: String? = nil
    /// The card is read and shows none of the photos this import still needs (formatted or a
    /// different card): the screen must not also say they are "still on" or "only on" the card.
    var cardShowsNone = false

    /// One VoiceOver element: "Importing, step 1 of 2, Reading Card A, 412 of 732, About 6 min left".
    var accessibilityLabel: String {
        ([word] + [step, title, count, line].compactMap { $0 }).joined(separator: ", ")
    }
}

/// A titled list of figures under the status (label, value, optional footnote; flagged rows carry the
/// Needs You icon).
struct ImportFigureList: Equatable {
    struct Row: Equatable {
        var label: String
        var value: String
        var footnote: String? = nil
        var flagged = false
        var bold = false
    }

    var title: String
    var rows: [Row]
}

/// Why nothing (or not everything) on the card was imported (spec 2.9), counted when the import starts.
struct ImportExclusions: Equatable {
    var alreadyInPhotos = 0
    /// Photos rejected in Cull earlier, left out unless Import Rejected Too is on.
    var rejectedEarlier = 0
    /// Videos left out because Include Videos is off.
    var videosNotIncluded = 0
    /// RAW files left out by JPEG Only (files).
    var rawNotIncluded = 0
    /// JPEG files left out by RAW Only (files).
    var jpegNotIncluded = 0
    /// Photos whose presence in Photos could not be checked (add-only or limited access).
    var couldntCheck = 0
    /// Files on the card that could not be read.
    var unreadable = 0

    var unresolved: Int { couldntCheck + unreadable }
}

/// Everything the block depends on, as plain values (built by the model; tests build it directly).
struct ImportStatusInput: Equatable {
    enum Stage: Equatable {
        /// Nothing is happening on this card.
        case idle
        /// The card is being checked before an unfinished import goes on.
        case checking
        case running
        /// The last run on this card ended (its result).
        case ended
        /// An unfinished import of this card, not running (from this launch or an earlier one).
        case unfinished
    }

    enum PauseCause: Equatable {
        case you, iOS, appClosed, disconnected, storage(needed: Int64?, free: Int64?), photosAccess, folderAccess
        /// The run stopped before the end for another reason (the app was not closed): the import could
        /// not save its progress, or it was cancelled without a request.
        case stopped
        /// The run ended with photos the card's listing did not show (they stay to do).
        case notListed
        /// Nothing went wrong, but photos already copied to this device are still to be added to
        /// Photos (no card needed).
        case waiting
    }

    var cardName: String
    var stage: Stage = .idle
    /// Total photos (units) of the session, and how many are in Photos (done or already there).
    var total = 0
    var added = 0
    /// Photos copied off the card (step 1).
    var copied = 0
    /// Files of the session and files copied off the card (Details counts files: a pair is 2).
    var filesTotal = 0
    var filesCopied = 0
    /// Every original of this import is off the card.
    var cardFinished = false
    /// The run only adds files already copied off the card (no card needed).
    var stagedOnly = false
    var bytesDone: Int64 = 0
    var bytesTotal: Int64 = 0
    var timeLine: String?
    /// The import was ended with End Import… (not resumed by itself).
    var ended = false
    var pauseCause: PauseCause?
    /// iOS paused the run while the phone was locked (from the run's own facts).
    var pausedWhileLocked = false
    /// The result of the last run (when stage is .ended).
    var newlyAdded = 0
    var alreadyInPhotos = 0
    var failed = 0
    var tookSeconds: Double?
    /// Of `newlyAdded`, how many are videos (never called photos).
    var newlyAddedVideos = 0
    /// Could not read the card at all.
    var listFailure: String?
    /// The session's card is the one connected now.
    var cardConnected = true
    /// Why things were left out (Nothing New and its Needs You form).
    var exclusions: ImportExclusions?
    /// Not Enough Storage figures: what the photos left need, and working space.
    var storageRemaining: Int64?
    var storageWorking: Int64?
    /// Another card's unfinished import waits while this card is connected (spec 2.7, `14`).
    var otherCard: OtherCard?

    struct OtherCard: Equatable {
        var name: String
        var added: Int
        var left: Int
    }
    /// Pairs in Photos whose RAW check has not run yet (counted in `added`, not in `newlyAdded`).
    var rawCheckPending = 0
    /// Pairs in Photos (counted in `added`) whose RAW Photos did not confirm after repeated checks. Their
    /// originals are kept in this app.
    var rawUnconfirmed = 0
    /// Photos that genuinely still need the card (no copy on this device), when known. The "not found
    /// on the card" screen is only for these, with their true count.
    var needCard: Int?
    /// Of `failed`, the photos whose copy is kept in this app.
    var failedKept = 0
    /// Photos that exist only on this card, over EVERY session of the card (`CardRemovalSafety`). While
    /// it is above 0 no line says the card can be removed.
    var cardNeeded = 0
    /// The card is open, fully read, and shows none of the photos that are left (formatted or swapped).
    var cardShowsNone = false
    /// Files on this card that no import of it took and no import record covers (left out by the
    /// options, rejected in Cull, not selected, only matched in Photos by name). While above 0 no line
    /// says the card can be removed.
    var notImported = 0
    /// The card's listing was cut short (a slow camera): how much of it was read, in percent. While
    /// set, no line says the card can be removed.
    var incompleteListing: Int? = nil
    /// While running: what leaving the app does (`LeaveAppPolicy`); nil shows nothing.
    var leaveAppLine: String? = nil
    /// Of `newlyAdded`, photos whose "already imported" record could not be written yet (never Done).
    var notRecorded = 0
}

enum ImportStatusWording {
    /// The status block. The single guard of the card-removal claim lives here: whatever the block
    /// below says, no "you can remove the card" or green check survives while any photo of this
    /// card (any session) exists only on it.
    static func block(_ input: ImportStatusInput) -> ImportStatusBlock? {
        guard var block = unguardedBlock(input) else { return nil }
        let needed = max(input.cardNeeded, input.needCard ?? 0)
        if needed > 0, block.cardDoneLine != nil {
            block.cardDoneLine = nil
            block.cardKeepLine = block.status == .running ? CardRemovalWording.stepTwoLine(needed)
                                                           : CardRemovalWording.keepLine(needed)
        } else if let incomplete = input.incompleteListing, block.cardDoneLine != nil {
            block.cardDoneLine = nil
            block.cardKeepLine = CardRemovalWording.incompleteListingLine(incomplete)
        } else if input.notImported > 0, block.cardDoneLine != nil {
            // This import is copied, but the card holds files no import took: never a green check.
            block.cardDoneLine = nil
            block.cardKeepLine = CardRemovalWording.notImportedLine(input.notImported)
        }
        return block
    }

    private static func unguardedBlock(_ input: ImportStatusInput) -> ImportStatusBlock? {
        let card = NameInText.quoted(input.cardName)
        let left = max(0, input.total - input.added)
        let fraction = input.total > 0 ? Double(input.added) / Double(input.total) : nil
        // Only photos that really need the card are "still on" it: those already copied to this
        // device, and those that failed with a copy kept here, are not.
        let onCard = min(left, input.needCard ?? left)
        let inPhotos = inPhotosLine(input.added)
        let safe = inPhotos
            + (onCard > 0 ? " The other \(onCard.formatted()) \(onCard == 1 ? "is" : "are") still on \(card)." : "")

        if input.listFailure != nil, input.stage != .running {
            return ImportStatusBlock(status: .couldnt, word: "Couldn\u{2019}t Read \(card)", step: nil,
                                     title: "The card stopped responding", count: nil, fraction: nil, line: nil,
                                     cardDoneLine: nil,
                                     sentences: { let error = PlainError.couldntReadCard(card)
                                                  return [error.whatHappened, error.whatIsSafe, error.whatToDo] }(),
                                     button: .readAgain)
        }

        switch input.stage {
        case .idle:
            if let other = input.otherCard {
                return ImportStatusBlock(status: .needsYou, word: "Needs You", step: nil, title: "Different card connected",
                                         count: nil, fraction: nil, line: nil, cardDoneLine: nil,
                                         sentences: ["This is \(card). The unfinished import is from \(NameInText.quoted(other.name)).",
                                                     "\(ImportCountWording.photos(other.added).capitalizedFirst) from \(NameInText.quoted(other.name)) \(other.added == 1 ? "is" : "are") in Photos. Nothing on \(card) was changed.",
                                                     "Connect \(NameInText.quoted(other.name)) to import its remaining \(other.left.formatted()), or tap \(ImportSlotAction.openThisCard(input.cardName).label) to start a new import."],
                                         // A button's label carries the name without quotes.
                                         button: .openThisCard(input.cardName), secondaryButton: .resumeLater,
                                         lists: [ImportFigureList(title: "Cards", rows: [
                                            .init(label: other.name, value: "\(ImportCountWording.photos(other.left)) left", footnote: "Not connected"),
                                            .init(label: input.cardName, value: "", footnote: "Connected")])])
            }
            return nil

        case .checking:
            return ImportStatusBlock(status: .preparing, word: "Preparing", step: nil, title: "Checking \(card)\u{2026}",
                                     count: "\(input.added.formatted()) of \(input.total.formatted())", fraction: fraction,
                                     line: "Comparing the card with the \(ImportCountWording.photos(input.added)) in Photos",
                                     cardDoneLine: nil,
                                     sentences: ["\(card) is connected again.",
                                                 "When the check is finished, the import continues with the remaining \(left.formatted())."],
                                     button: .pause)

        case .running:
            let stepTwo = input.cardFinished || input.stagedOnly
            let count = stepTwo ? input.added : input.copied
            // One count drives both the number and the bar, so they always agree.
            let shown = min(count, input.total)
            let countFraction: Double? = input.total > 0 ? Double(shown) / Double(input.total) : nil
            return ImportStatusBlock(status: .running, word: "Importing", step: stepTwo ? "Step 2 of 2" : "Step 1 of 2",
                                     title: stepTwo ? "Finishing in Photos" : "Reading \(card)",
                                     count: "\(shown.formatted()) of \(input.total.formatted())",
                                     fraction: countFraction.map { min(1, max(0, $0)) },
                                     line: input.timeLine ?? "Estimating\u{2026}",
                                     cardDoneLine: stepTwo ? CardRemovalWording.unplugLine : nil,
                                     sentences: (input.rawCheckPending > 0 ? [rawCheckingLine(input.rawCheckPending)] : [])
                                        + (input.leaveAppLine.map { [$0] } ?? []),
                                     button: .pause)

        case .unfinished, .ended:
            if left == 0, input.rawUnconfirmed > 0, input.failed == 0 {
                return rawUnconfirmedBlock(input)
            }
            if input.stage == .ended && left == 0 {
                return finished(input)
            }
            let at = "\(input.added.formatted()) of \(input.total.formatted())"
            if input.ended {
                return ImportStatusBlock(status: .stopped, word: "Stopped", step: nil, title: "Import ended at \(at)", count: nil,
                                         fraction: fraction, line: nil, cardDoneLine: nil,
                                         sentences: ["You ended this import.",
                                                     "\(ImportCountWording.photos(input.added).capitalizedFirst) \(input.added == 1 ? "is" : "are") in Photos. The other \(left.formatted()) \(left == 1 ? "is" : "are") still on \(card) and \(left == 1 ? "was" : "were") not imported.",
                                                     "To bring them in, tap \(ImportSlotAction.importRemaining(left).label)."],
                                         button: .importRemaining(left))
            }
            let calm = input.pauseCause == nil || input.pauseCause == .appClosed || input.pauseCause == .stopped
                || input.pauseCause == .waiting
            if input.failed > 0, input.newlyAdded > 0 || input.added > 0, calm,
               input.stage == .ended || input.pauseCause == nil || input.failedKept > 0 {
                let addedTotal = input.added
                let kept = input.failedKept >= input.failed
                return ImportStatusBlock(status: .partlyDone, word: "Partly Done", step: nil,
                                         title: "\(addedTotal.formatted()) of \(input.total.formatted()) photos added", count: nil,
                                         fraction: fraction, line: nil, cardDoneLine: nil,
                                         sentences: ["\(ImportCountWording.photos(input.failed).capitalizedFirst) could not be added to Photos.",
                                                     kept ? "A copy of each is kept in this app, and the originals are still on \(card)."
                                                          : "Their originals are still on \(card). Keep the card.",
                                                     "Tap \(ImportSlotAction.tryAgain(photos: input.failed).label)."],
                                         button: .tryAgain(photos: input.failed))
            }
            switch input.pauseCause ?? .appClosed {
            case .disconnected:
                return ImportStatusBlock(status: .needsYou, word: "Needs You", step: nil, title: "Reconnect \(card)", count: nil,
                                         fraction: fraction, line: nil, cardDoneLine: nil,
                                         sentences: ["\(card) was disconnected at \(at).",
                                                     "\(ImportCountWording.photos(input.added).capitalizedFirst) \(input.added == 1 ? "is" : "are") in Photos.",
                                                     "Reconnect the card to import the remaining \(left.formatted())."],
                                         button: input.cardConnected ? .resume : .resumeLater)
            case .storage(let needed, let free):
                var toFree = "Free up space on this \(DeviceWords.word), then tap Resume."
                var lists: [ImportFigureList] = []
                let need = needed ?? input.storageRemaining.map { $0 + (input.storageWorking ?? 0) }
                if let need, let free, need > free {
                    toFree = "Free up at least \(ImportFormat.bytes(need - free)) on this \(DeviceWords.word), then tap Resume."
                    var rows: [ImportFigureList.Row] = []
                    if let remaining = input.storageRemaining {
                        rows.append(.init(label: "Remaining \(left.formatted()) \(left == 1 ? "Photo" : "Photos")", value: ImportFormat.bytes(remaining)))
                    }
                    if let working = input.storageWorking, working > 0 {
                        rows.append(.init(label: "Working Space", value: ImportFormat.bytes(working),
                                          footnote: "Used while photos are added, then freed"))
                    }
                    rows.append(.init(label: "Available Storage", value: ImportFormat.bytes(free)))
                    rows.append(.init(label: "Free Up at Least", value: ImportFormat.bytes(need - free), bold: true))
                    lists = [ImportFigureList(title: "Storage on This \(DeviceWords.word)", rows: rows)]
                }
                return ImportStatusBlock(status: .needsYou, word: "Needs You", step: nil, title: "Not enough storage", count: nil,
                                         fraction: fraction, line: nil, cardDoneLine: nil,
                                         sentences: ["The import stopped at \(at).", safe, toFree],
                                         button: .resume, lists: lists)
            case .photosAccess:
                return ImportStatusBlock(status: .needsYou, word: "Needs You", step: nil, title: "Allow access to Photos", count: nil,
                                         fraction: fraction, line: nil, cardDoneLine: nil,
                                         sentences: ["The import stopped at \(at) because this app can no longer add to Photos.",
                                                     "\(ImportCountWording.photos(input.added).capitalizedFirst) \(input.added == 1 ? "is" : "are") in Photos.",
                                                     "Allow access in Settings, then tap Resume here."],
                                         button: .openSettings)
            case .folderAccess:
                return ImportStatusBlock(status: .needsYou, word: "Needs You", step: nil, title: "The app lost access to \(card)", count: nil,
                                         fraction: fraction, line: nil, cardDoneLine: nil,
                                         sentences: ["The import stopped at \(at).", safe,
                                                     "Open the card again with Browse Files, then tap Resume."],
                                         button: .resume)
            case .notListed:
                if let incomplete = input.incompleteListing {
                    // The card's list was cut short: the photos may be in the part not read. Never "not found".
                    let percent = max(0, min(99, incomplete))
                    return ImportStatusBlock(status: .needsYou, word: "Needs You", step: nil,
                                             title: incomplete < 0 ? "Only part of \(card) read" : "Only \(percent)% of \(card) read", count: nil,
                                             fraction: fraction, line: nil, cardDoneLine: nil,
                                             sentences: ["The list of files on \(card) is incomplete: \(ImportCountWording.photos(onCard)) of this import \(onCard == 1 ? "was" : "were") not in the part read.",
                                                         safe,
                                                         "Tap Try Again to read the card again."],
                                             button: .readAgain)
                }
                var notFound: [String] = ["\(card) did not show \(onCard.formatted()) of the photos of this import."]
                if input.cardShowsNone {
                    // A card that shows none of what is left may have been formatted or swapped: say only
                    // that, never also that the photos are "still on" it.
                    notFound.append(CardRemovalWording.cardShowsNone)
                    notFound.append(inPhotos)
                } else {
                    notFound.append(safe)
                }
                notFound.append("Check that this is the right card, then tap Try Again to read it again.")
                var block = ImportStatusBlock(status: .needsYou, word: "Needs You", step: nil,
                                              title: "\(ImportCountWording.photos(onCard).capitalizedFirst) not found on \(card)", count: nil,
                                              fraction: fraction, line: nil, cardDoneLine: nil,
                                              sentences: notFound,
                                              button: .readAgain)
                block.cardShowsNone = input.cardShowsNone
                return block
            case .you, .iOS, .appClosed, .stopped, .waiting:
                let first: String
                switch input.pauseCause ?? .appClosed {
                case .you: first = "You paused this import."
                // iOS ends an app's background time for many reasons (locking is only one): say what is known.
                case .iOS: first = input.pausedWhileLocked ? ImportPauseWording.locked : ImportPauseWording.background
                case .waiting: first = "Some photos are copied to this \(DeviceWords.word) and still to be added to Photos."
                case .stopped: first = "The import stopped before the end."
                default: first = "The app was closed during this import."
                }
                let next = input.cardConnected || left == 0 || onCard == 0
                    ? "Tap Resume to import the remaining \(left.formatted())."
                    : "Connect \(card), then tap Resume to import the remaining \(left.formatted())."
                return ImportStatusBlock(status: .paused, word: "Paused", step: nil, title: "\(at) imported", count: nil,
                                         fraction: fraction, line: nil, cardDoneLine: nil,
                                         sentences: [first, safe, next], button: .resume)
            }
        }
    }

    /// "709 photos are in Photos." / "None of these photos are in Photos yet." (never "0 photos are").
    static func inPhotosLine(_ added: Int) -> String {
        added == 0 ? "None of these photos are in Photos yet."
                   : "\(ImportCountWording.photos(added).capitalizedFirst) \(added == 1 ? "is" : "are") in Photos."
    }

    /// While the import runs: "Checking RAWs: 12 pairs".
    static func rawCheckingLine(_ pairs: Int) -> String {
        "Checking RAWs: \(pairs == 1 ? "1 pair" : "\(pairs.formatted()) pairs")"
    }

    /// After it: the pairs whose RAW Photos has not confirmed yet, and what that means.
    static func rawPendingSentences(_ pairs: Int) -> [String] {
        ["\(pairs == 1 ? "1 pair" : "\(pairs.formatted()) pairs"): RAW check pending",
         "\(pairs == 1 ? "It is" : "They are") in Photos. The app checks that each RAW file is there when it can; until then their copies stay on this \(DeviceWords.word) and Check Before Formatting does not count them as verified."]
    }

    /// Everything is in Photos, but for some pairs the RAW could not be confirmed.
    static func rawUnconfirmedSentences(_ pairs: Int) -> [String] {
        ["\(ImportCountWording.photos(pairs).capitalizedFirst) \(pairs == 1 ? "is" : "are") in Photos, but the RAW could not be confirmed. "
            + "Their originals are kept in this app.",
         "Nothing was added a second time and nothing was deleted from the card or from Photos. "
            + "Tap Check RAWs Again to ask Photos again, or export the originals to Files."]
    }

    private static func rawUnconfirmedBlock(_ input: ImportStatusInput) -> ImportStatusBlock {
        ImportStatusBlock(status: .needsYou, word: "Needs You", step: nil,
                          title: "\(input.added.formatted()) of \(input.total.formatted()) photos in Photos", count: nil,
                          fraction: 1, line: nil, cardDoneLine: CardRemovalWording.copiedLine,
                          sentences: rawUnconfirmedSentences(input.rawUnconfirmed),
                          button: .checkRAWsAgain(pairs: input.rawUnconfirmed),
                          secondaryButton: .exportOriginals(pairs: input.rawUnconfirmed))
    }

    /// A run that left nothing to do: Done (something added), Partly Done, or Nothing New.
    private static func finished(_ input: ImportStatusInput) -> ImportStatusBlock {
        let card = NameInText.quoted(input.cardName)
        if input.rawUnconfirmed > 0, input.failed == 0 { return rawUnconfirmedBlock(input) }
        if input.failed > 0 {
            return ImportStatusBlock(status: .partlyDone, word: "Partly Done", step: nil,
                                     title: "\(input.newlyAdded.formatted()) of \((input.newlyAdded + input.failed).formatted()) photos added",
                                     count: nil, fraction: Double(input.newlyAdded) / Double(max(1, input.newlyAdded + input.failed)),
                                     line: nil, cardDoneLine: nil,
                                     sentences: ["\(ImportCountWording.photos(input.failed).capitalizedFirst) could not be added to Photos.",
                                                 "Their originals are still on \(card). Keep the card.",
                                                 "Tap \(ImportSlotAction.tryAgain(photos: input.failed).label)."],
                                     button: .tryAgain(photos: input.failed))
        }
        if input.newlyAdded + input.rawCheckPending > 0 {
            let added = input.newlyAdded + input.rawCheckPending
            let videos = min(input.newlyAddedVideos, added)
            let photos = added - videos
            // Done is the button; reviewing the photos just added is offered next to it (never for
            // videos only). A RAW check that is still to run comes first.
            let secondary: ImportSlotAction? = input.rawCheckPending > 0 ? .checkRAWs(pairs: input.rawCheckPending)
                : (photos > 0 ? .review(photos: photos) : nil)
            if input.notRecorded > 0 {
                // In Photos, but the record that keeps them from being imported again is not written yet.
                let notRecorded = min(input.notRecorded, added)
                return ImportStatusBlock(status: .needsYou, word: "Needs You", step: nil,
                                         title: "\(ImportCountWording.photosAndVideos(photos: photos, videos: videos)) added, not all recorded",
                                         count: nil, fraction: 1, line: input.tookSeconds.map(ImportTimeLeft.took(seconds:)),
                                         cardDoneLine: CardRemovalWording.copiedLine,
                                         sentences: ["\(ImportCountWording.photos(notRecorded).capitalizedFirst) \(notRecorded == 1 ? "is" : "are") in Photos, but this app could not save its record that \(notRecorded == 1 ? "it was" : "they were") imported.",
                                                     "Nothing will be added twice: the app saves the record as soon as it can.",
                                                     "If this \(DeviceWords.word) is low on storage, free up some space."],
                                         button: .done, secondaryButton: photos > 0 ? .review(photos: photos) : nil)
            }
            return ImportStatusBlock(status: .done, word: "Done", step: nil,
                                     title: "\(ImportCountWording.photosAndVideos(photos: photos, videos: videos)) added", count: nil, fraction: 1,
                                     line: input.tookSeconds.map(ImportTimeLeft.took(seconds:)),
                                     cardDoneLine: CardRemovalWording.copiedLine,
                                     sentences: input.rawCheckPending > 0 ? rawPendingSentences(input.rawCheckPending) : [],
                                     button: .done,
                                     secondaryButton: secondary)
        }
        let exclusions = input.exclusions ?? ImportExclusions(alreadyInPhotos: input.alreadyInPhotos)
        let why = whyNothing(exclusions)
        if let incomplete = input.incompleteListing {
            // The card's list was cut short: the part never read may hold new photos. Never "Nothing new".
            let percent = max(0, min(99, incomplete))
            return ImportStatusBlock(status: .needsYou, word: "Needs You", step: nil,
                                     title: incomplete < 0 ? "Only part of \(card) read" : "Only \(percent)% of \(card) read", count: nil,
                                     fraction: nil, line: nil, cardDoneLine: nil,
                                     sentences: ["Nothing was added to Photos.",
                                                 "The list of files on \(card) is incomplete, so photos in the part not read were not checked.",
                                                 "Tap Try Again to read the card again."],
                                     button: .readAgain,
                                     lists: why.rows.isEmpty ? [] : [why])
        }
        if exclusions.unresolved > 0 {
            // Anything the app could not resolve turns the result into Needs You (spec 2.9, `19`).
            var reasons: [String] = []
            if exclusions.couldntCheck > 0 {
                reasons.append("This app can\u{2019}t read your whole Photos library, so it couldn\u{2019}t tell whether \(ImportCountWording.photos(exclusions.couldntCheck)) \(exclusions.couldntCheck == 1 ? "is" : "are") already there.")
            }
            if exclusions.unreadable > 0 {
                reasons.append("\(exclusions.unreadable == 1 ? "1 folder or file" : "\(exclusions.unreadable.formatted()) folders or files") on the card can\u{2019}t be read, so the card may hold more than was checked.")
            }
            let next = exclusions.couldntCheck > 0
                ? "Allow full access to Photos in Settings, then check the card again."
                : "Disconnect the reader, connect it again, then check the card again."
            return ImportStatusBlock(status: .needsYou, word: "Needs You", step: nil,
                                     title: "Nothing added, \(exclusions.unresolved.formatted()) not checked", count: nil,
                                     fraction: nil, line: nil, cardDoneLine: nil,
                                     sentences: ["Nothing was added to Photos.", reasons.joined(separator: " "), next],
                                     button: exclusions.couldntCheck > 0 ? .openSettings : .readAgain,
                                     lists: why.rows.isEmpty ? [] : [ImportFigureList(title: "What Happened to Each Group", rows: why.rows)])
        }
        return ImportStatusBlock(status: .nothingNew, word: "Nothing New", step: nil, title: "Nothing new on \(card)", count: nil,
                                 fraction: nil, line: nil, cardDoneLine: nil,
                                 sentences: ["Nothing was added to Photos."], button: .done,
                                 lists: why.rows.isEmpty ? [] : [why])
    }

    /// "Why Nothing Was Imported": one row per group with a count above 0 (spec 2.9).
    static func whyNothing(_ e: ImportExclusions) -> ImportFigureList {
        var rows: [ImportFigureList.Row] = []
        if e.alreadyInPhotos > 0 { rows.append(.init(label: "Already in Photos", value: ImportCountWording.photos(e.alreadyInPhotos))) }
        if e.rejectedEarlier > 0 {
            rows.append(.init(label: "Rejected Earlier", value: ImportCountWording.photos(e.rejectedEarlier), footnote: "Rejected in Cull; still on the card"))
        }
        if e.videosNotIncluded > 0 {
            rows.append(.init(label: "Videos Not Included", value: ImportCountWording.videos(e.videosNotIncluded), footnote: "Include Videos is off"))
        }
        if e.rawNotIncluded > 0 {
            rows.append(.init(label: "RAW Not Included", value: ImportCountWording.files(e.rawNotIncluded), footnote: "RAW + JPEG is set to JPEG Only"))
        }
        if e.jpegNotIncluded > 0 {
            rows.append(.init(label: "JPEG Not Included", value: ImportCountWording.files(e.jpegNotIncluded), footnote: "RAW + JPEG is set to RAW Only"))
        }
        if e.unreadable > 0 {
            rows.append(.init(label: "Can\u{2019}t Be Read", value: e.unreadable == 1 ? "1 folder or file" : "\(e.unreadable.formatted()) folders or files",
                              flagged: true))
        }
        if e.couldntCheck > 0 {
            rows.append(.init(label: "Couldn\u{2019}t Check", value: ImportCountWording.photos(e.couldntCheck), footnote: "Can\u{2019}t read all of Photos", flagged: true))
        }
        return ImportFigureList(title: "Why Nothing Was Imported", rows: rows)
    }


    /// The pause cause of a finished run (nil: it did not pause).
    static func pauseCause(_ reason: ImportStopReason?, needed: Int64? = nil, free: Int64? = nil) -> ImportStatusInput.PauseCause? {
        switch reason {
        case nil: return nil
        case .userStopped?: return .you
        case .systemPaused?: return .iOS
        case .appEnded?: return .appClosed
        case .interrupted?: return .stopped
        case .sourceDisconnected?: return .disconnected
        case .storageFull?: return .storage(needed: needed, free: free)
        case .photosAccess?: return .photosAccess
        case .folderAccess?: return .folderAccess
        }
    }
}

// MARK: - Pause wording

enum ImportPauseWording {
    /// iOS ended the app's background time. Never "when the iPhone locked": that is not known.
    static let background = "The import paused while the app was in the background."
    /// The run's own facts say the phone was locked when iOS paused it.
    static let locked = "The import paused while the phone was locked. It continues when you come back to the app."
}

// MARK: - End Import confirmation (spec 1.5)

enum ImportEndWording {
    static let title = "End this import?"

    static func message(added: Int, left: Int, cardName: String) -> String {
        let kept: String
        switch added {
        case 0: kept = "Nothing from this import is in Photos yet."
        case 1: kept = "1 photo stays in Photos."
        default: kept = "\(ImportCountWording.photos(added)) stay in Photos."
        }
        switch left {
        case 0: return kept
        case 1: return kept + (added == 0 ? " The 1 photo left stays" : " The other 1 stays") + " on \(NameInText.quoted(cardName)) and is not imported."
        default: return kept + (added == 0 ? " All \(left.formatted())" : " The other \(left.formatted())") + " stay on \(NameInText.quoted(cardName)) and are not imported."
        }
    }
}

// MARK: - Pause and End marks

/// Which unfinished imports the person paused or ended (kept across launches): those are never
/// continued by the app on its own; Resume or "Import N Photos" clears the mark.
final class ImportSessionMarks {
    enum Mark: String, Codable { case paused, ended }

    static let key = "importer.sessionMarks"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private var all: [String: Mark] {
        get {
            guard let data = defaults.data(forKey: Self.key),
                  let map = try? JSONDecoder().decode([String: Mark].self, from: data) else { return [:] }
            return map
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: Self.key) }
        }
    }

    func mark(for sessionID: String) -> Mark? { all[sessionID] }

    func set(_ mark: Mark?, for sessionID: String) {
        var map = all
        map[sessionID] = mark
        all = map
    }

    /// Drops marks of sessions that no longer exist.
    func prune(keeping sessionIDs: Set<String>) {
        all = all.filter { sessionIDs.contains($0.key) }
    }
}

// MARK: - Import root (spec 2.1)

struct ImportInProgressRow: Identifiable, Equatable {
    var id: String
    var sourceID: String
    var name: String
    var status: StatusKind
    var word: String
    var detail: String
    /// The card is connected (its screen can be opened).
    var canOpen: Bool
    /// "Keep the card: 188 photos are only on it." while any session of the card needs it.
    var cardWarning: String? = nil
}

enum ImportRootAction: Equatable {
    case resume(card: String, sessionID: String)
    /// Photos and videos to import.
    case importNew(photos: Int, videos: Int)

    var label: String {
        switch self {
        case .resume(let card, _): return "Resume \(card)"
        case .importNew(let photos, let videos): return ImportCountWording.importButton(photos: photos, videos: videos)
        }
    }

    /// Resume {card} (something in progress needs it) > Import {n} Photos (one card with new photos) > none.
    static func choose(isImporting: Bool, resumable: (card: String, sessionID: String)?, newPhotos: Int?,
                       newVideos: Int = 0) -> ImportRootAction? {
        guard !isImporting else { return nil }
        if let resumable { return .resume(card: resumable.card, sessionID: resumable.sessionID) }
        if let newPhotos, newPhotos > 0 {
            let videos = min(max(0, newVideos), newPhotos)
            return .importNew(photos: newPhotos - videos, videos: videos)
        }
        return nil
    }
}

enum ImportRecentWording {
    /// Imports that ended today or yesterday, newest first.
    static func recent(_ history: [ImportHistoryEntry], now: Date, calendar: Calendar = .current) -> [ImportHistoryEntry] {
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) else { return [] }
        return history.filter { $0.endedAt >= yesterday && $0.endedAt <= now.addingTimeInterval(60) }
            .sorted { $0.endedAt > $1.endedAt }
    }

    /// Items added today, over every import.
    static func addedToday(_ history: [ImportHistoryEntry], now: Date, calendar: Calendar = .current) -> Int {
        history.filter { calendar.isDate($0.endedAt, inSameDayAs: now) }.reduce(0) { $0 + $1.imported }
    }

    /// "1,148 items added" for today (photos and videos are not told apart in the history).
    static func todayHeadline(_ history: [ImportHistoryEntry], now: Date, calendar: Calendar = .current) -> String? {
        let added = addedToday(history, now: now, calendar: calendar)
        guard added > 0 else { return nil }
        return added == 1 ? "1 item added" : "\(added.formatted()) items added"
    }
}

// MARK: - Today's newest imported photos (the recap strip, spec 2.1)

/// The Photos identifiers of the newest photos imported today (at most 12), for the strip at the
/// head of Recent Imports. Only identifiers are kept, on this device.
final class ImportRecentAssets {
    static let shared = ImportRecentAssets()
    static let key = "importer.recentAssets"

    struct Day: Codable, Equatable {
        var day: String
        var identifiers: [String]
    }

    private let defaults: UserDefaults
    private let calendar: Calendar

    init(defaults: UserDefaults = .standard, calendar: Calendar = .current) {
        self.defaults = defaults
        self.calendar = calendar
    }

    private func dayKey(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }

    /// Today's identifiers, newest first.
    func today(now: Date = Date()) -> [String] {
        guard let data = defaults.data(forKey: Self.key),
              let stored = try? JSONDecoder().decode(Day.self, from: data),
              stored.day == dayKey(now) else { return [] }
        return stored.identifiers
    }

    func add(_ identifiers: [String], now: Date = Date()) {
        guard !identifiers.isEmpty else { return }
        var list = today(now: now)
        list.removeAll { identifiers.contains($0) }
        list = Array((identifiers.reversed() + list).prefix(12))
        if let data = try? JSONEncoder().encode(Day(day: dayKey(now), identifiers: list)) {
            defaults.set(data, forKey: Self.key)
        }
    }

    /// The assets a finished session added.
    func record(_ state: ImportSessionState, now: Date = Date()) {
        let identifiers = state.unitIDs.compactMap { id -> String? in
            if case .done(let asset?) = state.status(of: id) { return asset }
            return nil
        }
        add(Array(identifiers.suffix(12)), now: now)
    }
}

// MARK: - Finish: Next Steps (spec 2.10)

enum ImportNextStep: String, Hashable {
    case backUpOriginals, checkBeforeFormatting, matchLocations, adjustCaptureTime
    /// Fix Times and Add Locations from iPhone photos (first once a camera clock is confirmed).
    case fixTravelTimes
    /// From the outing recap on the done card (never one of the listed steps).
    case openLearn

    var title: String {
        switch self {
        case .openLearn: return LearnOutingRecapWording.openLearn
        case .backUpOriginals: return "Back Up Originals\u{2026}"
        case .checkBeforeFormatting: return "Check Before Formatting"
        case .matchLocations: return "Match Locations"
        case .adjustCaptureTime: return "Adjust Capture Time"
        case .fixTravelTimes: return TravelWording.title
        }
    }

    var subtitle: String? {
        switch self {
        case .backUpOriginals: return "Copy the original files to a drive and verify them"
        case .checkBeforeFormatting: return "Checks which files on the card were imported"
        case .matchLocations: return "From photos taken with this \(DeviceWords.word) at about the same time"
        case .adjustCaptureTime: return "Shift the capture time saved in Photos"
        case .fixTravelTimes: return "Local time and approximate places from \(DeviceWords.word) photos"
        case .openLearn: return nil
        }
    }

    /// The steps that apply: Back Up Originals needs the card opened through Files; Match Locations
    /// and Adjust Capture Time need the photos' identifiers in Photos (Full library access).
    static func steps(cardIsFolder: Bool, canEditPhotos: Bool = false, travelStep: Bool = false) -> [ImportNextStep] {
        var steps: [ImportNextStep] = cardIsFolder ? [.backUpOriginals, .checkBeforeFormatting] : [.checkBeforeFormatting]
        if canEditPhotos && travelStep { steps.insert(.fixTravelTimes, at: 0) }
        if canEditPhotos { steps += [.matchLocations, .adjustCaptureTime] }
        return steps
    }
}

extension PlainError {
    /// The card stopped responding while it was read (spec 2.8).
    static func couldntReadCard(_ card: String) -> PlainError {
        PlainError(whatHappened: "It stopped while it was being checked. No photos were imported.",
                   whatIsSafe: "Nothing on the card or in Photos was changed.",
                   whatToDo: "Disconnect the reader, connect it again, then tap Try Again.",
                   primaryTitle: "Try Again")
    }
}
