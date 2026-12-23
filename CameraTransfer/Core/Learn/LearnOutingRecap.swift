import Foundation

// The outing recap where the work ends: a compact card on Cull's Finish result and on Import's done card,
// from Learn's own counts. It shows only what Learn can honestly say about those photos: Learn must be in
// use, it must have read at least `minPhotos` photos of one of their days, and there must be something to
// say (a number that beat your usual, or one to work on). Otherwise nothing is shown, never an empty card.

enum LearnOutingRecap {
    /// What the compact card shows.
    struct Card: Equatable, Sendable {
        /// The outing's day as a key ("2026-12-20"), for Dismiss.
        var dayKey: String
        /// "Sat, Dec 20".
        var day: String
        /// Photos of that day Learn has read.
        var photos: Int
        /// Up to three numbers that beat your usual.
        var wentWell: [String]
        /// One thing to try next time.
        var tryNext: String?

        /// The heading alone: with the day in it, it broke beside the close button ("Wed," / "Jul 8").
        var title: String { LearnOutingRecapWording.title }
        /// "Sat, Dec 20 · 120 photos Learn has read." The day, and the photo count said once for every line.
        var fromLine: String { "\(day) \u{00B7} \(LearnText.photos(photos)) Learn has read." }
    }

    /// The card for photos taken at `captureDates` (the ones just culled or imported), or nil.
    /// - Parameters:
    ///   - learnInUse: Learn has read photos at least once (off when Learn is unused).
    ///   - dismissed: day keys whose card was closed.
    static func card(profile: LearnProfile, learnInUse: Bool, captureDates: [Date], dismissed: Set<String> = [],
                     minPhotos: Int = 20, locale: Locale = Locale(identifier: "en_US")) -> Card? {
        guard learnInUse, profile.photosRead > 0 else { return nil }
        let days = Set(captureDates.map(LearnTimeline.dayKey))
        guard !days.isEmpty,
              let dayKey = latestDay(profile, among: days, minPhotos: minPhotos),
              !dismissed.contains(dayKey),
              let recap = LearnCoach.recap(profile, minPhotos: minPhotos, onlyDays: [dayKey], locale: locale) else { return nil }
        let wentWell = Array(recap.wentWell.filter { $0 != LearnCoach.nothingStoodOut }.prefix(3))
        guard !wentWell.isEmpty || recap.tryNext != nil else { return nil }
        return Card(dayKey: dayKey, day: recap.day, photos: recap.photos, wentWell: wentWell, tryNext: recap.tryNext)
    }

    /// The newest of `days` with at least `minPhotos` photos read by Learn.
    static func latestDay(_ profile: LearnProfile, among days: Set<String>, minPhotos: Int) -> String? {
        days.sorted().reversed().first { key in
            (LearnTimeline.sum(profile) { $0 == key }["photos"] ?? 0) >= minPhotos
        }
    }
}

enum LearnOutingRecapWording {
    static let title = "Your Outing"
    static let openLearn = "Open Learn"
    static let dismiss = "Hide This Recap"
}

/// Days whose outing card was closed (only day keys, no photo details).
struct LearnOutingRecapDismissals {
    static let key = "learn.outingRecap.dismissedDays"
    /// The newest days kept; older ones are forgotten (their cards are long gone).
    static let keep = 60
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var days: Set<String> { Set(defaults.stringArray(forKey: Self.key) ?? []) }

    func dismiss(_ dayKey: String) {
        var all = days
        all.insert(dayKey)
        defaults.set(Array(all.sorted().suffix(Self.keep)), forKey: Self.key)
    }
}
