import SwiftUI

// The Import screens' status, as pure values (Import spec v2, sections 1.2 to 1.5 and 2.5 to 2.9):
// one status block (status word, step, title, count, bar, one line), up to three sentences in a fixed
// order (what happened, what is safe, what to do) and one button. Every rule has a unit test.

// MARK: - Status model (DESIGN-RULES section 2)

/// One status model for every long operation. Colour is on the icon only; the word is always shown.
enum ImportOperationStatus: String, Equatable, CaseIterable {
    case preparing, running, paused, needsYou, couldnt, partlyDone, done, nothingNew, stopped

    /// The word, unless a state names its own ("Couldn't Read Card A", "Backing Up").
    var defaultWord: String {
        switch self {
        case .preparing: return "Preparing"
        case .running: return "Importing"
        case .paused: return "Paused"
        case .needsYou: return "Needs You"
        case .couldnt: return "Couldn\u{2019}t Finish"
        case .partlyDone: return "Partly Done"
        case .done: return "Done"
        case .nothingNew: return "Nothing New"
        case .stopped: return "Stopped"
        }
    }

    /// SF Symbol; nil for statuses drawn as a progress indicator (preparing, running).
    var symbol: String? {
        switch self {
        case .preparing, .running: return nil
        case .paused: return "pause.circle.fill"
        case .needsYou: return "exclamationmark.circle.fill"
        case .couldnt: return "xmark.circle.fill"
        case .partlyDone: return "circle.lefthalf.filled"
        case .done: return "checkmark.circle.fill"
        case .nothingNew: return "info.circle.fill"
        case .stopped: return "stop.circle.fill"
        }
    }

    enum Tint: Equatable { case accent, green, amber, red, grey }

    /// DESIGN-RULES 9: Needs You and Partly Done amber; Paused, Stopped, Nothing New grey; Couldn't red.
    var tint: Tint {
        switch self {
        case .preparing, .running: return .accent
        case .done: return .green
        case .needsYou, .partlyDone: return .amber
        case .couldnt: return .red
        case .paused, .stopped, .nothingNew: return .grey
        }
    }
}

/// Where the status colours come from. The shared `StatusStyle` (branch app-shell) can replace
/// `ImportStatusStyle` by conforming to this protocol.
protocol OperationStatusStyling {
    static func color(_ tint: ImportOperationStatus.Tint) -> Color
}

enum ImportStatusStyle: OperationStatusStyling {
    static func color(_ tint: ImportOperationStatus.Tint) -> Color {
        switch tint {
        case .accent: return .accentColor
        case .green: return Color(light: 0x248A3D, dark: 0x30D158)
        case .amber: return Color(light: 0xB86A00, dark: 0xFF9F0A)
        case .red: return Color(light: 0xD92D20, dark: 0xFF453A)
        case .grey: return Color(light: 0x6E6E73, dark: 0x98989F)
        }
    }
}

extension Color {
    /// A colour with a light and a dark value (hex RGB).
    init(light: UInt32, dark: UInt32) {
        func rgb(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? rgb(dark) : rgb(light) })
    }
}

/// Where a running operation is reported outside its own screen (the activity pill, a Live Activity).
/// The shared `ActivityCenter` (branch app-shell) can conform; until then nothing listens.
protocol ActivityReporting: AnyObject {
    func report(_ activity: ActivitySnapshot)
    func end(id: String)
}

struct ActivitySnapshot: Equatable {
    var id: String
    var title: String
    var status: ImportOperationStatus
    var word: String
    var step: String?
    var count: String?
    var fraction: Double?
    var line: String?
}

