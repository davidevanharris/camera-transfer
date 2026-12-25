import Foundation

// The Today page at the top of the Import tab: what needs you, the cameras and cards, today's numbers, one
// Learn tip and the way to Trips. This file is the pure part (which rows and sections show, and their
// words), unit-tested in TodayPageTests, plus a loader that reads the app's stores off the main thread
// without changing them.

/// Culls waiting for you, from the Continue Reviewing list.
struct TodayNeeds: Equatable, Sendable {
    /// Bursts still to review in recent culls.
    var burstsToReview = 0
    /// The culls they are in.
    var cullsToReview = 0
    /// Culls the overnight analysis added or analysed, not opened since.
    var overnightReady = 0
    /// Today's culls that are fully reviewed and analysed: Finish applies their marks.
    var readyToFinish = 0
}

/// One row of Needs You (unfinished imports have rows of their own, the same as the card's screen).
struct TodayNeedRow: Equatable, Identifiable, Sendable {
    enum Kind: String, Sendable { case bursts, overnight, finish }
    var kind: Kind
    var title: String
    var detail: String
    var button: String
    var action: ShellQuickAction
    var id: String { kind.rawValue }
}

/// Today's counts.
struct TodayNumbers: Equatable, Sendable {
    var imported = 0
    var kept = 0
    var rejected = 0
    /// Favorites among the photos taken today (nil: not known without Full Photos access).
    var favorites: Int?

    var isEmpty: Bool { imported <= 0 && kept <= 0 && rejected <= 0 && (favorites ?? 0) <= 0 }
}

/// Library Analysis on the Today page: while a run is in progress, and once when new results are ready.
struct TodayLibraryAnalysis: Equatable, Sendable {
    var analysed: Int
    var total: Int
    var running: Bool
    var newResults: Bool

    /// The card to show, or nil: only for a run in progress, or a finished one whose results were not seen.
    static func card(state: LARunState, analysed: Int) -> TodayLibraryAnalysis? {
        switch state.phase {
        case .idle:
            return nil
        case .running, .paused:
            if state.pauseReason == .user && !state.hasUnseenResults { return nil }
            return TodayLibraryAnalysis(analysed: analysed, total: max(state.total, analysed), running: true,
                                        newResults: state.hasUnseenResults)
        case .finished:
            guard state.hasUnseenResults else { return nil }
            return TodayLibraryAnalysis(analysed: analysed, total: max(state.total, analysed), running: false, newResults: true)
        }
    }

    var title: String { running ? "Library Analysis" : "Library Analysis is ready" }

    var detail: String {
        if running {
            return LAProgress(analysed: analysed, total: total).total > 0
                ? "\(LAStatsWording.grouped(min(analysed, total))) of \(LAStatsWording.grouped(total)) photos analyzed"
                : "Starting"
        }
        return "See your focal lengths, cameras, lenses and suggestions"
    }
}

/// A Learn tip to show (headline and finding only).
struct TodayTip: Equatable, Sendable {
    var title: String
    var finding: String
}

enum TodaySection: String, Equatable, Sendable {
    case needsYou, camerasAndCards, numbers, learnTip, trips
}

enum TodayPageRule {
    /// A cull opened or added longer ago than this is not "today's" work any more (it stays in Continue
    /// Reviewing in Cull).
    static let recentDays = 14

    static func needs(culls: [CullSessionRecord], now: Date, calendar: Calendar = .current) -> TodayNeeds {
        let cutoff = calendar.date(byAdding: .day, value: -recentDays, to: calendar.startOfDay(for: now)) ?? now
        let recent = culls.filter { $0.lastOpened >= cutoff }
        var needs = TodayNeeds()
        for record in recent {
            if record.addedOvernight || record.analysedOvernight > 0 { needs.overnightReady += 1 }
            if let bursts = record.burstsToReview, bursts > 0, !record.addedOvernight {
                needs.burstsToReview += bursts
                needs.cullsToReview += 1
            }
        }
        needs.readyToFinish = culls.filter {
            TodaySummaryRule.isToday($0, now: now, calendar: calendar)
                && $0.analysisComplete && $0.burstsToReview == 0 && !$0.addedOvernight
        }.count
        return needs
    }

