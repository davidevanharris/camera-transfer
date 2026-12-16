import SwiftUI
import Photos
import CoreLocation

// Screenshot mode only (inert unless the app is launched with `-SampleScreen <name>`): scenes for states
// the first QA sweep could not render. Every value is invented: generated gradient images, placeholder
// names and a made-up location. Nothing here runs in normal use.

@MainActor
enum UIFixSamples {
    /// The scenes that run on the synthetic Photos library in Full library mode.
    nonisolated static func usesSampleLibrary(_ screen: SampleScreen) -> Bool {
        switch screen {
        case .bestPhotosFull, .printPicksFull, .libraryToolsFull, .librarySimilarFull, .importAdjustTimeFull,
             .importMatchLocationsFull, .historyEntryChanges:
            return true
        default:
            return false
        }
    }

    /// The activity pill in its other states (Needs You, Paused, Done), over the On iPhone tab.
    static func prepareActivity(_ app: AppModel, screen: SampleScreen) {
        app.selectedTab = .onDevice
        SampleData.writeSampleLibrary()
        let center = ActivityCenter.shared
        switch screen {
        case .activityPillNeedsYou:
            center.update(.cardImport, source: .backgroundWork, title: "Reconnect Sample Card",
                          detail: "298 of 732 added \u{00B7} nothing is lost", progress: nil, status: .needsYou,
                          place: .importList)
        case .activityPillPaused:
            center.update(.cardImport, source: .backgroundWork, title: "Paused \u{00B7} 298 of 732",
                          detail: "From Sample Card", progress: 0.41, status: .paused, place: .importList)
        default:
            // A result as the pill shows it for a few seconds (set directly: no timer clears it here).
            center.update(.cardImport, source: .backgroundWork, title: "Imported 732 photos",
                          detail: "From Sample Card", progress: nil, status: .done, place: .importList)
        }
    }

    @ViewBuilder
    static func view(_ screen: SampleScreen, app: AppModel) -> some View {
        SampleLibraryGate {
            switch screen {
            case .bestPhotosFull:
                BestPhotosView(onClose: {})
            case .printPicksFull:
                PrintPicksView(onClose: {})
            case .libraryToolsFull:
                NavigationStack { LibraryToolsView() }
            case .librarySimilarFull:
                NavigationStack { SimilarPhotosView() }
            case .importAdjustTimeFull:
                NavigationStack {
                    AdjustCaptureTimeView(model: app.importer, cardName: "SD_CARD",
                                          assetIdentifiers: SamplePhotoLibrary.cardIdentifiers)
                }
            case .importMatchLocationsFull:
                NavigationStack {
                    MatchLocationsView(model: app.importer, cardName: "SD_CARD",
                                       assetIdentifiers: SamplePhotoLibrary.cardIdentifiers, onAdjustCaptureTime: {})
                }
            default:
                RootView(app: app)
            }
        }
    }
}

extension SampleMode {
    /// Debug only: the video editor's inspector page the `video-editor-…` scenes open (nil otherwise).
    static var videoEditorInspector: EditorInspectorFocus? {
        switch screen {
        case .videoEditorSpeed?: return .speed
        case .videoEditorColor?: return .color
        case .videoEditorPicture?: return .picture
        case .videoEditorProject?: return .project
        default: return nil
        }
    }

    /// Debug only: the `video-editor-export` scene opens Export.
    static var videoEditorOpensExport: Bool { screen == .videoEditorExport }
}

/// A synthetic Photos library on the simulator for the "-full" scenes: generated landscape images
/// (no real photos), dated today, some marked Favorite, some with an invented location. Written once
/// per simulator (the identifiers are remembered); never in normal use.
@MainActor
enum SamplePhotoLibrary {
    static let identifiersKey = "samplePhotoLibrary.identifiers.v1"
    static let count = 24

    /// Every seeded photo.
    static var identifiers: [String] { UserDefaults.standard.stringArray(forKey: identifiersKey) ?? [] }

    /// The photos "imported from the sample card": those without a location (every third one).
    static var cardIdentifiers: [String] {
        identifiers.enumerated().filter { $0.offset % 3 == 0 }.map(\.element)
    }

    /// An invented place (no one's home): open water, used only for these generated images.
    static let location = CLLocation(latitude: 46.68, longitude: 7.87)

    static func seedIfNeeded() async {
        guard SampleMode.isActive else { return }
        let known = identifiers
        if !known.isEmpty,
           PHAsset.fetchAssets(withLocalIdentifiers: known, options: nil).count == known.count {
            return
        }
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        guard status == .authorized else { return }
        let now = Date()
        let photos: [(data: Data, date: Date, favorite: Bool, located: Bool)] = (0..<count).map { index in
            let date = now.addingTimeInterval(-Double(index + 1) * 600)
            let data = SampleImages.jpegData(index: index, size: CGSize(width: 1200, height: 800), date: date)
            return (data, date, index % 4 == 1, index % 3 != 0)
        }
        let box = SampleIdentifierBox()
        let place = location
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for photo in photos {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .photo, data: photo.data, options: nil)
                    request.creationDate = photo.date
                    request.isFavorite = photo.favorite
                    if photo.located { request.location = place }
                    if let id = request.placeholderForCreatedAsset?.localIdentifier { box.ids.append(id) }
                }
            }
            UserDefaults.standard.set(box.ids, forKey: identifiersKey)
        } catch {
            // The scene then shows its empty state.
        }
    }
}

/// Collects the identifiers Photos gives the new assets (inside its change block).
private final class SampleIdentifierBox: @unchecked Sendable {
    var ids: [String] = []
}

/// Shows `content` once the synthetic library is written (a spinner until then).
struct SampleLibraryGate<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var ready = false

    var body: some View {
        Group {
            if ready {
                content()
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            await SamplePhotoLibrary.seedIfNeeded()
            ready = true
        }
    }
}
