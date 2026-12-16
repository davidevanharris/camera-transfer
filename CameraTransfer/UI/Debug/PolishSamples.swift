import SwiftUI

// Screenshot mode only (inert unless the app is launched with `-SampleScreen <name>`): scenes for the
// activity pill's import controls, History's change entries and unreadable-entries note, the Import
// grid's Rejected Earlier section and start sheet, and Cull's Reviewed earlier filter. Every value is
// invented: generated images, placeholder names, a made-up place in open water. Each scene keeps its own
// records in throwaway files in the app's caches; nothing here runs in normal use.

@MainActor
enum PolishSamples {
    /// The importer, the tab or the Cull session each scene needs, set up before the first frame.
    static func prepare(_ app: AppModel, screen: SampleScreen) {
        switch screen {
        case .activityPillImportRunning, .activityPillImportPaused:
            prepareActivityPill(app, paused: screen == .activityPillImportPaused)
        case .importRejectedEarlier, .importStartRejected:
            prepareRejectedEarlier(app, startSheet: screen == .importStartRejected)
        case .cullReviewedEarlier:
            prepareReviewedEarlier(app)
        case .historyEntryChanges, .historyUnreadableNote:
            app.selectedTab = .onDevice
        default:
            break
        }
    }

    /// History scenes that are not the root view.
    @ViewBuilder
    static func view(_ screen: SampleScreen, app: AppModel) -> some View {
        switch screen {
        case .historyEntryChanges:
            SampleLibraryGate {
                NavigationStack {
                    HistoryEntryDetail(entry: ShellSamples.sampleEntries(now: Date())[0],
                                       identifiers: Array(SamplePhotoLibrary.identifiers.prefix(12)),
                                       changeStore: changeStore())
                }
            }
        case .historyUnreadableNote:
            NavigationStack {
                HistoryTimelineView(data: HistoryTimelineData(
                    loadEntries: ShellSamples.history.loadEntries,
                    loadIdentifiers: ShellSamples.history.loadIdentifiers,
                    loadUnreadable: { 2 }))
            }
        default:
            RootView(app: app)
        }
    }

