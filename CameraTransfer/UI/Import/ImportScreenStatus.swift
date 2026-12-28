import Foundation

// What the Import screen says, as pure functions of the importer's state, so each rule has a test.
// One status at a time: the screen shows the most important one and nothing that contradicts it.

// MARK: - Which status shows

enum ImportTopStatus: Equatable {
    /// An import is running (the compact progress is pinned; the details scroll).
    case running
    /// The last run's result.
    case result
    /// An unfinished import of the open card.
    case unfinished
    /// Imports waiting in line, nothing running.
    case queue
    /// Unfinished imports of other cards.
    case otherUnfinished
    /// A one-off message.
    case message
    /// The camera's clock looks wrong.
    case clockWarning
    case none

    struct Input: Equatable {
        var isImporting = false
        var hasResult = false
        var unfinishedForOpenCard = false
        var hasQueue = false
        var otherUnfinished = 0
        var hasMessage = false
        var hasClockWarning = false
    }

    /// The one status to show, most important first. A message shows on its own only when nothing
    /// else does; otherwise it is a line inside the status card.
    static func choose(_ input: Input) -> ImportTopStatus {
        if input.isImporting { return .running }
        if input.hasResult { return .result }
        if input.unfinishedForOpenCard { return .unfinished }
        if input.hasQueue { return .queue }
        if input.otherUnfinished > 0 { return .otherUnfinished }
        if input.hasMessage { return .message }
        if input.hasClockWarning { return .clockWarning }
        return .none
    }
}

// MARK: - The result of a run

struct ImportResultStatus: Equatable {
    enum Tone: Equatable {
        /// Something was added and nothing went wrong.
        case success
        /// Nothing went wrong, but nothing was added either (never shown as a success).
        case neutral
        /// Something did not go through, or the run stopped early.
        case warning
    }

    var tone: Tone
    /// What happened, in one sentence.
    var title: String
    /// What to do next, when there is something to do.
    var next: String?
    /// Whether "went to: Photos, album …" is shown (only when something went there).
    var showsDestination: Bool
}