final class NoActivityReporter: ActivityReporting {
    func report(_ activity: ActivitySnapshot) {}
    func end(id: String) {}
}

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
    /// The one time line while running. `seconds` is the estimate for both steps together (nil while
    /// unknown); `elapsed` the run's age; `done` photos handled so far.
    static func line(seconds: Double?, elapsed: Double, done: Int) -> String {
        guard elapsed >= 15, done >= 10, let seconds, seconds.isFinite, seconds >= 0 else { return "Estimating\u{2026}" }
        if seconds < 60 { return "Less than 1 min left" }
        let minutes = Int((seconds / 60).rounded(.up))
        if minutes < 20 { return "About \(minutes) min left" }
        if minutes <= 60 {
            let stepped = Int((Double(minutes) / 5).rounded(.up)) * 5
            return stepped >= 60 ? "About 1 hr left" : "About \(stepped) min left"
        }
        let stepped = Int((Double(minutes) / 10).rounded(.up)) * 10
        let hours = stepped / 60, rest = stepped % 60
        return rest == 0 ? "About \(hours) hr left" : "About \(hours) hr \(rest) min left"
    }

    /// "Took 11 min" (at least 1 min; hours as "1 hr 5 min").
    static func took(seconds: Double) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes < 60 { return "Took \(minutes) min" }
        let rest = minutes % 60
        return rest == 0 ? "Took \(minutes / 60) hr" : "Took \(minutes / 60) hr \(rest) min"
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
    case cull(photos: Int)
    /// Finish screen: another card's import is waiting.
    case resumeOther(card: String, sessionID: String)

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
        case .cull(let n): return n == 1 ? "Cull 1 Photo" : "Cull \(n.formatted()) Photos"
        case .resumeOther(let card, _): return "Resume \(card)"
        }
    }

    /// Secondary weight (Pause, Resume Later, Done); the others are primary.
    var isSecondary: Bool {
        switch self {
        case .pause, .resumeLater, .done: return true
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
    var status: ImportOperationStatus
    var word: String
    var step: String?
    var title: String
    var count: String?
    /// 0...1; nil: no bar.
    var fraction: Double?
    var line: String?
    /// Green check line under the block ("All originals copied. You can remove the card.").
    var cardDoneLine: String?
    /// What happened, what is safe, what to do (each optional, in that order).
    var sentences: [String]
    var button: ImportSlotAction?

    /// One VoiceOver element: "Importing, step 1 of 2, Reading Card A, 412 of 732, About 6 min left".
    var accessibilityLabel: String {
        ([word] + [step, title, count, line].compactMap { $0 }).joined(separator: ", ")
    }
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
        /// The run ended with photos the card's listing did not show (they stay to do).
        case notListed
    }

    var cardName: String
    var stage: Stage = .idle
    /// Total photos (units) of the session, and how many are in Photos (done or already there).
    var total = 0
    var added = 0
    /// Photos copied off the card (step 1).
    var copied = 0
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
    /// The result of the last run (when stage is .ended).
    var newlyAdded = 0
    var alreadyInPhotos = 0
    var failed = 0
    var tookSeconds: Double?
    /// Could not read the card at all.
    var listFailure: String?
    /// The session's card is the one connected now.
    var cardConnected = true
    /// Pairs in Photos whose RAW check has not run yet (counted in `added`, not in `newlyAdded`).
    var rawCheckPending = 0
}