    private static var caches: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }

    // MARK: Activity pill

    /// The pill (over the On iPhone tab, not the owning Import tab) for a running or a paused import.
    private static func prepareActivityPill(_ app: AppModel, paused: Bool) {
        app.selectedTab = .onDevice
        SampleData.writeSampleLibrary()
        // Only the import on the pill: the sample Sony receiver (on in every scene) would make it "2 Running".
        app.ftpController.wantsRunning = false
        app.ftpController.isRunning = false
        let importer = app.importer
        importer.extraProviders = [SampleImportedProvider()]
        importer.useExtraSource(SampleScanSource(mode: .complete))
        app.importRoute = nil
        Task { @MainActor in
            for _ in 0..<40 where importer.isScanning {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if paused {
                var summary = ImportRunSummary()
                summary.imported = 298
                summary.importedFiles = 298
                summary.stopReason = .userStopped
                let session = SampleData.sampleSession(remaining: 434, done: 298)
                importer.setMark(.paused, for: session.header.sessionID)
                importer.showSampleResult(session: session, summary: summary)
            } else {
                importer.setMark(nil, for: "sample-session")
                var progress = ImportProgressSnapshot(unitsDone: 298, unitsTotal: 731, bytesDone: 466_800_000,
                                                      bytesTotal: 38_940_000_000, currentName: "IMG_5298.JPG + IMG_5298.ORF")
                progress.mode = .pipelined
                progress.cardUnitsDone = 412
                progress.cardFilesDone = 412
                progress.deliveredUnits = 298
                let eta = ImportETA(cardLine: "Off the card in about 6 min", photosLine: "In Photos in about 6 min",
                                    overallLine: "About 6 min left", speed: "62 MB/s", cardSecondsLeft: 330, photosSecondsLeft: 340)
                importer.showSampleRun(session: SampleData.sampleSession(remaining: 732, done: 0), progress: progress, eta: eta,
                                       cardFinished: false)
            }
        }
    }

    // MARK: History

    /// Two changes to the sample entry's photos that can be undone, and one already undone.
    private static func changeStore() -> MetadataChangeStore {
        let store = MetadataChangeStore(fileURL: caches.appendingPathComponent("SampleMetadataChanges.json"))
        let ids = SamplePhotoLibrary.cardIdentifiers
        let session = "sample-1"
        let now = Date()
        let taken = now.addingTimeInterval(-86_400)
        let shifted = ids.enumerated().map { index, id in
            MetadataChangeRecord.DateChange(assetID: id, previous: taken.addingTimeInterval(Double(index) * 90),
                                            applied: taken.addingTimeInterval(Double(index) * 90 + 3600))
        }
        store.record(MetadataChangeRecord(id: "sample-change-time", sessionID: session, kind: .captureTime,
                                          appliedAt: now.addingTimeInterval(-3600), shiftMinutes: 60, dateChanges: shifted))
        // An invented place in the open Atlantic.
        let located = ids.map { MetadataChangeRecord.LocationChange(assetID: $0, latitude: 31.5, longitude: -42.0) }
        store.record(MetadataChangeRecord(id: "sample-change-location", sessionID: session, kind: .location,
                                          appliedAt: now.addingTimeInterval(-1800), locationChanges: located))
        var undone = MetadataChangeRecord(id: "sample-change-undone", sessionID: session, kind: .captureTime,
                                          appliedAt: now.addingTimeInterval(-90_000), shiftMinutes: -120,
                                          dateChanges: Array(shifted.prefix(6)))
        undone.undoneAt = now.addingTimeInterval(-80_000)
        undone.undoSummary = "Restored 6 photos."
        store.record(undone)
        return store
    }

    // MARK: Import

    /// A short card (14 files) whose photos 3008, 3009, 3012 and 3013 were rejected in Cull earlier, in a
    /// throwaway review record. The grid shows the Rejected Earlier section; the start sheet opens
    /// Options, where "Import Rejected Too" is.
    private static func prepareRejectedEarlier(_ app: AppModel, startSheet: Bool) {
        app.selectedTab = .importer
        let importer = app.importer
        let directory = caches.appendingPathComponent("SampleReviewHistory-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let history = ReviewHistoryStore(directory: directory)
        let rejected: Set<String> = ["IMG_3008.JPG", "IMG_3009.JPG", "IMG_3012.JPG", "IMG_3013.JPG"]
        history.append(SampleScanSource.makeItems(count: 14).filter { rejected.contains($0.filename) }.map {
            ReviewedFileRecord(identity: $0.identity, verdict: .rejected, at: Date())
        })
        importer.reviewHistory = history
        importer.extraProviders = [SampleImportedProvider()]
        importer.useExtraSource(SampleScanSource(mode: .complete, itemCount: 14))
        if startSheet {
            app.importRoute = nil
        } else {
            importer.filter.includeRejectedEarlier = true
            app.importRoute = importer.currentSourceID.map(ImportRoute.source)
        }
    }

    // MARK: Cull

    /// The sample card of bursts with its first two bursts decided in an earlier session (a throwaway
    /// decision and review record), the burst list filtered to "Reviewed earlier".
    private static func prepareReviewedEarlier(_ app: AppModel) {
        app.selectedTab = .cull
        guard let folder = try? SampleData.writeSampleBursts(name: "REVIEWED_CARD", firstNumber: 7000) else { return }
        let directory = caches.appendingPathComponent("SampleCullRecord-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = CullDecisionStore(directory: directory, reviewHistory: ReviewHistoryStore(directory: directory))
        let session = CullSessionModel(decisionStore: store)
        session.skipCameraChooser = true
        app.sampleCullSession = session
        Task { @MainActor in
            // Earlier decisions: the first burst keeps its first frame, the second its third.
            let lister = FileCullSource(folder: folder)
            let shots = ((try? await lister.loadItems { _ in }) ?? []).sorted { ($0.captureDate ?? .distantPast) < ($1.captureDate ?? .distantPast) }
            lister.close()
            for (index, shot) in shots.prefix(10).enumerated() {
                let keeps = index == 0 || index == 7
                store.set(keeps ? .keep : .reject, for: shot.memberIDs)
            }
            session.start(FileCullSource(folder: folder))
            for _ in 0..<120 {
                if !session.reviewedEarlierBursts.isEmpty {
                    session.filter = .reviewedEarlier
                    return
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }
}
