import SwiftUI
import UIKit

// Screenshot mode only (inert unless the app is launched with `-SampleScreen <name>`): scenes for the
// Import root rows of an unfinished import whose card is away (with their "..." menu), Recent Imports
// with a next-step line, the import report's "What happened" note, the three states of the Cull
// analysis header and the Wildlife Log while reading and with nothing found. Every value is invented:
// a placeholder card name, made-up file names, a made-up error code. Nothing here runs in normal use.

@MainActor
enum LateChangeSamples {
    /// Sets the importer, the tab or the Cull session each scene needs, before the first frame.
    static func prepare(_ app: AppModel, screen: SampleScreen) {
        switch screen {
        case .importInProgressAway, .importInProgressAwayEnd:
            prepareAway(app)
        case .importRecentNeedsYou:
            prepareRecent(app)
        case .importReportWhatHappened:
            app.selectedTab = .importer
            app.importRoute = nil
        case .cullCheckingSaved, .cullAnalyzingLeft, .cullFailuresRetry:
            prepareCull(app, screen: screen)
        default:
            break
        }
    }

    /// The scenes that are not the plain root view.
    @ViewBuilder
    static func view(_ screen: SampleScreen, app: AppModel) -> some View {
        switch screen {
        case .importReportWhatHappened:
            SampleSheetHost(base: RootView(app: app)) {
                NavigationStack {
                    ImportReportView(entry: stoppedEntry(), onResume: {})
                        .toolbar { ToolbarItem(placement: .confirmationAction) { CloseButton {} } }
                }
            }
        case .importInProgressAwayEnd:
            RootView(app: app)
                .task {
                    // The list opens at its top: scroll it to the end, as a thumb would, to see the last row.
                    for delay in [2_500_000_000, 2_000_000_000] as [UInt64] {
                        try? await Task.sleep(nanoseconds: delay)
                        scrollListsToEnd()
                    }
                }
        case .wildlifeReading:
            WildlifeLogView(onClose: {}, model: WildlifeLogModel.sample(reading: true))
        case .wildlifeNone:
            WildlifeLogView(onClose: {}, model: WildlifeLogModel.sample(reading: false))
        default:
            RootView(app: app)
        }
    }

    // MARK: Import root

    /// Three unfinished imports of cards that are not connected (the sample importer lists no card).
    private static func prepareAway(_ app: AppModel) {
        app.selectedTab = .importer
        app.importRoute = nil
        let importer = app.importer
        importer.start()
        let specs: [(id: String, name: String, done: Int, total: Int)] = [
            ("sample-away-1", "SAMPLE_CARD", 1468, 1579),
            ("sample-away-2", "SAMPLE_CARD_B", 96, 240),
            ("sample-away-3", "SAMPLE_CARD_WITH_A_LONGER_NAME", 2310, 2452),
        ]
        let states: [ImportSessionState] = specs.map { spec in
            var state = SampleData.sampleSession(remaining: spec.total - spec.done, done: spec.done)
            state.header.sessionID = spec.id
            state.header.sourceID = spec.id
            state.header.sourceName = spec.name
            return state
        }
        importer.unfinishedSessions = states
        Task { @MainActor in
            // Once more after the root has appeared (it reads the journal when it first shows).
            try? await Task.sleep(nanoseconds: 700_000_000)
            importer.unfinishedSessions = states
        }
    }

