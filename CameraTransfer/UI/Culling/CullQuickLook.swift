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

/// Which photo the pinned Quick Look shows, among which (the grid it was opened from).
struct CullLookTarget: Identifiable, Equatable {
    let id: CullContentID
    let among: [CullContentID]
}

/// Quick Look, pinned (design spec v2, screen 15): opened with a tile's Look button. Close, Previous,
/// Next and Open Full Screen; looking never changes a decision.
struct CullLookView: View {
    let model: CullSessionModel
    let among: [CullContentID]
    let onOpenFullScreen: (CullContentID) -> Void

    @State private var current: CullContentID
    @State private var image: UIImage?
    @Environment(\.dismiss) private var dismiss

    init(model: CullSessionModel, target: CullLookTarget, onOpenFullScreen: @escaping (CullContentID) -> Void) {
        self.model = model
        self.among = target.among.isEmpty ? [target.id] : target.among
        self.onOpenFullScreen = onOpenFullScreen
        _current = State(initialValue: target.id)
    }

    private var index: Int { among.firstIndex(of: current) ?? 0 }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(position)
                    .font(.subheadline.weight(.semibold))
                    .monospaced()
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close")
            }
            ZStack {
                Color.black
                if let image = image ?? model.images.cachedThumbnail(current) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .accessibilityLabel(model.item(current)?.name ?? "Photo")
                } else {
                    ProgressView().tint(.white)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .frame(maxHeight: .infinity)
            Text(CullQuickLookText.lines(item: model.item(current), decision: model.decision(current),
                                         rank: model.burst(current)?.ranks[current], position: nil,
                                         namesEye: model.burst(current)?.kind?.kind == .animal).joined(separator: " \u{00B7} "))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button {
                    move(-1)
                } label: {
                    Label("Previous", systemImage: "chevron.left")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(index == 0)
                Button {
                    move(1)
                } label: {
                    Label("Next", systemImage: "chevron.right")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(index >= among.count - 1)
            }
            .buttonStyle(.bordered)
            Button {
                onOpenFullScreen(current)
            } label: {
                Label("Open Full Screen", systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Color.dsOnAccent)
            Text("Looking does not change any decision.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding()
        .environment(\.colorScheme, .dark)
        .background(CullWorkspace.surface.ignoresSafeArea())
        .task(id: current) { await load() }
    }

    private var position: String {
        let item = model.item(current)?.name ?? ""
        return among.count > 1 ? "\(index + 1) of \(among.count) \u{00B7} \(item)" : item
    }

    private func move(_ offset: Int) {
        let target = index + offset
        guard among.indices.contains(target) else { return }
        current = among[target]
        CullHaptics.play(.detent)
    }

    private func load() async {
        if let cached = model.images.cachedDisplay(current) {
            image = cached.image
            return
        }
        image = nil
        guard let item = model.item(current), let source = model.source else { return }
        let id = current
        if let display = await model.images.display(for: item, source: source), id == current {
            image = display.image
        }
    }
}

/// The Look button on a grid tile (44 pt, top-leading).
struct CullLookButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus.magnifyingglass")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(.black.opacity(0.55), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Look")
    }
}
