import SwiftUI
import UIKit

/// "Close-ups": one tight crop per frame of the burst (the eye, else the head, else the subject; people: the
/// detected face), side by side, with each frame's head sharpness under it, so the sharpest eye is found at a
/// glance. Tapping a crop shows that frame. Collapsed by default; the choice is remembered.
///
/// Crops are cut from images the review already decoded (full image, reduced copy, scrub preview or thumbnail,
/// the sharpest there is): this view never decodes a photo itself. It reads only cached analysis.
struct BurstHeadStrip: View {
    static let expandedKey = "cullShowHeadCloseUps"

    let model: CullSessionModel
    let burst: CullBurstState
    let current: CullContentID?
    /// Bumped by the review when previews are decoded (the image cache is not observable), so sharper crops
    /// replace soft ones.
    var refresh: Int = 0
    let onSelect: (CullContentID) -> Void

    @AppStorage(BurstHeadStrip.expandedKey) private var expanded = false
    @Environment(\.displayScale) private var displayScale
    @ScaledMetric(relativeTo: .caption) private var cellSize: CGFloat = 88

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: Spacing.xs) {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .font(.footnote.weight(.semibold))
                    Text("Close-ups")
                        .font(.dsFootnote.weight(.semibold))
                    Spacer(minLength: 0)
                }
                .frame(minHeight: HitTarget.minimum)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Close-ups")
            .accessibilityValue(expanded ? "Shown" : "Hidden")
            .accessibilityHint("Shows a close-up of each frame to compare sharpness")
            if expanded { strip }
        }
        .padding(.horizontal, Spacing.screen)
    }

    private var strip: some View {
        let frames = burst.frameIDs
        let isPerson = burst.kind.map { $0.kind == .person }
        let inputs = Dictionary(uniqueKeysWithValues: frames.map { id in
            (id, HeadCropInputs(analysis: model.analyses[id], eyeAnchor: model.anchor(for: id), isPerson: isPerson))
        })
        let percents = HeadCloseUp.relativeSharpness(inputs.mapValues(\.sharpness))
        let pixelEdge = min(400, Int((cellSize * max(1, displayScale)).rounded()))
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: Spacing.s) {
                    ForEach(Array(frames.enumerated()), id: \.element) { index, id in
                        let image = bestImage(id)
                        HeadCropCell(id: id, inputs: inputs[id] ?? HeadCropInputs(), image: image, refresh: refresh,
                                     pixelEdge: pixelEdge, size: cellSize, percent: percents[id],
                                     isCurrent: id == current, index: index, count: frames.count,
                                     onSelect: onSelect)
                        .id(id)
                    }
                }
                .padding(.vertical, Spacing.xxs)
            }
            .onAppear { scroll(proxy, to: current, animated: false) }
            .onChange(of: current) { _, id in scroll(proxy, to: id, animated: true) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Close-ups")
    }

    private func scroll(_ proxy: ScrollViewProxy, to id: CullContentID?, animated: Bool) {
        guard let id else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
        } else {
            proxy.scrollTo(id, anchor: .center)
        }
    }

    /// The sharpest image of the frame already in memory (never a new decode).
    private func bestImage(_ id: CullContentID) -> UIImage? {
        let images = model.images
        return images.cachedDisplay(id)?.image ?? images.cachedReduced(id) ?? images.cachedScrub(id) ?? images.cachedThumbnail(id)
    }
}

/// One close-up: cut and scaled off the main thread from an image already decoded; cut again when a sharper
/// copy of the frame arrives.
private struct HeadCropCell: View {
    let id: CullContentID
    let inputs: HeadCropInputs
    let image: UIImage?
    let refresh: Int
    let pixelEdge: Int
    let size: CGFloat
    let percent: Int?
    let isCurrent: Bool
    let index: Int
    let count: Int
    let onSelect: (CullContentID) -> Void

    @State private var crop: UIImage?
    @State private var source: HeadCropSource = .centre

    private struct Key: Equatable {
        let inputs: HeadCropInputs
        let width: Int
        let height: Int
        let pixelEdge: Int
    }

    private var key: Key {
        let cg = image?.cgImage
        return Key(inputs: inputs, width: cg?.width ?? 0, height: cg?.height ?? 0, pixelEdge: pixelEdge)
    }

    var body: some View {
        Button {
            onSelect(id)
        } label: {
            VStack(spacing: Spacing.xxs) {
                ZStack {
                    Color.dsInset
                    if let crop {
                        Image(uiImage: crop)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: Radius.thumbnail))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.thumbnail)
                        .strokeBorder(isCurrent ? Color.accentColor : Color.clear, lineWidth: 3)
                }
                Text(HeadCloseUp.sharpnessCaption(percent: percent) ?? " ")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle((percent ?? 0) >= 100 ? Color.primary : Color.secondary)
                    .fontWeight((percent ?? 0) >= 100 ? .semibold : .regular)
                    .lineLimit(1)
                    .frame(width: size)
            }
            .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(HeadCloseUp.accessibilityLabel(index: index, count: count, source: source, percent: percent))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityHint("Shows this frame")
        .task(id: key) { await makeCrop() }
    }

    private func makeCrop() async {
        guard let cg = image?.cgImage, cg.width > 0, cg.height > 0 else { return }
        let inputs = inputs
        let edge = pixelEdge
        let result = await Task.detached(priority: .userInitiated) { () -> (CGImage, HeadCropSource)? in
            let plan = HeadCloseUp.crop(inputs, width: Double(cg.width), height: Double(cg.height))
            let rect = HeadCloseUp.pixelRect(plan.rect, width: cg.width, height: cg.height)
            // A crop larger than the cell is scaled into its own small bitmap; a smaller one is copied, so the
            // close-up never keeps the frame's large image alive.
            let small: CGImage?
            if max(rect.width, rect.height) > CGFloat(edge), let shared = cg.cropping(to: rect) {
                small = CullImageResize.downsample(shared, maxLongEdge: edge)
            } else {
                small = CullImageResize.copyCrop(cg, rect: rect)
            }
            return small.map { ($0, plan.source) }
        }.value
        guard !Task.isCancelled, let result else { return }
        crop = UIImage(cgImage: result.0)
        source = result.1
    }
}
