import SwiftUI

/// Screenshot mode (`-SampleScreen import-…`): Import states, sheets and pushed screens that the other
/// sample scenes do not reach. Sample data only: the generated SD_CARD listing and invented names.
@MainActor
enum ImportSamples {
    /// Invented Photos identifiers (they match nothing; the screens show their no-preview state).
    static let sampleAssetIDs = (0..<12).map { "sample-asset-\($0)" }

    /// Sets the state of the open sample card for `screen`; false when `screen` is not one of these.
    static func applyState(_ screen: SampleScreen, to importer: ImporterModel) -> Bool {
        switch screen {
        case .importNeedsReconnect, .importStorage, .importPhotosAccess:
            var summary = ImportRunSummary()
            summary.imported = 298
            summary.importedFiles = 298
            if screen == .importNeedsReconnect {
                summary.stopReason = .sourceDisconnected
            } else if screen == .importStorage {
                summary.stopReason = .storageFull
            } else {
                summary.stopReason = .photosAccess
            }
            if screen == .importStorage {
                // Invented figures: the card's own 40 photos left need more than the 180 MB "free".
                ImportSpace.sampleAvailableBytes = 180_000_000
                summary.imported = 20
                summary.importedFiles = 20
                importer.showSampleResult(session: SampleData.sampleSession(remaining: 40, done: 20, onCard: true), summary: summary)
                return true
            }
            importer.showSampleResult(session: SampleData.sampleSession(remaining: 434, done: 298), summary: summary)
            return true
        case .importPartlyDone:
            var summary = ImportRunSummary()
            summary.imported = 700
            summary.importedFiles = 760
            summary.failed = (0..<32).map { index in
                ImportFailure(unitID: String(format: "DCIM/100SAMPLE/IMG_%04d.ORF", 5700 + index),
                              name: String(format: "IMG_%04d.ORF", 5700 + index),
                              reason: "Photos did not accept the file.")
            }
            importer.showSampleResult(session: SampleData.sampleSession(remaining: 32, done: 700), summary: summary)
            return true
        case .importDifferentCard:
            // An unfinished import of another (not connected) card, while SD_CARD is open.
            var state = SampleData.sampleSession(remaining: 120, done: 80)
            state.header.sessionID = "sample-other-card"
            state.header.sourceID = "sample-other-card"
            state.header.sourceName = "CARD_B"
            importer.showSampleUnfinished(state)
            return true
        case .importNothingNew:
            var summary = ImportRunSummary()
            summary.imported = 0
            summary.skippedAlreadyImported = 60
            importer.showSampleResult(session: SampleData.sampleSession(remaining: 0, done: 60), summary: summary)
            return true
        default:
            return false
        }
    }

    /// The sheets and pushed screens of the Import tab, over the tab as the app shows them.
    @ViewBuilder
    static func view(_ screen: SampleScreen, app: AppModel) -> some View {
        let importer = app.importer
        switch screen {
        case .importCardStatus:
            SampleSheetHost(base: RootView(app: app)) {
                if let source = importer.currentSource {
                    NavigationStack {
                        CardStatusView(model: importer, source: source, onCheckBeforeFormatting: {})
                            .toolbar { ToolbarItem(placement: .confirmationAction) { CloseButton {} } }
                    }
                }
            }
        case .importCheckFormat:
            SampleSheetHost(base: RootView(app: app)) {
                if let source = importer.currentSource {
                    NavigationStack {
                        SafeToFormatView(source: source, items: importer.items)
                            .toolbar { ToolbarItem(placement: .confirmationAction) { CloseButton {} } }
                    }
                }
            }
        case .importBackup:
            SampleSheetHost(base: RootView(app: app)) {
                NavigationStack {
                    BackupToDriveView(source: BackupSourceDescription(
                        name: "SD_CARD",
                        root: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                            .appendingPathComponent("SAMPLE_CARD", isDirectory: true),
                        folderOnDrive: "SD_CARD",
                        knownItems: importer.items))
                    .toolbar { ToolbarItem(placement: .confirmationAction) { CloseButton {} } }
                }
            }
        case .importAdjustTime:
            NavigationStack {
                AdjustCaptureTimeView(model: importer, cardName: "SD_CARD", assetIdentifiers: sampleAssetIDs)
            }
        case .importMatchLocations:
            NavigationStack {
                MatchLocationsView(model: importer, cardName: "SD_CARD", assetIdentifiers: sampleAssetIDs,
                                   onAdjustCaptureTime: {})
            }
        case .importFilter:
            SampleSheetHost(base: RootView(app: app)) {
                ImportFilterSheet(model: importer)
            }
        case .importRename:
            SampleSheetHost(base: RootView(app: app)) {
                if let id = importer.currentSourceID {
                    NavigationStack {
                        CardRenameView(model: importer, sourceID: id)
                            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") {} } }
                    }
                }
            }
        case .importPreview:
            SampleSheetHost(fullScreen: true, base: RootView(app: app)) {
                // The first photo the grid shows (the preview pages through the visible items).
                if let first = importer.visible.first {
                    ImportPreviewScreen(model: importer, currentID: first.id)
                }
            }
        case .importReport:
            SampleSheetHost(base: RootView(app: app)) {
                NavigationStack {
                    ImportReportView(entry: ShellSamples.sampleEntries(now: Date())[3], onResume: nil)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { CloseButton {} } }
                }
            }
        case .importNoCard:
            SampleSheetHost(base: RootView(app: app)) {
                NoCardSourceSheet(camera: .olympus, lookAgain: {}, browse: {}, cancel: {})
            }
        default:
            RootView(app: app)
        }
    }
}
