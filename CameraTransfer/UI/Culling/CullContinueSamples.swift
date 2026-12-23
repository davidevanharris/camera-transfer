import SwiftUI

/// Sample screen `cull-continue`: Continue Reviewing with synthetic culls in every state, and the overnight
/// setting below it. Nothing is read from Photos, opened or saved.
enum CullContinueSamples {
    static func records(now: Date = Date(), calendar: Calendar = .current) -> [CullSessionRecord] {
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: -offset, to: today) ?? today }
        func hour(_ offset: Int, _ hours: Int) -> Date { day(offset).addingTimeInterval(Double(hours) * 3600) }
        return [
            // Analysed overnight, never opened.
            CullSessionRecord(id: "photos|day|sample-1", kind: .photos, photosScope: .day(day(1)),
                              title: CullPhotosScope.day(day(1)).title, firstDate: hour(1, 9), lastDate: hour(1, 18),
                              photoCount: 412, burstsToReview: nil, analysisVersion: FrameAnalysis.currentVersion,
                              lastOpened: hour(0, 3), analysedOvernight: 412, addedOvernight: true),
            // Half reviewed, with photos analysed overnight since.
            CullSessionRecord(id: "photos|range|sample-2", kind: .photos, photosScope: .dateRange(day(6), day(3)),
                              title: CullPhotosScope.dateRange(day(6), day(3)).title, firstDate: hour(6, 8), lastDate: hour(4, 19),
                              photoCount: 1_280, burstsToReview: 31, analysisComplete: true,
                              analysisVersion: FrameAnalysis.currentVersion, lastOpened: hour(1, 21), analysedOvernight: 12),
            // A card, analysis stopped part way.
            CullSessionRecord(id: "folder|sample-3", kind: .folder, title: "SAMPLE_CARD", firstDate: hour(2, 7),
                              lastDate: hour(2, 7), photoCount: 640, burstsToReview: 18, analysisComplete: false,
                              analysisVersion: FrameAnalysis.currentVersion, lastOpened: hour(2, 20)),
            // Every burst reviewed, Finish not applied yet.
            CullSessionRecord(id: "photos|album|sample-4", kind: .photos, photosScope: .album(localIdentifier: "sample", title: "Garden"),
                              title: "Garden", firstDate: hour(9, 10), lastDate: hour(8, 16), photoCount: 96,
                              burstsToReview: 0, analysisComplete: true, analysisVersion: FrameAnalysis.currentVersion,
                              lastOpened: hour(3, 12)),
            // Saved with an older analysis.
            CullSessionRecord(id: "library|sample-5", kind: .library, title: "App Library", firstDate: hour(20, 9),
                              lastDate: hour(12, 17), photoCount: 2_045, burstsToReview: 77, analysisComplete: true,
                              analysisVersion: FrameAnalysis.currentVersion - 1, lastOpened: hour(5, 9))
        ]
    }

    @MainActor
    static func view() -> some View {
        let list = CullContinueList(sample: records(), permission: .notDetermined)
        let lastRun = NightRunSummary(finishedAt: Date().addingTimeInterval(-6 * 3600), analysed: 424, sessions: 1, days: 1,
                                      photosToReview: 424, stopReason: nil)
        return NavigationStack {
            List {
                CullContinueReviewingSection(list: list, model: CullSessionModel())
                NightAnalysisSettingsSection(sample: (permission: .notDetermined, lastRun: lastRun, access: .full))
            }
            .navigationTitle("Cull")
        }
    }
}