    /// The scroll views on screen, each moved to its end.
    private static func scrollListsToEnd() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows { scroll(window) }
        }
    }

    private static func scroll(_ view: UIView) {
        if let scrollView = view as? UIScrollView {
            let visible = scrollView.bounds.height - scrollView.adjustedContentInset.top - scrollView.adjustedContentInset.bottom
            if scrollView.contentSize.height > visible + 1 {
                let end = scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.height
                scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: end), animated: false)
            }
        }
        for subview in view.subviews { scroll(subview) }
    }

    // MARK: Recent Imports

    private static func prepareRecent(_ app: AppModel) {
        app.selectedTab = .importer
        app.importRoute = nil
        let importer = app.importer
        importer.start()
        let entries = recentEntries()
        importer.history = entries
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            importer.history = entries
        }
    }

    /// Needs You rows (one with cards still to import, one with items that did not import) and Done rows.
    private static func recentEntries() -> [ImportHistoryEntry] {
        let now = Date()
        func entry(_ id: String, _ name: String, minutesAgo: Double, outcome: ImportHistoryEntry.Outcome, imported: Int,
                   notImported: Int = 0, remaining: Int = 0, stop: ImportStopReason? = nil) -> ImportHistoryEntry {
            let end = now.addingTimeInterval(-minutesAgo * 60)
            var value = ImportHistoryEntry(id: id, sourceName: name, startedAt: end.addingTimeInterval(-600), endedAt: end,
                                           outcome: outcome, destination: "Photos library", imported: imported,
                                           alreadyImported: 0, notImported: notImported, remaining: remaining,
                                           cause: stop == .sourceDisconnected ? .sourceDisconnected : nil, problems: [])
            value.stopReason = stop
            return value
        }
        return [
            entry("sample-recent-1", "SAMPLE_CARD", minutesAgo: 5, outcome: .stopped, imported: 1468, remaining: 111,
                  stop: .sourceDisconnected),
            entry("sample-recent-2", "SAMPLE_CARD_B", minutesAgo: 70, outcome: .finished, imported: 106),
            entry("sample-recent-3", "SAMPLE_CARD_WITH_A_LONGER_NAME", minutesAgo: 130, outcome: .finished, imported: 1148),
            entry("sample-recent-4", "SAMPLE_CARD_C", minutesAgo: 200, outcome: .stopped, imported: 52, remaining: 1,
                  stop: .storageFull),
            entry("sample-recent-5", "SAMPLE_CARD_D", minutesAgo: 260, outcome: .finished, imported: 1),
        ]
    }

    // MARK: Import report

    /// An import that stopped when the card went away, with the facts the engine keeps (invented here).
    private static func stoppedEntry() -> ImportHistoryEntry {
        let end = Date().addingTimeInterval(-300)
        var entry = ImportHistoryEntry(id: "sample-report-1", sourceName: "SAMPLE_CARD", startedAt: end.addingTimeInterval(-900),
                                       endedAt: end, outcome: .stopped, destination: "Photos library, album \u{201C}Marsh Birds\u{201D}",
                                       imported: 1468, alreadyImported: 0, notImported: 0, remaining: 111,
                                       cause: .sourceDisconnected, problems: [])
        entry.stopReason = .sourceDisconnected
        entry.countsLine = "1,468 items (1,580 files: 112 RAW+JPEG pairs)"
        let facts = ImportStopDiagnostics(lastFile: "DCIM/100SAMPLE/IMG_6468.ORF", errorDomain: NSPOSIXErrorDomain, errorCode: 5,
                                          secondsSinceLastRead: 14, appInForeground: true, screenLocked: false,
                                          sourceReachable: false, readAttempts: 4)
        entry.whatHappened = facts.line
        return entry
    }

    // MARK: Cull

    /// A sample card of bursts, read to the end; then the burst list header is set to the scene's state.
    private static func prepareCull(_ app: AppModel, screen: SampleScreen) {
        app.selectedTab = .cull
        guard let folder = try? SampleData.writeSampleBursts(name: "PROGRESS_CARD", firstNumber: 8000) else { return }
        let session = CullSessionModel()
        session.skipCameraChooser = true
        session.start(FileCullSource(folder: folder))
        app.sampleCullSession = session
        Task { @MainActor in
            for _ in 0..<240 {
                if session.phase == .finished, !session.bursts.isEmpty { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            switch screen {
            case .cullCheckingSaved:
                session.showSampleProgress(analysing: true, checkingSaved: true, done: 0, total: 2400)
            case .cullAnalyzingLeft:
                session.showSampleProgress(analysing: true, done: 2340, total: 2400, saved: 2340)
            default:
                session.showSampleProgress(analysing: false, failed: 12)
            }
        }
    }
}
