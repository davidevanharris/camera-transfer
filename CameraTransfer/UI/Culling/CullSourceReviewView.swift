import SwiftUI
import Photos
import UIKit

/// The review workspace for a source of groups that is not a Cull session (`LTReviewSource`, such as
/// Similar Photos): one group at a time, its photos large with zoom, Keep and Reject of equal size,
/// the source's evidence-worded reason, and the source's own final step after the last group (add the
/// rejected photos to an album, or Not Now). Decisions are the source's app decisions; nothing here
/// deletes anything or changes Photos except through the source's final action.
struct CullSourceReviewView: View {
    let source: any LTReviewSource

    @State private var groupIndex: Int
    @State private var current: String?
    @State private var images: [String: UIImage] = [:]
    @State private var thumbnails: [String: UIImage] = [:]
    @State private var zoom = CullZoomState()
    @State private var showFinish = false
    /// Bumped after each decision so the view re-reads the source (it may not be observable).
    @State private var revision = 0
    /// The filmstrip moving under a finger: its tick, and the full photo waits until it slows.
    @State private var scrubber = BurstScrubber()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    init(source: any LTReviewSource, startGroup: String? = nil) {
        self.source = source
        let ids = source.reviewGroupIDs
        _groupIndex = State(initialValue: startGroup.flatMap { ids.firstIndex(of: $0) } ?? 0)
    }