enum ImportStatusWording {
    static func block(_ input: ImportStatusInput) -> ImportStatusBlock? {
        let card = input.cardName
        let left = max(0, input.total - input.added)
        let fraction = input.total > 0 ? Double(input.added) / Double(input.total) : nil
        let safe = "\(ImportCountWording.photos(input.added).capitalizedFirst) \(input.added == 1 ? "is" : "are") in Photos. The other \(left.formatted()) \(left == 1 ? "is" : "are") still on \(card)."

        if let failure = input.listFailure, input.stage != .running {
            return ImportStatusBlock(status: .couldnt, word: "Couldn\u{2019}t Read \(card)", step: nil,
                                     title: "The card stopped responding", count: nil, fraction: nil, line: nil,
                                     cardDoneLine: nil,
                                     sentences: [readFailureSentence(failure),
                                                 "Nothing on the card or in Photos was changed.",
                                                 "Disconnect the reader, connect it again, then tap Try Again."],
                                     button: .readAgain)
        }

        switch input.stage {
        case .idle:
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
            let bytesFraction: Double? = input.bytesTotal > 0 ? Double(input.bytesDone) / Double(input.bytesTotal) : fraction
            return ImportStatusBlock(status: .running, word: "Importing", step: stepTwo ? "Step 2 of 2" : "Step 1 of 2",
                                     title: stepTwo ? "Finishing in Photos" : "Reading \(card)",
                                     count: "\(min(count, input.total).formatted()) of \(input.total.formatted())",
                                     fraction: bytesFraction.map { min(1, max(0, $0)) },
                                     line: input.timeLine ?? "Estimating\u{2026}",
                                     cardDoneLine: stepTwo ? "All originals copied. You can remove the card." : nil,
                                     sentences: input.rawCheckPending > 0 ? [rawCheckingLine(input.rawCheckPending)] : [],
                                     button: .pause)

        case .unfinished, .ended:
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
            if input.stage == .ended, input.failed > 0, input.newlyAdded > 0 || input.added > 0, input.pauseCause == nil {
                let addedTotal = input.added
                return ImportStatusBlock(status: .partlyDone, word: "Partly Done", step: nil,
                                         title: "\(addedTotal.formatted()) of \(input.total.formatted()) photos added", count: nil,
                                         fraction: fraction, line: nil, cardDoneLine: nil,
                                         sentences: ["\(ImportCountWording.photos(input.failed).capitalizedFirst) could not be added to Photos.",
                                                     "Their originals are still on \(card). Keep the card.",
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
                var toFree = "Free up space on this iPhone, then tap Resume."
                if let needed, let free, needed > free {
                    toFree = "Free up at least \(ImportFormat.bytes(needed - free)) on this iPhone, then tap Resume."
                }
                return ImportStatusBlock(status: .needsYou, word: "Needs You", step: nil, title: "Not enough storage", count: nil,
                                         fraction: fraction, line: nil, cardDoneLine: nil,
                                         sentences: ["The import stopped at \(at).", safe, toFree],
                                         button: .resume)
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
                return ImportStatusBlock(status: .needsYou, word: "Needs You", step: nil,
                                         title: "\(ImportCountWording.photos(left).capitalizedFirst) not found on \(card)", count: nil,
                                         fraction: fraction, line: nil, cardDoneLine: nil,
                                         sentences: ["\(card) did not show \(left.formatted()) of the photos of this import.", safe,
                                                     "Check that this is the right card, then tap Try Again to read it again."],
                                         button: .readAgain)
            case .you, .iOS, .appClosed:
                let first: String
                switch input.pauseCause ?? .appClosed {
                case .you: first = "You paused this import."
                case .iOS: first = "iOS paused this import when the iPhone locked."
                default: first = "The app was closed during this import."
                }
                let next = input.cardConnected || left == 0
                    ? "Tap Resume to import the remaining \(left.formatted())."
                    : "Connect \(card), then tap Resume to import the remaining \(left.formatted())."
                return ImportStatusBlock(status: .paused, word: "Paused", step: nil, title: "Paused at \(at)", count: nil,
                                         fraction: fraction, line: nil, cardDoneLine: nil,
                                         sentences: [first, safe, next], button: .resume)
            }
        }
    }

    /// While the import runs: "Checking RAWs: 12 pairs".
    static func rawCheckingLine(_ pairs: Int) -> String {
        "Checking RAWs: \(pairs == 1 ? "1 pair" : "\(pairs.formatted()) pairs")"
    }

    /// After it: the pairs whose RAW Photos has not confirmed yet, and what that means.
    static func rawPendingSentences(_ pairs: Int) -> [String] {
        ["\(pairs == 1 ? "1 pair" : "\(pairs.formatted()) pairs"): RAW check pending",
         "\(pairs == 1 ? "It is" : "They are") in Photos. The app checks that each RAW file is there when it can; until then their copies stay on this iPhone and Check Before Formatting does not count them as verified."]
    }

    /// A run that left nothing to do: Done (something added), Partly Done, or Nothing New.
    private static func finished(_ input: ImportStatusInput) -> ImportStatusBlock {
        let card = input.cardName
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
            return ImportStatusBlock(status: .done, word: "Done", step: nil,
                                     title: "\(ImportCountWording.photos(added)) added", count: nil, fraction: 1,
                                     line: input.tookSeconds.map(ImportTimeLeft.took(seconds:)),
                                     cardDoneLine: "All originals copied. You can remove the card.",
                                     sentences: input.rawCheckPending > 0 ? rawPendingSentences(input.rawCheckPending) : [],
                                     button: .cull(photos: added))
        }
        return ImportStatusBlock(status: .nothingNew, word: "Nothing New", step: nil, title: "Nothing new on \(card)", count: nil,
                                 fraction: nil, line: nil, cardDoneLine: nil,
                                 sentences: ["Nothing was added to Photos."], button: .done)
    }

    private static func readFailureSentence(_ failure: String) -> String {
        "It stopped while it was being checked. No photos were imported."
    }

    /// The pause cause of a finished run (nil: it did not pause).
    static func pauseCause(_ reason: ImportStopReason?, needed: Int64? = nil, free: Int64? = nil) -> ImportStatusInput.PauseCause? {
        switch reason {
        case nil: return nil
        case .userStopped?: return .you
        case .systemPaused?: return .iOS
        case .appEnded?, .interrupted?: return .appClosed
        case .sourceDisconnected?: return .disconnected
        case .storageFull?: return .storage(needed: needed, free: free)
        case .photosAccess?: return .photosAccess
        case .folderAccess?: return .folderAccess
        }
    }
}

// MARK: - End Import confirmation (spec 1.5)

enum ImportEndWording {
    static let title = "End this import?"

