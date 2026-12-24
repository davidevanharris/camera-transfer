import Foundation

// The Today card at the top of Import home: what came in today and what is left to do with it, with one
// Continue button for the next step. This file is the pure part (the counts, the next-step rule and the
// words), unit-tested in TodaySummaryTests, plus a small loader that reads the import history and the
// Continue Reviewing list off the main thread without changing either.
//
// "Favourites not shared" is left out: the app keeps no record of what was shared, so it cannot be known
// from stored data without asking Photos for every favourite.

/// What the Today card says. Counts only.
struct TodaySummary: Equatable, Sendable {
    /// Items imported by imports that ended today.
    var imported: Int
    /// Bursts still to review in today's culls (opened today, or holding photos taken today).
    var burstsToReview: Int
    /// Today's culls that are fully reviewed and analysed: Finish applies their marks.
    var readyToFinish: Int

    static let empty = TodaySummary(imported: 0, burstsToReview: 0, readyToFinish: 0)

    /// Nothing to say: the card is hidden.
    var isEmpty: Bool { imported <= 0 && burstsToReview <= 0 && readyToFinish <= 0 }

    /// The step Continue opens (nil: Continue is not shown; the card may still show what was imported).
    var nextStep: TodayNextStep? { TodayNextStep.decide(self) }
}

/// The next step that applies, in this order: review bursts, then Finish.
enum TodayNextStep: Equatable, Sendable {
    case reviewBursts
    case finish

    static func decide(_ summary: TodaySummary) -> TodayNextStep? {
        if summary.burstsToReview > 0 { return .reviewBursts }
        if summary.readyToFinish > 0 { return .finish }
        return nil
    }

    /// The shell action that opens the step. Reviewing continues the open cull at its next burst to review,
    /// or reopens the last source; Finish opens Cull's Continue Reviewing list, where a reviewed cull says
    /// "Finish to apply your marks".
    var action: ShellQuickAction {
        switch self {
        case .reviewBursts: return .cullLatest
        case .finish: return .continueReviewing
        }
    }
}

/// The counts, from stored data. Pure.
enum TodaySummaryRule {
    static func summary(history: [ImportHistoryEntry], culls: [CullSessionRecord], now: Date,
                        calendar: Calendar = .current) -> TodaySummary {
        let imported = history
            .filter { calendar.isDate($0.endedAt, inSameDayAs: now) }
            .reduce(0) { $0 + max(0, $1.imported) }
        let today = culls.filter { isToday($0, now: now, calendar: calendar) }
        let bursts = today.reduce(0) { $0 + max(0, $1.burstsToReview ?? 0) }
        let finish = today.filter { $0.analysisComplete && $0.burstsToReview == 0 && !$0.addedOvernight }.count
        return TodaySummary(imported: imported, burstsToReview: bursts, readyToFinish: finish)
    }

    /// A cull belongs to today when it was opened today or its newest photo was taken today.
    static func isToday(_ record: CullSessionRecord, now: Date, calendar: Calendar = .current) -> Bool {
        if calendar.isDate(record.lastOpened, inSameDayAs: now) { return true }
        if let last = record.lastDate, calendar.isDate(last, inSameDayAs: now) { return true }
        return false
    }
}

/// What the card says.
enum TodayWording {
    static let title = "Today"
    static let continueButton = "Continue"

    /// "412 imported · 14 bursts to review · 2 ready to finish"; parts with nothing to say are left out.
    static func line(_ summary: TodaySummary, locale: Locale = .current) -> String {
        var parts: [String] = []
        if summary.imported > 0 { parts.append(number(summary.imported, locale) + " imported") }
        if summary.burstsToReview > 0 { parts.append(count(summary.burstsToReview, "burst", locale) + " to review") }
        if summary.readyToFinish > 0 {
            parts.append(count(summary.readyToFinish, "cull", locale) + " ready to finish")
        }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// Spoken for the card: "Today: 412 imported, 14 bursts to review".
    static func accessibility(_ summary: TodaySummary, locale: Locale = .current) -> String {
        title + ": " + line(summary, locale: locale).replacingOccurrences(of: " \u{00B7} ", with: ", ")
    }

    /// What Continue does, for VoiceOver.
    static func hint(_ step: TodayNextStep) -> String {
        switch step {
        case .reviewBursts: return "Opens Cull at the next burst to review"
        case .finish: return "Opens Continue Reviewing in Cull, where you can finish"
        }
    }

    static func number(_ value: Int, _ locale: Locale) -> String {
        value.formatted(.number.locale(locale))
    }

    static func count(_ value: Int, _ noun: String, _ locale: Locale) -> String {
        let text = number(value, locale)
        return value == 1 ? "\(text) \(noun)" : "\(text) \(noun)s"
    }
}

/// Reads the stores off the main thread. Never writes to them.
enum TodaySummaryLoader {
    static func load(history: ImportHistoryStore = .shared, culls: CullSessionIndexStore = .shared,
                     now: Date = Date()) async -> TodaySummary {
        await Task.detached(priority: .utility) {
            TodaySummaryRule.summary(history: history.entries(), culls: culls.records(), now: now)
        }.value
    }
}
