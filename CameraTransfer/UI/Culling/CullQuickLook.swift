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
                                             eyeAllowed: SubjectWords(model.burst(id)?.kind).allowsAnatomy).joined(separator: "\n"))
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

/// The detail lines of the quick look (pure, so the wording can be tested).
enum CullQuickLookText {
    static func lines(item: CullItem?, decision: CullDecision, rank: FrameRank?, eyeAllowed: Bool) -> [String] {
        var lines: [String] = []
        if let date = item?.captureDate {
            lines.append(date.formatted(date: .abbreviated, time: .standard))
        }
        if let camera = item?.cameraName { lines.append(camera) }
        switch decision {
        case .keep: lines.append("Kept")
        case .reject: lines.append("Rejected")
        case .undecided: lines.append(rank.map { "Not decided \u{00B7} suggested: \($0.suggestion.label.lowercased())" } ?? "Not decided")
        }
        if let rank, rank.suggestion != .pending, rank.suggestion != .failed {
            lines.append("Sharpness #\(rank.sharpnessRank) in its burst (\(Int((rank.relativeSharpness * 100).rounded()))%)")
            if eyeAllowed, let eye = rank.eye { lines.append(eye.label) }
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
