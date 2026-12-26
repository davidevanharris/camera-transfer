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
    /// What to show: the row with its strip under it, or (Burst Review's band on a wide iPad) only the switch,
    /// or only the open strip, which the band lays over the bottom of the photo.
    var part: Part = .all
    let onSelect: (CullContentID) -> Void

    enum Part { case all, toggle, content }

    @AppStorage(BurstHeadStrip.expandedKey) private var expanded = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption) private var cellSize: CGFloat = 88
    /// The sharpness caption under each crop, its spacing and the strip's padding.
    @ScaledMetric(relativeTo: .caption2) private var stripCaptionHeight: CGFloat = 26

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if part != .content { toggle }
            if expanded && part != .toggle { content }
        }
        .padding(.horizontal, part == .toggle ? 0 : Spacing.screen)
    }

    private var toggle: some View {
        Button {
            if reduceMotion { expanded.toggle() } else { withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() } }
        } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .font(.footnote.weight(.semibold))
                Text("Close-ups")
                    .font(.dsFootnote.weight(.semibold))
                if part != .toggle { Spacer(minLength: 0) }
            }
            .frame(minHeight: HitTarget.minimum)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel("Close-ups")
        .accessibilityValue(expanded ? "Shown" : "Hidden")
        .accessibilityHint("Shows a close-up of each frame to compare sharpness")
    }

    @ViewBuilder
    private var content: some View {
        // Always something to see: the crops, or a plain line saying why there are none. The strip has its
        // own height, so a crowded column cannot squeeze it to nothing (a tap on the row then showed nothing).
        let decided = CloseUpsContent.decide(subjects: burst.frameIDs.map { id in
            model.analyses[id].map { $0.subjectMethod != .centre }
        })
        if let line = decided.line {
            Text(line)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, Spacing.xs)
        } else {
            strip
                .frame(height: cellSize + stripCaptionHeight)
        }
    }

    private var strip: some View {
        let frames = burst.frameIDs
        let isPerson = burst.kind.map { $0.kind == .person }
        let inputs = Dictionary(frames.map { id in
            (id, HeadCropInputs(analysis: model.analyses[id], eyeAnchor: model.anchor(for: id), isPerson: isPerson))
        }, uniquingKeysWith: { first, _ in first })
        let percents = HeadCloseUp.relativeSharpness(inputs.mapValues(\.sharpness))
        let pixelEdge = min(400, Int((cellSize * max(1, displayScale)).rounded()))
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: Spacing.s) {
                    ForEach(Array(frames.enumerated()), id: \.element) { index, id in
                        let dims = Self.bestImage(id, in: model.images)?.cgImage.map { (w: $0.width, h: $0.height) }
                        HeadCropCell(id: id, inputs: inputs[id] ?? HeadCropInputs(), images: model.images,
                                     imageWidth: dims?.w ?? 0, imageHeight: dims?.h ?? 0, refresh: refresh,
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
        if animated && !reduceMotion {
            withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
        } else {
            proxy.scrollTo(id, anchor: .center)
        }
    }

    /// The sharpest image of the frame already in memory (never a new decode).
    @MainActor static func bestImage(_ id: CullContentID, in images: CullImageCache) -> UIImage? {
        images.cachedDisplay(id)?.image ?? images.cachedReduced(id) ?? images.cachedScrub(id) ?? images.cachedThumbnail(id)
    }
}

/// Close-up work shared by every strip: at most two crops are cut at once, off the main thread.
enum HeadCropWork {
    static let gate = CropWorkGate(limit: 2)
}

/// One close-up: cut and scaled off the main thread from an image already decoded; cut again when a sharper
/// copy of the frame arrives. The cell keeps only the image's size, never the image: the large frame stays in
/// the cache (which may let it go) and is looked up only for the moment the crop is cut.
private struct HeadCropCell: View {
    let id: CullContentID
    let inputs: HeadCropInputs
    let images: CullImageCache
    let imageWidth: Int
    let imageHeight: Int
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
        Key(inputs: inputs, width: imageWidth, height: imageHeight, pixelEdge: pixelEdge)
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
                    .font(.caption2.monospaced())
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

    /// Runs in the cell's `.task(id:)`: cancelled when the cell scrolls away or its key changes. Waits for one of
    /// the shared slots first (a cancelled waiter never runs), and cancels the off-main work with the task.
    @MainActor private func makeCrop() async {
        guard imageWidth > 0, imageHeight > 0 else { return }
        let gate = HeadCropWork.gate
        do { try await gate.acquire() } catch { return }
        // Looked up only now, after waiting, so a queued cell holds no large image.
        guard !Task.isCancelled, let cg = BurstHeadStrip.bestImage(id, in: images)?.cgImage, cg.width > 0, cg.height > 0 else {
            await gate.release()
            return
        }
        let inputs = inputs
        let edge = pixelEdge
        let job = Task.detached(priority: .userInitiated) { () -> (CGImage, HeadCropSource)? in
            guard !Task.isCancelled else { return nil }
            let plan = HeadCloseUp.crop(inputs, width: Double(cg.width), height: Double(cg.height))
            let rect = HeadCloseUp.pixelRect(plan.rect, width: cg.width, height: cg.height)
            // Always a new small bitmap: a crop larger than the cell is scaled into its own bitmap (the shared
            // `cropping` view is dropped at once), a smaller one is copied, so the close-up never keeps the frame's
            // large image alive.
            let small: CGImage?
            if max(rect.width, rect.height) > CGFloat(edge), let shared = cg.cropping(to: rect) {
                small = CullImageResize.downsample(shared, maxLongEdge: edge)
            } else {
                small = CullImageResize.copyCrop(cg, rect: rect)
            }
            return small.map { ($0, plan.source) }
        }
        let result = await withTaskCancellationHandler {
            await job.value
        } onCancel: {
            job.cancel()
        }
        await gate.release()
        guard !Task.isCancelled, let result else { return }
        crop = UIImage(cgImage: result.0)
        source = result.1
    }
}