    static func message(added: Int, left: Int, cardName: String) -> String {
        "\(ImportCountWording.photos(added).capitalizedFirst) stay in Photos. The other \(left.formatted()) stay on \(cardName) and are not imported."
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
    var status: ImportOperationStatus
    var word: String
    var detail: String
    /// The card is connected (its screen can be opened).
    var canOpen: Bool
}

enum ImportRootAction: Equatable {
    case resume(card: String, sessionID: String)
    case importNew(Int)

    var label: String {
        switch self {
        case .resume(let card, _): return "Resume \(card)"
        case .importNew(let n): return n == 1 ? "Import 1 Photo" : "Import \(n.formatted()) Photos"
        }
    }

    /// Resume {card} (something in progress needs it) > Import {n} Photos (one card with new photos) > none.
    static func choose(isImporting: Bool, resumable: (card: String, sessionID: String)?, newPhotos: Int?) -> ImportRootAction? {
        guard !isImporting else { return nil }
        if let resumable { return .resume(card: resumable.card, sessionID: resumable.sessionID) }
        if let newPhotos, newPhotos > 0 { return .importNew(newPhotos) }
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

    /// The status of a past import, in the status model's words.
    static func status(_ entry: ImportHistoryEntry) -> ImportOperationStatus {
        switch entry.outcome {
        case .finished: return entry.imported > 0 ? .done : .nothingNew
        case .finishedWithProblems: return entry.imported > 0 ? .partlyDone : .needsYou
        case .stopped, .interrupted:
            switch entry.stopReason {
            case .sourceDisconnected?, .storageFull?, .photosAccess?, .folderAccess?: return .needsYou
            default: return .paused
            }
        }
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
    case backUpOriginals, checkBeforeFormatting

    var title: String {
        switch self {
        case .backUpOriginals: return "Back Up Originals\u{2026}"
        case .checkBeforeFormatting: return "Check Before Formatting"
        }
    }

    var subtitle: String? {
        switch self {
        case .backUpOriginals: return "Copy the original files to a drive and verify them"
        case .checkBeforeFormatting: return "Checks which files on the card were imported"
        }
    }

    /// The steps that apply (Back Up Originals needs the card opened through Files; Match
    /// Locations and Adjust Capture Time come with their own screens later).
    static func steps(cardIsFolder: Bool) -> [ImportNextStep] {
        cardIsFolder ? [.backUpOriginals, .checkBeforeFormatting] : [.checkBeforeFormatting]
    }
}
