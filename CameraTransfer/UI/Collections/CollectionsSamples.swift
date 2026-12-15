import SwiftUI

/// Screenshot mode: Best Photos, Print Picks, Wildlife Log and the sharing flow. The sharing scenes use
/// the generated sample burst files; the collection screens read the simulator's Photos library.
@MainActor
enum CollectionsSamples {
    static let captionFacts = CaptionFacts(date: Date(timeIntervalSince1970: 1_780_000_000), photos: 5, videos: 1,
                                           scenes: ["water", "boat"], wildlife: ["heron"], heard: nil)

    /// Five generated photos of the sample burst card.
    static func shareItems() -> [ShareItem] {
        guard let card = try? SampleData.writeSampleBursts() else { return [] }
        let folder = card.appendingPathComponent("DCIM/100BURST", isDirectory: true)
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        return files.prefix(5).map { ShareItem.file($0, isVideo: false) }
    }

    @ViewBuilder
    static func view(_ screen: SampleScreen) -> some View {
        switch screen {
        case .bestPhotos:
            BestPhotosView(onClose: {})
        case .printPicks:
            PrintPicksView(onClose: {})
        case .wildlifeLog:
            WildlifeLogView(onClose: {})
        case .shareFlow:
            ShareFlowView(items: shareItems(), captionFacts: captionFacts)
        case .shareReview:
            NavigationStack {
                ReviewBeforeSharingView(items: shareItems(), destination: .otherApps, captionFacts: captionFacts,
                                        onFinished: { _ in })
            }
        case .captionDrafts:
            CaptionDraftsView(facts: captionFacts, onUse: { _ in })
        default:
            EmptyView()
        }
    }
}