    /// Needs You's rows (after any unfinished imports), each opening the screen that does it.
    static func rows(_ needs: TodayNeeds, locale: Locale = .current) -> [TodayNeedRow] {
        var rows: [TodayNeedRow] = []
        if needs.burstsToReview > 0 {
            rows.append(TodayNeedRow(kind: .bursts,
                                     title: TodayWording.count(needs.burstsToReview, "burst", locale) + " to review",
                                     detail: "In " + TodayWording.count(max(1, needs.cullsToReview), "cull", locale),
                                     button: "Review", action: .continueReviewing))
        }
        if needs.overnightReady > 0 {
            rows.append(TodayNeedRow(kind: .overnight, title: "Last night\u{2019}s analysis is ready",
                                     detail: TodayWording.count(needs.overnightReady, "cull", locale) + " analyzed overnight",
                                     button: "Open", action: .continueReviewing))
        }
        if needs.readyToFinish > 0 {
            rows.append(TodayNeedRow(kind: .finish,
                                     title: TodayWording.count(needs.readyToFinish, "cull", locale) + " ready to finish",
                                     detail: "Finish applies your marks",
                                     button: "Open", action: .continueReviewing))
        }
        return rows
    }

    /// The sections, in order, each only when it has something to show. Cameras and Cards always shows:
    /// it holds the ways to import. `unfinishedImports`: paused or stopped imports (they need you too).
    static func sections(unfinishedImports: Int, needs: TodayNeeds, numbers: TodayNumbers, hasTip: Bool,
                         hasTrips: Bool) -> [TodaySection] {
        var result: [TodaySection] = []
        if unfinishedImports > 0 || !rows(needs).isEmpty { result.append(.needsYou) }
        result.append(.camerasAndCards)
        if !numbers.isEmpty { result.append(.numbers) }
        if hasTip { result.append(.learnTip) }
        if hasTrips { result.append(.trips) }
        return result
    }

    /// Kept and rejected today: each file's latest verdict, counted when it was made today.
    static func keptAndRejected(_ records: [ReviewedFileRecord], now: Date, calendar: Calendar = .current) -> (kept: Int, rejected: Int) {
        enum Key: Hashable { case asset(String), file(ContentIdentity) }
        var latest: [Key: ReviewedFileRecord] = [:]
        for record in records {
            let key = record.assetIdentifier.map(Key.asset) ?? .file(record.identity)
            if let earlier = latest[key], earlier.at > record.at { continue }
            latest[key] = record
        }
        var kept = 0
        var rejected = 0
        for record in latest.values where calendar.isDate(record.at, inSameDayAs: now) {
            switch record.verdict {
            case .kept: kept += 1
            case .rejected: rejected += 1
            case .reviewed, .cleared: break
            }
        }
        return (kept, rejected)
    }
}

enum TodayPageWording {
    static let title = "Today"
    static let needsYou = "Needs You"
    static let camerasAndCards = "Cameras and Cards"
    static let numbers = "Today\u{2019}s Numbers"
    static let learn = "Learn"
    static let allClearTitle = "Nothing needs you right now"
    static let allClearDetail = "Plug in a card or a camera to import. Anything that needs you shows up here."
}

/// Everything the Today page reads from stores (favorites come separately, from Photos).
struct TodayPageData: Equatable, Sendable {
    var needs = TodayNeeds()
    var numbers = TodayNumbers()
    var tip: TodayTip?
    /// The app has records Trips can show (imports, culls, Best Photos days) or can read Photos.
    var hasTrips = false
    /// Library Analysis in progress or with new results.
    var libraryAnalysis: TodayLibraryAnalysis?

    static let empty = TodayPageData()
}

/// Reads the stores off the main thread. Never writes to them.
enum TodayPageLoader {
    static func load(now: Date = Date()) async -> TodayPageData {
        await Task.detached(priority: .utility) {
            let calendar = Calendar.current
            let history = ImportHistoryStore.shared.entries()
            let culls = CullSessionIndexStore.shared.records()
            var data = TodayPageData()
            data.needs = TodayPageRule.needs(culls: culls, now: now, calendar: calendar)
            data.numbers.imported = history.filter { calendar.isDate($0.endedAt, inSameDayAs: now) }
                .reduce(0) { $0 + max(0, $1.imported) }
            let verdicts = TodayPageRule.keptAndRejected(ReviewHistoryStore.shared.records(), now: now, calendar: calendar)
            data.numbers.kept = verdicts.kept
            data.numbers.rejected = verdicts.rejected
            let learn = LearnStore.shared.load()
            let tips = LearnTipEngine.evaluate(learn.photos.merged(with: learn.files),
                                               feedback: LearnFeedbackStore.shared.all(), now: now).tips
            if let tip = tips.first(where: { $0.kind != .goingWell }) ?? tips.first {
                data.tip = TodayTip(title: tip.title, finding: tip.finding)
            }
            data.hasTrips = !history.isEmpty || !culls.isEmpty || PhotoAccess.hasFullLibrary()
            // Library Analysis: its run file only (the store is opened only when a run exists).
            let run = LibraryAnalysisRunStore.shared.load()
            if run.phase != .idle {
                data.libraryAnalysis = TodayLibraryAnalysis.card(state: run, analysed: LibraryAnalysisStore.shared.counts().analysed)
            }
            return data
        }.value
    }
}
