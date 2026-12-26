import SwiftUI

// Screenshot mode only (inert unless the app is launched with `-SampleScreen home|home-empty|home-info|home-scrolled`):
// Home with an unfinished import of a card that is away, analysis running, culls waiting and Library
// Analysis in progress; Home with nothing going on; and Home with Cull's "i" open. Every value is invented
// (placeholder card names, made-up counts); nothing is read from Photos or saved.

@MainActor
enum HomeSamples {
    /// The Go To row whose "i" opens by itself (home-info only).
    static var openInfo: HomeDestination? {
        SampleMode.screen == .homeInfo ? .cull : nil
    }

    static let data = HomeDashboardModel.Data(
        needs: TodayNeeds(burstsToReview: 14, cullsToReview: 3, overnightReady: 0, readyToFinish: 1),
        libraryAnalysis: TodayLibraryAnalysis(analysed: 4212, total: 11070, running: true, newResults: false))

    static func prepare(_ app: AppModel, screen: SampleScreen) {
        app.selectedTab = .home
        app.importRoute = nil
        guard screen != .homeEmpty else {
            HomeDashboardModel.shared.useSample(.init())
            return
        }
        HomeDashboardModel.shared.useSample(data)
        ActivityCenter.shared.update(.cullAnalysis, source: .backgroundWork, title: "Analyzing photos",
                                     detail: "SAMPLE_CARD_A", progress: 0.42, place: .cull)
        let importer = app.importer
        importer.start()
        var state = SampleData.sampleSession(remaining: 111, done: 1468)
        state.header.sessionID = "sample-home-away"
        state.header.sourceID = "sample-home-away"
        state.header.sourceName = "SAMPLE_CARD_B"
        importer.unfinishedSessions = [state]
        Task { @MainActor in
            // Once more after the screen has appeared (the importer reads its journal when it starts).
            try? await Task.sleep(nanoseconds: 700_000_000)
            importer.unfinishedSessions = [state]
        }
    }
}
