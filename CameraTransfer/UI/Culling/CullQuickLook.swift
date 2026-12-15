import SwiftUI
import UIKit

/// Press and hold a Cull thumbnail: a larger look at the photo with its details, above the thumbnail's
/// menu (the system context-menu preview, so it behaves like Photos).
struct CullQuickLookPreview: View {
    let model: CullSessionModel
    let id: CullContentID

    @State private var image: UIImage?

    var body: some View {
        let item = model.item(id)
        let rank = model.burst(id)?.ranks[id]
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Color.black
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                } else if let thumb = model.images.cachedThumbnail(id) {
                    Image(uiImage: thumb)
                        .resizable()
                        .scaledToFit()
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(width: 320, height: 240)
            .clipped()
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item?.name ?? "Photo").font(.headline).lineLimit(1)
                    if let format = item?.format { CullFormatBadge(format: format) }
                    Spacer(minLength: 0)
                    if model.isFavorite(id) {
                        Image(systemName: "heart.fill").foregroundStyle(.pink)
                            .accessibilityLabel("Favorite")
                    }
                }
                Text(CullQuickLookText.lines(item: item, decision: model.decision(id), rank: rank,
                                             position: model.burst(id).flatMap { burst in
                                                 burst.frameIDs.firstIndex(of: id).map { "\($0 + 1) of \(burst.count)" }
                                             },
                                             namesEye: model.burst(id)?.kind?.kind == .animal).joined(separator: "\n"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(width: 320, alignment: .leading)
        }
        .background(Color(uiColor: .secondarySystemBackground))
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .task(id: id) {
            if let cached = model.images.cachedDisplay(id) {
                image = cached.image
                return
            }
            guard let item = model.item(id), let source = model.source else { return }
            image = await model.images.thumbnail(for: item, source: source)
        }
    }
}

/// The detail lines of the quick look (pure, so the wording can be tested). Words from the design spec:
/// Kept, Rejected, Undecided, Suggested; the eye is named only for animals.
enum CullQuickLookText {
    static func lines(item: CullItem?, decision: CullDecision, rank: FrameRank?, position: String? = nil,
                      namesEye: Bool) -> [String] {
        var lines: [String] = []
        let state: String
        switch decision {
        case .keep: state = "Kept"
        case .reject: state = "Rejected"
        case .undecided: state = "Undecided"
        }
        var first = position.map { "Frame \($0) \u{00B7} \(state)" } ?? state
        if decision == .undecided, let suggestion = rank?.suggestion, suggestion == .best || suggestion == .keep {
            first += " \u{00B7} Suggested"
        }
        lines.append(first)
        if let date = item?.captureDate {
            lines.append(date.formatted(date: .abbreviated, time: .standard))
        }
        if let camera = item?.cameraName { lines.append(camera) }
        if let rank, rank.suggestion != .pending, rank.suggestion != .failed {
            lines.append(rank.sharpnessRank == 1 ? "Appears sharpest of its burst" : "Sharpness: number \(rank.sharpnessRank) in its burst (estimated)")
            if namesEye, let eye = rank.eye { lines.append(eye.label) }
        }
        return lines
    }
}

extension View {
    /// Adds the quick-look preview to a thumbnail's press-and-hold menu.
    func cullQuickLook<Items: View>(model: CullSessionModel, id: CullContentID, @ViewBuilder menu: () -> Items) -> some View {
        let items = menu()
        return contextMenu {
            items
        } preview: {
            CullQuickLookPreview(model: model, id: id)
        }
    }

    /// Quick look for a thumbnail that has no menu of its own: the preview and its details.
    func cullQuickLook(model: CullSessionModel, id: CullContentID) -> some View {
        cullQuickLook(model: model, id: id) {
            CullFavoriteMenuButton(model: model, id: id)
        }
    }
}