enum ImportResultWording {
    /// - Parameters:
    ///   - stillToDo: items of the session that are still not imported after this run.
    ///   - cardConnected: the session's card is connected and open now.
    static func status(_ summary: ImportRunSummary, stillToDo: Int, cardConnected: Bool) -> ImportResultStatus {
        let resumeHint = cardConnected ? "Tap Resume to import them." : "Connect the card, then tap Resume."
        let left = stillToDo > 0 ? "\(photos(stillToDo)) still to import. \(resumeHint)" : nil
        if summary.imported > 0 {
            // `isSuccess` (the engine's rule) and nothing left to do.
            let problems = !summary.isSuccess || stillToDo > 0
            return ImportResultStatus(tone: problems ? .warning : .success, title: summary.line,
                                      next: summary.stopReason == .systemPaused ? nil : left, showsDestination: true)
        }
        // Nothing was added: say why, and what to do.
        // The card is connected but its listing did not have them (`unlistedStayOnCard`: the engine
        // reports that as a disconnection): say what the card shows, not "disconnected".
        if summary.leftOnCard > 0, cardConnected, summary.stopReason == nil || summary.stopReason == .sourceDisconnected {
            let count = max(summary.leftOnCard, stillToDo)
            return ImportResultStatus(tone: .warning,
                                      title: "Nothing was added: the card doesn\u{2019}t show the \(photos(count)) still to import.",
                                      next: "Read the card again. If they still don\u{2019}t show, check that this is the right card.",
                                      showsDestination: false)
        }
        if let reason = summary.stopReason ?? ((summary.cancelled || summary.stopCause != nil) ? .interrupted : nil) {
            switch reason {
            case .userStopped:
                return ImportResultStatus(tone: .warning, title: "You stopped the import before anything was added.",
                                          next: left, showsDestination: false)
            case .systemPaused:
                return ImportResultStatus(tone: .warning, title: "iOS paused the import before anything was added.",
                                          next: "It carries on by itself when you come back to the app.", showsDestination: false)
            case .sourceDisconnected:
                return ImportResultStatus(tone: .warning, title: "The card was disconnected before anything was added.",
                                          next: stillToDo > 0 ? "\(photos(stillToDo)) still to import. Connect the card, then tap Resume." : "Connect the card, then try again.",
                                          showsDestination: false)
            case .storageFull:
                return ImportResultStatus(tone: .warning, title: "Nothing was added: this \(DeviceWords.word) is out of space.",
                                          next: "Free up space, then tap Resume.", showsDestination: false)
            case .photosAccess:
                return ImportResultStatus(tone: .warning, title: "Nothing was added: Photos access is off for this app.",
                                          next: "Turn on Photos access in Settings, then tap Resume.", showsDestination: false)
            case .folderAccess:
                return ImportResultStatus(tone: .warning, title: "Nothing was added: the app lost access to the card.",
                                          next: "Open the card again with Browse Files, then tap Resume.", showsDestination: false)
            case .appEnded, .interrupted:
                return ImportResultStatus(tone: .warning, title: "The import stopped before anything was added.",
                                          next: left ?? "Try the import again.", showsDestination: false)
            }
        }
        if !summary.failed.isEmpty || !summary.skippedForSpace.isEmpty {
            let count = summary.failed.count + summary.skippedForSpace.count
            return ImportResultStatus(tone: .warning, title: "Nothing was added: \(photos(count)) could not be imported.",
                                      next: "See why below, then tap Try Again.", showsDestination: false)
        }
        if summary.leftOnCard > 0 {
            return ImportResultStatus(tone: .warning,
                                      title: "Nothing was added: \(photos(summary.leftOnCard)) \(summary.leftOnCard == 1 ? "is" : "are") still on the card.",
                                      next: resumeHint, showsDestination: false)
        }
        if stillToDo > 0 {
            return ImportResultStatus(tone: .warning,
                                      title: "Nothing was added: the card doesn\u{2019}t show the \(photos(stillToDo)) still to import.",
                                      next: cardConnected ? "Read the card again. If they still don\u{2019}t show, check that this is the right card."
                                                          : "Connect the card, then tap Resume.",
                                      showsDestination: false)
        }
        if summary.skippedAlreadyImported > 0 {
            return ImportResultStatus(tone: .neutral, title: "Nothing new to import: \(photos(summary.skippedAlreadyImported)) \(summary.skippedAlreadyImported == 1 ? "was" : "were") already imported.",
                                      next: nil, showsDestination: false)
        }
        return ImportResultStatus(tone: .neutral, title: "Nothing new to import.", next: nil, showsDestination: false)
    }

    static func photos(_ count: Int) -> String {
        count == 1 ? "1 photo" : "\(count.formatted()) photos"
    }
}

// MARK: - Resume

/// Which of an unfinished import's items Resume can do now.
struct ImportResumePlan: Equatable {
    /// Items Resume can import now (found on the card as read, or already copied to this device).
    var runnable: Int
    /// Items still to do that the card, as read, does not show.
    var missing: Int

    /// From what `ImportResumeUnits.build` found (the one place that decides a resume's units).
    static func make(state: ImportSessionState, built: (units: [ImportUnit], unlisted: [String])) -> ImportResumePlan {
        make(remaining: state.remaining(includingFailed: false), available: Set(built.units.map(\.id)))
    }

    static func make(remaining: [String], available: Set<String>) -> ImportResumePlan {
        let runnable = remaining.filter { available.contains($0) }.count
        return ImportResumePlan(runnable: runnable, missing: remaining.count - runnable)
    }

    enum Action: Equatable {
        /// Start now.
        case run
        /// The card is still being read: start once it is.
        case waitForListing
        /// Nothing can be done with the card as read (never a run that adds nothing).
        case refuse(String)
    }