    private var groupIDs: [String] { source.reviewGroupIDs }
    private var groupID: String? { groupIDs.indices.contains(groupIndex) ? groupIDs[groupIndex] : nil }
    private var items: [String] { groupID.map { source.reviewItems(inGroup: $0) } ?? [] }
    private var currentID: String? { current.flatMap { items.contains($0) ? $0 : nil } ?? items.first }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let groupID, let id = currentID {
                photo(id, group: groupID)
                reason(groupID)
                filmstrip(group: groupID)
                decisions(id)
            } else {
                ContentUnavailableView("Nothing to Review", systemImage: "square.stack",
                                       description: Text("There are no groups left in \(source.reviewTitle)."))
                    .foregroundStyle(.white)
            }
            // Undo messages go to the shell's slot (UndoCenter), shown by the tab this is pushed in.
        }
        .cullWorkspace()
        .navigationBarBackButtonHidden(false)
        .toolbar(.hidden, for: .tabBar)
        .task(id: currentID) { await load() }
        .task(id: groupID) { await loadThumbnails() }
        .sheet(isPresented: $showFinish) { finishSheet }
        // iOS asks for memory back, or the app goes to the background: only the photo shown stays decoded.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            releaseForMemory()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            releaseForMemory()
        }
    }

    private func releaseForMemory() {
        images = CullSourceReviewMemory.kept(images, only: currentID.map { [$0] } ?? [])
        thumbnails = CullSourceReviewMemory.kept(thumbnails, only: items)
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(source.reviewTitle).font(.headline)
                Text(groupIDs.isEmpty ? "" : "Group \(groupIndex + 1) of \(groupIDs.count)")
                    .font(.footnote)
                    .monospaced()
                    .foregroundStyle(.secondary)
            }
            Spacer()
            // Same rule as Cull's Finish: greyed out (with a hint that says why) until something is marked.
            let state = finishState
            Button(CullFinishWording.buttonTitle) { showFinish = true }
                .font(.headline)
                .frame(minHeight: 44)
                .disabled(state == .disabled)
                .accessibilityHint(CullFinishWording.accessibilityHint(state))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private func photo(_ id: String, group: String) -> some View {
        // The photos before and after this one, so a swipe slides the next photo in under the finger
        // (a small preview is enough while it moves).
        let index = items.firstIndex(of: id)
        let previousID = index.flatMap { $0 > 0 ? items[$0 - 1] : nil }
        let nextID = index.flatMap { $0 + 1 < items.count ? items[$0 + 1] : nil }
        return ZStack(alignment: .topLeading) {
            // The 240 px thumbnail is only a stand-in (at Fit): zoom applies to the full photo.
            ZoomableImageView(image: images[id],
                              scale: zoom.scale,
                              centre: zoom.centre,
                              revision: zoom.revision,
                              onSwipe: { swipe in handleSwipe(swipe, id: id) },
                              onDoubleTap: { point in toggleZoom(at: point) },
                              onUserZoom: { scale, centre in
                                  zoom.scale = scale
                                  zoom.centre = centre
                              },
                              previousImage: previousID.flatMap { images[$0] ?? thumbnails[$0] },
                              nextImage: nextID.flatMap { images[$0] ?? thumbnails[$0] },
                              neighboursAreReduced: true,
                              placeholder: images[id] == nil ? thumbnails[id] : nil,
                              canGoPrevious: previousID != nil,
                              canGoNext: nextID != nil,
                              frameKey: id)
                .accessibilityLabel(photoLabel(id, group: group))
                .accessibilityAction(named: "Keep") { decide(.keep, id: id) }
                .accessibilityAction(named: "Reject") { decide(.reject, id: id) }
            badge(id, group: group)
                .padding(8)
        }
        .frame(maxHeight: .infinity)
        .clipped()
    }

    @ViewBuilder
    private func badge(_ id: String, group: String) -> some View {
        let _ = revision
        switch source.reviewDecision(for: id) {
        case .keep:
            Label("Kept", systemImage: "checkmark")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(.white, in: Capsule())
                .foregroundStyle(.black)
        case .reject:
            Label("Rejected", systemImage: "xmark")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .overPhotoBackground(Capsule())
                .overlay(Capsule().strokeBorder(.white, lineWidth: 1))
                .foregroundStyle(.white)
        case .undecided:
            if source.reviewSuggestion(inGroup: group) == id {
                Label("Suggested", systemImage: "sparkles")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .overPhotoBackground(Capsule())
                    .foregroundStyle(.white)
            }
        }
    }

    private func reason(_ group: String) -> some View {
        Text(source.reviewReason(inGroup: group))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
    }

    /// The group's photos in a strip that works like the scrubber in Photos (`PhotoStrip`).
    private func filmstrip(group: String) -> some View {
        let _ = revision
        let ids = items
        return PhotoStrip(ids: ids, current: currentID, metrics: PhotoStripMetrics(height: 56), animated: !reduceMotion,
                          onScrollSelect: { id in
                              guard id != currentID else { return }
                              current = id
                              scrubber.ticked()
                          },
                          onScrollingChanged: { scrubber.stripScrolling($0) },
                          accessibilityLabel: "Photos in this group",
                          accessibilityValue: { id in photoLabel(id, group: group, position: ids.firstIndex(of: id)) },
                          onSelect: { id in current = id }) { id, cell in
            Button {
                current = id
            } label: {
                ZStack {
                    Color(white: 0.15)
                    if let thumb = thumbnails[id] {
                        Image(uiImage: thumb).resizable().scaledToFill()
                    }
                }
                .frame(width: cell.width, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .opacity(source.reviewDecision(for: id) == .reject ? 0.42 : 1)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 6)
    }

    private func decisions(_ id: String) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                decisionButton("Reject", symbol: "xmark", tint: Color(white: 0.25)) { decide(.reject, id: id) }
                decisionButton("Keep", symbol: "checkmark", tint: .accentColor) { decide(.keep, id: id) }
            }
            HStack {
                Button("Previous Group") { move(-1) }
                    .disabled(groupIndex == 0)
                Spacer()
                let isLast = groupIndex + 1 >= groupIDs.count
                Button(isLast ? CullFinishWording.buttonTitle : "Next Group") {
                    if isLast { showFinish = true } else { move(1) }
                }
                .disabled(isLast && finishState == .disabled)
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func decisionButton(_ title: String, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: typeSize.isAccessibilitySize ? 72 : 64)
        }
        .buttonStyle(.borderedProminent)
        .foregroundStyle(Color.dsOnAccent)
        .tint(tint)
    }

    /// Kept, rejected and not reviewed across every group (re-read after each decision).
    private var totals: CullFinishWording.SourceTotals {
        let _ = revision
        return CullFinishWording.sourceTotals(groupIDs.flatMap { source.reviewItems(inGroup: $0) }.map(source.reviewDecision(for:)))
    }

    private var finishState: CullFinishWording.ButtonState {
        let totals = totals
        return CullFinishWording.buttonState(kept: totals.kept, rejected: totals.rejected)
    }

    /// The source's own final actions (never a delete), worded like Cull's Finish sheet: what it is for, the
    /// counts, and only the rows that apply.
    private var finishSheet: some View {
        let totals = totals
        return NavigationStack {
            Group {
                if CullFinishWording.isEmpty(kept: totals.kept, rejected: totals.rejected) {
                    ContentUnavailableView(CullFinishWording.emptyTitle, systemImage: "checkmark.circle",
                                           description: Text(CullFinishWording.sourceEmptyMessage))
                } else {
                    List {
                        Section {
                            Text(CullFinishWording.sourceLead(rejected: totals.rejected))
                                .font(.headline)
                            Text(CullFinishWording.countsLine(kept: totals.kept, rejected: totals.rejected,
                                                              notReviewed: totals.notReviewed))
                                .monospaced()
                            Text(CullFinishWording.sourceUntouched)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Section {
                            ForEach(Array(source.reviewFinalActions.enumerated()), id: \.offset) { _, action in
                                Button {
                                    source.performReviewFinalAction(action)
                                    showFinish = false
                                    if case .notNow = action { dismiss() }
                                    revision += 1
                                } label: {
                                    Text(title(action))
                                        .font(.headline)
                                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(CullFinishWording.sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    CloseButton { showFinish = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func title(_ action: LTReviewFinalAction) -> String {
        switch action {
        case .addRejectedToAlbum(let count, let album): return CullFinishWording.addRejectsTitle(rejected: count, album: album)
        case .notNow: return "Not Now"
        }
    }

    // MARK: Behaviour

    private func photoLabel(_ id: String, group: String, position: Int? = nil) -> String {
        var parts: [String] = []
        if let index = position ?? items.firstIndex(of: id) { parts.append("Photo \(index + 1) of \(items.count)") }
        if source.reviewSuggestion(inGroup: group) == id { parts.append("suggested") }
        switch source.reviewDecision(for: id) {
        case .keep: parts.append("kept")
        case .reject: parts.append("rejected")
        case .undecided: parts.append("undecided")
        }
        return parts.joined(separator: ", ")
    }

    private func decide(_ decision: LTDecision, id: String) {
        let previous = source.reviewDecision(for: id)
        source.setReviewDecision(decision, for: id)
        CullHaptics.play(.decision)
        revision += 1
        let source = self.source
        // The source may not be observable: Undo also bumps `revision` so the Kept / Rejected badge and the
        // filmstrip dimming show the restored decision at once.
        let refresh = $revision
        UndoCenter.shared.post(decision == .keep ? "Kept photo \((items.firstIndex(of: id) ?? 0) + 1)" : "Rejected photo \((items.firstIndex(of: id) ?? 0) + 1)") {
            source.setReviewDecision(previous, for: id)
            refresh.wrappedValue += 1
        }
        // Next undecided photo of the group, then the next group.
        if let next = items.first(where: { source.reviewDecision(for: $0) == .undecided }) {
            current = next
        } else if groupIndex + 1 < groupIDs.count {
            CullHaptics.play(.success)
            move(1)
        } else {
            CullHaptics.play(.success)
            showFinish = true
        }
    }

    private func handleSwipe(_ swipe: ZoomSwipe, id: String) {
        switch swipe {
        case .up: decide(.keep, id: id)
        case .down: decide(.reject, id: id)
        case .left, .right:
            guard let index = items.firstIndex(of: id) else { return }
            let target = index + (swipe == .left ? 1 : -1)
            if items.indices.contains(target) { current = items[target] }
        }
    }

    private func toggleZoom(at point: CGPoint) {
        var next = zoom
        next.revision += 1
        if next.isZoomed {
            next.scale = nil
        } else {
            next.scale = 1
            next.centre = point
        }
        zoom = next
        CullHaptics.play(.detent)
    }

    private func move(_ offset: Int) {
        let target = groupIndex + offset
        guard groupIDs.indices.contains(target) else { return }
        groupIndex = target
        current = nil
        zoom = CullZoomState(revision: zoom.revision + 1)
    }

    // MARK: Loading (Photos, on this device only)

    private func asset(_ id: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    private func load() async {
        guard let id = currentID else { return }
        // Only the photo shown and the one on each side stay decoded (a 3000 px photo is about 36 MB;
        // a group of 30 look-alikes held at once was several hundred MB).
        let keep = CullViewerRules.retained(around: id, in: items)
        images = images.filter { keep.contains($0.key) }
        guard images[id] == nil, let asset = asset(id) else { return }
        // Scrubbing the strip: the thumbnail shows at once; the full photo only once the strip rests.
        if let delay = scrubber.fullImageDelay(playing: false), delay > 0 {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            if Task.isCancelled { return }
        }
        let result = await PhotosImageRequest.request(asset, targetSize: CGSize(width: 3000, height: 3000),
                                                      deliveryMode: .highQuality, network: false)
        // Moved on meanwhile: this photo is no longer shown, so it is not kept.
        guard !Task.isCancelled, let image = result.image else { return }
        images[id] = UIImage(cgImage: image)
    }

    private func loadThumbnails() async {
        // Only this group's thumbnails stay: kept for every group seen, a long review held thousands.
        thumbnails = CullSourceReviewMemory.kept(thumbnails, only: items)
        for id in items where thumbnails[id] == nil {
            guard let asset = asset(id) else { continue }
            let result = await PhotosImageRequest.request(asset, targetSize: CGSize(width: 240, height: 240),
                                                          deliveryMode: .opportunisticSingle, network: false)
            if Task.isCancelled { return }
            if let image = result.image { thumbnails[id] = UIImage(cgImage: image) }
        }
    }
}

/// What the review of a group source keeps decoded (pure, for tests).
enum CullSourceReviewMemory {
    static func kept<Image>(_ images: [String: Image], only ids: [String]) -> [String: Image] {
        let wanted = Set(ids)
        return images.filter { wanted.contains($0.key) }
    }
}
