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
        return model
    }

    static let transcribing = makeModel(phase: .transcribing)
    static let editing = makeModel(phase: .ready)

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
        case .storySearch:
            StorySearchView(onClose: {})
        default:
            EmptyView()
        }
    }
}