    func action(isScanning: Bool, sourceName: String) -> Action {
        // The card is still being read: start once it is (the listing may not show them all yet,
        // and the copy should not compete with the reading).
        if isScanning { return .waitForListing }
        if runnable == 0 && missing > 0 {
            return .refuse("\(sourceName) doesn\u{2019}t show the \(ImportResultWording.photos(missing)) still to import. Read the card again. If they still don\u{2019}t show, check that this is the right card.")
        }
        return .run
    }
}

// MARK: - Empty grid

struct ImportEmptyStatus: Equatable {
    enum Action: Equatable {
        case readAgain
        case showImportedBefore
        /// Everything left is a photo rejected in Cull earlier: "Import Rejected Too".
        case showRejectedEarlier
        case none
    }

    var symbol: String
    var title: String
    var message: String?
    var action: Action
}

enum ImportEmptyWording {
    /// - Parameters:
    ///   - listFailure: why the card could not be read, if it could not.
    ///   - found: files found on the card.
    ///   - expectedOnCard: items of an unfinished import of this card that need the card.
    ///   - rejectedEarlier: files left out because they were rejected in Cull earlier.
    ///   - incompletePercent: the listing was cut short (a slow camera): how much of the card was read.
    ///     Nothing is "nothing new" or "no photos" then: the rest of the card was never seen.
    static func status(sourceName: String, listFailure: String?, found: Int, expectedOnCard: Int,
                       rejectedEarlier: Int = 0, incompletePercent: Int? = nil, unreadable: Int = 0) -> ImportEmptyStatus {
        if let listFailure {
            return ImportEmptyStatus(symbol: "exclamationmark.triangle",
                                     title: "Couldn\u{2019}t read \(sourceName)",
                                     message: listFailure + " Check that the card is connected, then try again.",
                                     action: .readAgain)
        }
        if let incompletePercent {
            let read = incompletePercent < 0 ? "Only part of \(sourceName) was read."
                : "Only \(max(0, min(99, incompletePercent)))% of \(sourceName) could be read."
            return ImportEmptyStatus(symbol: "exclamationmark.triangle",
                                     title: "The list of files is incomplete",
                                     message: read + (found == 0 ? " No photos were found in that part." : " Nothing new was found in that part.")
                                        + " Read the card again to see the rest.",
                                     action: .readAgain)
        }
        if unreadable > 0 {
            let what = unreadable == 1 ? "1 folder or file" : "\(unreadable.formatted()) folders or files"
            return ImportEmptyStatus(symbol: "exclamationmark.triangle",
                                     title: "Part of \(sourceName) couldn\u{2019}t be read",
                                     message: "\(what) on it could not be read, so the list may be incomplete. Disconnect the reader, connect it again, then read the card again.",
                                     action: .readAgain)
        }
        if found == 0 && expectedOnCard > 0 {
            return ImportEmptyStatus(symbol: "sdcard",
                                     title: "\(sourceName) shows no photos",
                                     message: "The unfinished import expects \(ImportResultWording.photos(expectedOnCard)) on this card. Read it again. If they still don\u{2019}t show, check that this is the right card.",
                                     action: .readAgain)
        }
        if found == 0 {
            return ImportEmptyStatus(symbol: "photo.on.rectangle",
                                     title: "No photos or videos found",
                                     message: "Nothing on \(NameInText.quoted(sourceName)) looks like a photo, RAW file or video. If that seems wrong, read it again.",
                                     action: .readAgain)
        }
        if rejectedEarlier > 0 {
            let files = rejectedEarlier == 1 ? "1 file" : "\(rejectedEarlier.formatted()) files"
            return ImportEmptyStatus(symbol: "checkmark.circle", title: "Nothing new to import",
                                     message: "The rest of \(sourceName) was imported before, or you rejected it in Cull earlier (\(files)). Rejected photos stay on the card; you can still import them.",
                                     action: .showRejectedEarlier)
        }
        return ImportEmptyStatus(symbol: "checkmark.circle", title: "Nothing new to import",
                                 message: "Everything on \(NameInText.quoted(sourceName)) was imported before.", action: .showImportedBefore)
    }
}

