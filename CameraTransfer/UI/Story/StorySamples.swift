import SwiftUI

/// Screenshot mode (`-SampleScreen story-…`): Story Edit with five invented videos (no files; the
/// screens show their placeholders). Nothing is transcribed or rendered.
@MainActor
enum StorySamples {
    static func makeModel(phase: StoryEditorModel.Phase) -> StoryEditorModel {
        let base = Date(timeIntervalSince1970: 1_780_000_000)
        let names = ["Boat Leaving", "Picnic", "Splash", "Shoreline", "Evening Light"]
        let items = names.enumerated().map { index, name in
            BestVideoItem(id: CullContentID(rawValue: "sample-video-\(index)"), name: name,
                          date: base.addingTimeInterval(Double(index) * 600), duration: Double(20 + index * 7),
                          assetIdentifier: nil, url: nil, fileSize: Int64(40_000_000 + index * 9_000_000),
                          cacheKey: "sample-video-\(index)")
        }
        let model = StoryEditorModel(title: "Lake Day", videos: items)
        model.phase = phase
        model.status = [items[0].id: .done(spoken: 42), items[1].id: .done(spoken: 18), items[2].id: .transcribing(0.4),
                        items[3].id: .waiting, items[4].id: .unrecognized]
        model.currentIndex = 2
        model.justHeard = "look, the boat is leaving"
        model.secondsDone = 58
        model.secondsTotal = 160
        if phase == .ready {
            // The editor, Refine, Versions and Save screens need moments (an empty plan showed "0:00 / 0:00").
            let lines: [(Int, StoryMomentKind, String, Double, Double, String)] = [
                (0, .speech, "Look, the boat is leaving.", 2, 7, "Opens the day"),
                (1, .action, "", 4, 9, "Lively, steady picture"),
                (1, .speech, "Who brought the sandwiches?", 12, 16, "Clear speech, a smile"),
                (2, .action, "", 1, 4, "The splash"),
                (3, .action, "", 6, 11, "Quiet shoreline between the talking"),
                (4, .speech, "What a light tonight.", 3, 8, "Closes the day")
            ]
            let candidates = lines.enumerated().map { index, line in
                StoryCandidate(id: index, videoID: "v\(line.0 + 1)",
                               range: VideoTimeRange(start: line.3, end: line.4), kind: line.1, text: line.2,
                               score: 0.8 - Double(index) * 0.05,
                               time: items[line.0].date?.addingTimeInterval(line.3), order: Double(line.0) * 1000 + line.3)
            }
            let videos = items.enumerated().map { index, item in
                StoryVideo(id: "v\(index + 1)", item: item, duration: item.duration, date: item.date,
                           displaySize: CGSize(width: 1920, height: 1080))
            }
            model.installSampleEdit(candidates, reasons: lines.map { $0.5 }, videos: videos)
        }
        return model
    }

    static let transcribing = makeModel(phase: .transcribing)
    static let editing = makeModel(phase: .ready)

    /// The Save sheet after a save (invented figures).
    static func savedModel() -> StoryEditorModel {
        let model = makeModel(phase: .ready)
        model.saveState = .done(.init(version: 2, duration: 27, resolution: "1080p", bytes: 14_600_000,
                                      line: PhotosWording.result(confirmed: 1, unconfirmed: 0, failed: 0, album: StoryAlbum.title,
                                                                 noun: PhotosWording.videos)))
        return model
    }

    @ViewBuilder
    static func view(_ screen: SampleScreen) -> some View {
        switch screen {
        case .storyHome:
            StoryHomeView(onClose: {})
        case .storyIntro:
            StoryIntroView(onContinue: {})
        case .storyTranscribing:
            NavigationStack {
                StoryTranscribingView(model: transcribing, onReady: {})
            }
        case .storyEditor:
            StoryEditorWorkspace(model: editing, onClose: {})
        case .storyRefine:
            SampleSheetHost(base: StoryEditorWorkspace(model: editing, onClose: {})) {
                StoryRefineSheet(model: editing).systemAppearanceSheet()
            }
        case .storyVersions:
            SampleSheetHost(base: StoryEditorWorkspace(model: editing, onClose: {})) {
                StoryVersionsSheet(model: editing).systemAppearanceSheet()
            }
        case .storySave:
            SampleSheetHost(base: StoryEditorWorkspace(model: editing, onClose: {})) {
                StorySaveSheet(model: editing).systemAppearanceSheet()
            }
        case .storySaved:
            SampleSheetHost(base: StoryEditorWorkspace(model: editing, onClose: {})) {
                StorySaveSheet(model: savedModel()).systemAppearanceSheet()
            }
        case .storySearch:
            StorySearchView(onClose: {})
        default:
            EmptyView()
        }
    }
}
