import SwiftUI

// Screenshot mode only (inert unless the app is launched with `-SampleScreen <name>`): the Today page with
// everything waiting and with nothing, Trips, and one day of a trip. Every value is invented (generated
// pictures, placeholder names, made-up counts); nothing is read from Photos or saved.

@MainActor
enum TripsSamples {
    /// Thumbnail identifiers of generated pictures ("sample-thumb-3").
    static let prefix = "sample-thumb-"

    /// The Today page: sets its data and, for `today`, an unfinished import of a card that is away.
    static func prepareToday(_ app: AppModel, empty: Bool) {
        app.selectedTab = .importer
        app.importRoute = nil
        TodayPageModel.shared.useSample(empty ? .empty : todayData)
        guard !empty else { return }
        let importer = app.importer
        importer.start()
        var state = SampleData.sampleSession(remaining: 111, done: 1468)
        state.header.sessionID = "sample-today-away"
        state.header.sourceID = "sample-today-away"
        state.header.sourceName = "SAMPLE_CARD_B"
        importer.unfinishedSessions = [state]
        Task { @MainActor in
            // Once more after the root has appeared (it reads the journal when it first shows).
            try? await Task.sleep(nanoseconds: 700_000_000)
            importer.unfinishedSessions = [state]
        }
    }

    static let todayData = TodayPageData(
        needs: TodayNeeds(burstsToReview: 14, cullsToReview: 3, overnightReady: 2, readyToFinish: 1),
        numbers: TodayNumbers(imported: 255, kept: 86, rejected: 41, favorites: 9),
        tip: TodayTip(title: "Faster shutter speeds for birds in flight",
                      finding: "31 of 120 flight photos were soft at 1/500 s or slower. Most sharp ones were 1/2000 s or faster."),
        hasTrips: true,
        libraryAnalysis: TodayLibraryAnalysis(analysed: 4212, total: 11070, running: true, newResults: false))

    @ViewBuilder
    static func view(_ screen: SampleScreen, app: AppModel) -> some View {
        let model = TripsModel(sample: snapshot())
        NavigationStack {
            if screen == .tripDay {
                TripDayView(app: app, model: model, day: day(-1))
            } else {
                TripsView(app: app, model: model)
            }
        }
    }

    /// A day key `offset` days from today (phone calendar).
    static func day(_ offset: Int) -> BestDayKey {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return BestDayKey(calendar.date(byAdding: .day, value: offset, to: today) ?? today, calendar: calendar)
    }

    private static func thumbs(_ first: Int, _ count: Int = 4) -> [String] {
        (first..<(first + count)).map { prefix + String($0) }
    }

    /// Four trips: this week (still going), one with a rest day, a day out, and an older one all done.
    static func snapshot() -> TripsSnapshot {
        var days: [TripDayFacts] = []
        func add(_ offset: Int, imported: Int, bursts: Int = 0, culled: Bool = false, best: Int = 0, thumb: Int) {
            var facts = TripDayFacts(day: day(offset))
            facts.imported = imported
            facts.burstsToReview = bursts
            facts.culled = culled
            facts.bestPicks = best
            facts.thumbnails = thumbs(thumb)
            days.append(facts)
        }
        add(0, imported: 214, bursts: 14, thumb: 0)
        add(-1, imported: 186, bursts: 3, thumb: 4)
        add(-2, imported: 186, culled: true, best: 9, thumb: 8)
        add(-9, imported: 312, culled: true, best: 12, thumb: 12)
        add(-11, imported: 98, culled: true, thumb: 16)
        add(-12, imported: 140, culled: true, best: 8, thumb: 20)
        add(-40, imported: 64, thumb: 24)
        add(-70, imported: 420, culled: true, best: 20, thumb: 28)
        add(-71, imported: 233, culled: true, best: 11, thumb: 2)
        return TripsSnapshot(days: days, usesPhotosLibrary: false)
    }
}