// MARK: - Pinned progress and the listing line

enum ImportPinnedWording {
    /// "Adding to Photos, 298 of 731": one short line for the pinned progress.
    static func title(cardFinished: Bool, done: Int, total: Int) -> String {
        let counts = "\(min(done, total).formatted()) of \(total.formatted())"
        return (cardFinished ? "Adding to Photos, " : "Importing, ") + counts
    }

    /// The time line under it.
    static func timeLine(_ eta: ImportETA?) -> String {
        eta?.overallLine ?? "Working out the time left\u{2026}"
    }

    /// "466.8 MB of 38.94 GB" (the file name goes on its own line).
    static func bytes(done: Int64, total: Int64) -> String {
        "\(ByteText.string(done)) of \(ByteText.string(total))"
    }
}

enum ImportListingWording {
    /// What the reading line says. The source reports files found (>= 0) or, while the camera
    /// builds its catalogue, a percentage as a negative number; 0 is "just started", not "0 files".
    /// `again`: the app is reading the card again by itself (to continue an unfinished import).
    static func line(sourceName: String, count: Int, again: Bool = false) -> String {
        let reading = again ? "Reading \(sourceName) again" : "Reading \(sourceName)"
        if count < 0 { return "\(reading)\u{2026} \(-count)%" }
        if count == 0 { return "\(reading)\u{2026}" }
        return "\(reading)\u{2026} \(count.formatted()) files"
    }

    /// Under the counts once the card is read: why the list may not be the whole card (nil: it is).
    /// Said before anything is imported, not only on the Done screen.
    static func incompleteNote(percent: Int?, unreadable: Int, stopped: Bool = false) -> String? {
        if stopped { return "reading was stopped, so this is only part of the card" }
        if let percent { return "only \(max(0, min(99, percent)))% of the card could be read" }
        if unreadable > 0 {
            return (unreadable == 1 ? "1 folder or file" : "\(unreadable.formatted()) folders or files") + " couldn\u{2019}t be read"
        }
        return nil
    }
}

// MARK: - The Import button

enum ImportButtonWording {
    struct Blocked: Equatable {
        /// What the disabled button says instead of "Import All".
        var label: String
        /// Why, for VoiceOver.
        var hint: String
    }

    /// The card screen's Import button, worded like the Import root's ("Import 46 Photos"): one action,
    /// the same words wherever it shows. `verb` is Import or Queue; `more` adds "…" when options come first.
    /// `videos` of `count` are videos: "Import 40 Photos and 6 Videos" (videos are never called photos).
    static func label(verb: String, count: Int, videos: Int = 0, more: Bool) -> String {
        let videos = min(max(0, videos), count)
        let words = ImportCountWording.importButton(photos: count - videos, videos: videos)
        return verb + String(words.dropFirst("Import".count)) + (more ? "\u{2026}" : "")
    }

    /// Why Import cannot be tapped now, or nil when it can.
    static func blockedReason(isImporting: Bool, wouldQueue: Bool, isScanning: Bool, nothingShown: Bool) -> Blocked? {
        if isImporting && !wouldQueue {
            return Blocked(label: "Importing\u{2026}", hint: "An import is running. You can import more once it has finished.")
        }
        if isScanning {
            return Blocked(label: "Reading Card\u{2026}", hint: "Import is possible once the card has been read.")
        }
        if nothingShown {
            return Blocked(label: "Nothing to Import", hint: "No photos are shown with the current filter.")
        }
        return nil
    }
}


/// Said once after a relaunch when an earlier import's record could not be rebuilt for some items.
enum ImportNotRecordedWording {
    static func afterRelaunch(count: Int, card: String) -> String {
        let items = count == 1 ? "1 item" : "\(count.formatted()) items"
        return "\(items) imported earlier from \(NameInText.quoted(card)) could not be marked as imported. They are in Photos; if the card shows them as new, there is no need to import them again."
    }
}
