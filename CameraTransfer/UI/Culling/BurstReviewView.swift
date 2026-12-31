import SwiftUI
import UIKit

extension SettingsKey {
    /// Review: focus-peaking overlay (off by default).
    static let cullShowPeaking = "cullShowPeaking"
    /// Review: "why" caption on the image (on by default).
    static let cullShowWhy = "cullShowWhy"
    /// Review: the box around the part of the photo a species or kind guess names (on by default).
    static let cullShowSubjectBox = "cullShowSubjectBox"
}

/// Reviews one burst: large image with zoom shared by every frame of the burst (step through frames at
/// the same zoom and position), optional head-lock, 2-up to 4-up compare with synchronised zoom, focus
/// peaking, a "why" caption, filmstrip with badges, keep / reject / clear, undo, manual merge / split,
/// swipes and iPad keyboard shortcuts.
struct BurstReviewView: View {
    let model: CullSessionModel
    let burstID: CullContentID

    @State private var current: CullContentID?
    /// Frames shown beside the current one in compare mode (at most 3).
    @State private var compareIDs: [CullContentID] = []
    @State private var compareMode = false
    @State private var showDetails = false
    /// Panes link by region (the same part of each photo), since Compare with three or four panes shows the
    /// other frames from reduced copies with fewer pixels than the current frame.
    @State private var sync: ZoomSyncGroup = {
        let group = ZoomSyncGroup()
        group.matchesRegion = true
        return group
    }()
    @State private var images: [CullContentID: CullDisplayImage] = [:]
    /// Compare with three or four panes: reduced copies (about 2048 px) of the frames beside the current one.
    @State private var paneCopies: [CullContentID: UIImage] = [:]
    @State private var imageFailures: [CullContentID: String] = [:]
    @State private var peaks: [CullContentID: UIImage] = [:]
    /// Long edge of the image area in pixels (sizes the focus-peaking mask at Fit).
    @State private var viewportLongEdgePixels = 0
    @Environment(\.displayScale) private var displayScale
    @State private var loadedBurst: CullContentID?
    /// The frame the burst opened on, and whether you have moved off it since (scrolled, tapped, swiped,
    /// decided): until you have, the review moves to the best pick once analysis finds it.
    @State private var openedOn: CullContentID?
    @State private var movedInBurst = false
    @AppStorage(SettingsKey.cullHeadLock) private var headLock = false
    @AppStorage(SettingsKey.cullShowPeaking) private var showPeaking = false
    @AppStorage(SettingsKey.cullShowWhy) private var showWhy = true
    @AppStorage(SettingsKey.cullShowSubjectBox) private var showSubjectBox = true
    @AppStorage(SettingsKey.cullShowClipping) private var showClipping = false
    /// The Close-ups row is open (the strip's own setting): the text block's cap grows by the strip.
    @AppStorage(BurstHeadStrip.expandedKey) private var closeUpsExpanded = false
    /// Natural height of the text block under the photo (measured), shown up to `CullReviewLayout`'s cap.
    @State private var detailsHeight: CGFloat = 160
    /// Measured height of the filmstrip and the decisions, so the text block never pushes the photo under its
    /// minimum share.
    @State private var bottomHeight: CGFloat = 180
    /// The band's one-line reason, opened to its full text by a tap.
    @State private var reasonExpanded = false
    /// The clipping warning for the photo on screen (`CullClippingWarningModel`), while it is on.
    @State private var clipping = CullClippingWarningModel()
    @AppStorage(SettingsKey.cullExperimentalComposite) private var experimentalCompositeSwitch = false
    /// Settings › Advanced › Diagnostics: experimental features work only with it on.
    @AppStorage(DiagnosticsSetting.key) private var diagnostics = false
    private var experimentalComposite: Bool { experimentalCompositeSwitch && diagnostics }
    @State private var compositeBurst: GroupCompositeTarget?
    @State private var clipBurst: GroupCompositeTarget?
    @State private var liveBurst: GroupCompositeTarget?
    /// The photo editor (non-destructive; opens Photos items and files kept in this app).
    @State private var editing: CullEditRequest?
    @State private var nearby: NearbyPhotosTarget?
    @State private var showKeys = false
    /// Full-screen viewer (one photo, or two with Compare 2) and the panes it opens with.
    @State private var showFullScreen = false
    @State private var fullScreenStart: CullFullScreenPanes?
    /// "100% on the eye" for a moment after Focus Check.
    @State private var focusNote: String?
    /// A Keep / Reject / Favorite button or key asks the photo to play the same animation as a swipe.
    @State private var swipeRequest: CullSwipeRequest?
    /// Counts up when the neighbouring frames are decoded, so the photo is given them to slide in.
    @State private var neighboursReady = 0
    /// Scrubbing like a Live Photo: the gesture's live state, press-and-hold playback, and the burst's
    /// screen-size previews (bumped as they are decoded; the image cache is not observable).
    @State private var scrubber = BurstScrubber()
    @State private var playing = false
    @State private var heldFrame: CullContentID?
    @State private var previewsReady = 0
    /// Long edge, in pixels, the previews are planned for (about the photo area), and a count bumped by a
    /// memory warning so the preload plans again with the smaller budget.
    @State private var previewPixels = 1200
    @State private var memoryGeneration = 0
    /// Long edge in pixels of the burst's full images, so a preview keeps the same zoom and position.
    @State private var fullLongEdge: CGFloat?
    /// "All bursts reviewed" over the review: Next on the last burst found nowhere to go (CullBurstsEndView).
    @State private var allReviewed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.isCompactHeight) private var compactHeight

    /// Key letters on buttons only on a wide layout with a hardware keyboard (iPad), never on a phone.
    private var showsKeyHints: Bool { HardwareKeyboard.shared.isConnected && sizeClass == .regular }

    @FocusState private var keyFocus: Bool

    private var burst: CullBurstState? { model.burst(burstID) }

    /// Everything the "Burst and view options" menu shows, so it is rebuilt (and closed) only when that
    /// changes, not on every analysis batch.
    private struct OptionsMenuKey: Equatable {
        let burst: CullContentID
        let frames: [CullContentID]
        let isReady: Bool
        let rejectRestTitle: String
        let canMergePrevious: Bool
        let canMergeNext: Bool
        let isFullyRejected: Bool
        let isStack: Bool
        let stackChosen: Bool
        let showsComposite: Bool
        let current: CullContentID?
        let blurIntentional: Bool
        let photosSource: Bool
        let canUseAlbums: Bool
        let headLock: Bool
        let peaking: Bool
        let showWhy: Bool
        let subjectBox: Bool
        let clipping: Bool
        let acceptTitle: String
        let canAccept: Bool
        let showsAccept: Bool
    }

    private struct StackMenuKey: Equatable {
        let burst: CullContentID
        let option: FocusStackOption
    }

    private struct FramesMenuKey: Equatable {
        let frames: [CullContentID]
        let chosen: [CullContentID]
        let current: CullContentID?
    }

    /// Frames on screen: the current one, then the compare frames.
    private var paneIDs: [CullContentID] {
        guard let current else { return [] }
        guard compareMode else { return [current] }
        return [current] + compareIDs.filter { $0 != current }.prefix(3)
    }

    private var loadKey: String {
        // Peaking is computed at viewport size at Fit and at full mask size zoomed in: crossing between them
        // recomputes it.
        paneIDs.map(\.rawValue).joined(separator: "|") + (showPeaking ? "|peak" + (model.zoom.scale != nil ? "z" : "f") : "")
            + (playing ? "|playing" : "")
    }

    var body: some View {
        let _ = SampleTicker.watch()
        Group {
            if let burst {
                GeometryReader { geometry in
                    let wide = geometry.size.width >= 700
                    // The photo first (CullReviewLayout): it takes every point the controls leave; the text block is
                    // capped and scrolls past the cap; the filmstrip and decisions keep their own height at the bottom.
                    let detailsCap = CGFloat(CullReviewLayout.detailsMaxHeight(columnHeight: Double(geometry.size.height),
                                                                              sizeIndex: typeSize.layoutIndex,
                                                                              closeUpsExpanded: closeUpsExpanded,
                                                                              columnWidth: Double(geometry.size.width)))
                    let band = CullReviewLayout.arrangement(columnWidth: Double(geometry.size.width),
                                                            columnHeight: Double(geometry.size.height),
                                                            sizeIndex: typeSize.layoutIndex) == .band
                    let minimumPhoto = geometry.size.height * CGFloat(CullReviewLayout.minimumPhotoShare)
                    // The text block gives way first: never so tall that the photo drops under its minimum share.
                    let detailsRoom = max(0, geometry.size.height - minimumPhoto - bottomHeight)
                    let sideRail = CompactHeightLayout.usesSideRail(compactHeight: compactHeight, width: geometry.size.width,
                                                                    height: geometry.size.height)
                    Group {
                    if sideRail {
                        // Phone landscape: the photo keeps the full height; the words, view tools, frames and
                        // decisions are in the rail beside it (it scrolls when they are taller than the screen).
                        let railWidth = CGFloat(CompactHeightLayout.railWidth(containerWidth: Double(geometry.size.width),
                                                                              sizeIndex: typeSize.layoutIndex))
                        SideRailLayout(width: geometry.size.width, railScrolls: false) {
                            imageArea(burst: burst, wide: false)
                                .id(burst.id)
                                .overlay(alignment: .bottom) {
                                    UndoBanner(center: UndoCenter.shared, commandZ: false)
                                        .padding(.bottom, 8)
                                }
                                .overlay(alignment: .top) {
                                    if let focusNote {
                                        Text(focusNote)
                                            .font(.subheadline.weight(.semibold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .overPhotoBackground(Capsule())
                                            .foregroundStyle(.white)
                                            .padding(.top, 8)
                                            .allowsHitTesting(false)
                                            .transition(.opacity)
                                    }
                                }
                        } rail: {
                            // The words, view tools and close-ups scroll from the top (the first line is never
                            // under the bar); the frames and the decisions stay pinned at the bottom, always
                            // in reach on the smallest iPhone on its side.
                            VStack(spacing: 0) {
                                ScrollView(.vertical) {
                                    details(burst: burst, wide: false, rail: true)
                                        .frame(maxWidth: .infinity)
                                }
                                .scrollBounceBehavior(.basedOnSize)
                                .defaultScrollAnchor(.top)
                                // Burst Actions as a symbol beside the frames: the Keep Best buttons keep the
                                // row below to themselves and their words to one line.
                                HStack(spacing: Spacing.xs) {
                                    // Its own width: a narrower frame pushed the button out over the rail's edge.
                                    burstActions(burst: burst, width: HitTarget.minimum, menuIconOnly: true)
                                        .fixedSize()
                                        .padding(.leading, Spacing.l)
                                    filmstrip(burst: burst, thumbSize: 44, width: railWidth - HitTarget.minimum, compact: true)
                                }
                                decisionBar(burst: burst, width: railWidth, rail: true)
                            }
                        }
                    } else {
                    VStack(spacing: 0) {
                        imageArea(burst: burst, wide: wide)
                            // A new photo view for each burst: nothing the previous burst's photo showed or
                            // was animating (a swipe's incoming frame, its zoom) carries over to the next.
                            .id(burst.id)
                            .frame(minHeight: minimumPhoto, maxHeight: .infinity)
                            // Cull is immersive (the shell's slot steps aside): the Undo message shows here. In the
                            // band the open Close-ups strip lies over the bottom of the photo instead of shrinking it.
                            .overlay(alignment: .bottom) {
                                VStack(spacing: Spacing.s) {
                                    UndoBanner(center: UndoCenter.shared, commandZ: false)
                                    if band && closeUpsExpanded {
                                        BurstHeadStrip(model: model, burst: burst, current: current, refresh: images.count,
                                                       part: .content) { id in current = id }
                                            .padding(.vertical, Spacing.s)
                                            .background(.black.opacity(0.72))
                                    }
                                }
                                .padding(.bottom, band && closeUpsExpanded ? 0 : 8)
                            }
                            .overlay(alignment: .top) {
                                if let focusNote {
                                    Text(focusNote)
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .overPhotoBackground(Capsule())
                                        .foregroundStyle(.white)
                                        .padding(.top, 8)
                                        .allowsHitTesting(false)
                                        .transition(.opacity)
                                }
                            }
                        ScrollView(.vertical) {
                            Group {
                                if band { bandDetails(burst: burst) } else { details(burst: burst, wide: wide) }
                            }
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { detailsHeight = $0 }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(height: min(detailsHeight, band ? detailsHeight : detailsCap, detailsRoom))
                        VStack(spacing: 0) {
                            filmstrip(burst: burst, thumbSize: CGFloat(CullReviewLayout.filmstripThumb(columnWidth: Double(geometry.size.width),
                                                                                                      columnHeight: Double(geometry.size.height),
                                                                                                      sizeIndex: typeSize.layoutIndex)),
                                      width: geometry.size.width, compact: band)
                            decisionBar(burst: burst, width: geometry.size.width, compact: band)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomHeight = $0 }
                    }
                    }
                    }
                    .onAppear {
                        viewportLongEdgePixels = Int(max(geometry.size.width, geometry.size.height) * displayScale)
                        previewPixels = Int(min(geometry.size.width, geometry.size.height) * displayScale)
                    }
                    .onChange(of: geometry.size) { _, size in
                        viewportLongEdgePixels = Int(max(size.width, size.height) * displayScale)
                        previewPixels = Int(min(size.width, size.height) * displayScale)
                    }
                }
                // The review's own key shortcuts are off while anything it presented has the keyboard: the
                // full-screen viewer, the photo editor, Photos Near This One.
                .background {
                    if ShortcutCover.presenterKeysOn(covers: [showFullScreen, editing != nil, nearby != nil]) {
                        shortcuts(burst: burst)
                    }
                }
                .focusable()
                .focusEffectDisabled()
                .focused($keyFocus)
                // Repeats too: a held left / right arrow runs through the frames (only frame steps repeat).
                .onKeyPress(phases: [.down, .repeat]) { press in handleArrow(press, burst: burst) }
                .task(id: BurstScrubPreload.key(model: model, burst: burst.id, frames: burst.frameIDs, current: current,
                                                viewportPixels: previewPixels, generation: memoryGeneration)) {
                    await BurstScrubPreload.run(model: model, frames: burst.frameIDs, current: current,
                                                viewportPixels: previewPixels) { id in
                        // The frame on screen shows its preview at once instead of its thumbnail.
                        if id == current { previewsReady += 1 }
                    }
                    previewsReady += 1
                }
                .onDisappear {
                    stopPlayback(returning: false)
                    scrubber.cancelAll()
                }
                .onAppear {
                    resetIfNeeded(burst)
                    keyFocus = true
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    releaseForMemory()
                    reloadAroundCurrent()
                }
                // Leaving the app: the same, so the app holds as little as it can while it is in the background, but
                // nothing is loaded again until it is back in front.
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                    releaseForMemory()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                    reloadAroundCurrent()
                }
                .onChange(of: compareMode) { _, _ in keyFocus = true }
                .onChange(of: current) { _, id in
                    keyFocus = true
                    if id != openedOn { movedInBurst = true }
                }
                .onChange(of: burst.bestID) { _, _ in moveToPickIfUntouched() }
                .onChange(of: burst.frameIDs) { _, _ in keepCurrentInBurst() }
                .onChange(of: burstID) { _, _ in
                    swipeRequest = nil
                    stopPlayback(returning: false)
                    scrubber.cancelAll()
                    fullLongEdge = nil
                    if let burst = self.burst { resetIfNeeded(burst) }
                    keyFocus = true
                }
                .onChange(of: headLock) { _, value in sync.headLock = value }
                .cullClippingWarning(clipping, enabled: showClipping, id: current,
                                     image: current.flatMap { displayImage($0) },
                                     analysis: current.flatMap { model.analyses[$0] })
                .dsInlineTitle(title(burst))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar(burst: burst) }
            } else {
                ContentUnavailableView("Burst Not Found", systemImage: "photo.stack",
                                       description: Text("It may have been regrouped. Pick a burst from the list."))
            }
        }
        // Every sheet, cover and dialog hangs on the screen's root, not on the branch that shows the burst:
        // the burst can be missing for a moment (regrouped, filtered out) and a presentation attached
        // inside it would be dropped while shown.
        .sheet(isPresented: $showKeys) { CullShortcutsSheet() }
        .cullPhotoEditor($editing)
        .cullNearbyPhotos($nearby)
        .fullScreenCover(isPresented: $showFullScreen) {
            if let start = fullScreenStart {
                CullFullScreenViewer(model: model, burstID: burstID, start: start) { panes in
                    closeFullScreen(panes)
                }
            }
        }
        .sheet(item: $compositeBurst) { target in
            GroupCompositeView(session: model, burstID: target.id)
        }
        .sheet(item: $clipBurst) { target in
            BurstVideoSheet(model: model, burstID: target.id)
        }
        .sheet(item: $liveBurst) { target in
            BurstLivePhotoSheet(model: model, burstID: target.id)
        }
        .sheet(isPresented: $showDetails) {
            if let current {
                CullFrameDetailsView(model: model, id: current, rank: burst?.ranks[current])
                    .presentationDetents([.medium, .large])
            }
        }
        .task(id: loadKey) { await loadPanes() }
        .onChange(of: current) { _, id in
            model.reviewNotice = nil
            model.rememberOpenFrame(CullViewerRules.frameToRemember(current: id, openedOn: openedOn, userMoved: movedInBurst))
        }
        .cullWorkspace()
        .shortcutScreen([.burstReview])
        .cullBurstsEnd(model: model, isPresented: $allReviewed)
    }

    /// The bar's title is short (HIG): the time of the burst. What kind of group it is and how many
    /// frames it has are on the line under the photo.
    private func title(_ burst: CullBurstState) -> String {
        if let time = model.item(burst.id)?.captureDate.map({ $0.formatted(date: .omitted, time: .standard) }) { return time }
        return CaptureGroupWording.title(burst.stack) ?? "Burst"
    }

    /// "Similar shots · 81", "Focus stack · 15 frames".
    private func groupLabel(_ burst: CullBurstState) -> String {
        if let stack = burst.stack { return CaptureGroupWording.groupLabel(stack) }
        if let species = model.speciesLine(for: burst) {
            if let rare = model.rareSightingNote(for: burst) { return "\(burst.label) · \(species) · \(rare)" }
            return "\(burst.label) · \(species)"
        }
        return burst.label
    }

    // MARK: Image area

    @ViewBuilder
    private func imageArea(burst: CullBurstState, wide: Bool) -> some View {
        let ids = paneIDs
        switch ids.count {
        case 0:
            Color.black
        case 1:
            carousel(id: ids[0], burst: burst)
        case 2:
            let layout = wide ? AnyLayout(HStackLayout(spacing: 2)) : AnyLayout(VStackLayout(spacing: 2))
            layout {
                pane(id: ids[0], burst: burst, label: "Current")
                pane(id: ids[1], burst: burst, label: "2")
            }
        default:
            VStack(spacing: 2) {
                HStack(spacing: 2) {
                    pane(id: ids[0], burst: burst, label: "Current")
                    pane(id: ids[1], burst: burst, label: "2")
                }
                HStack(spacing: 2) {
                    pane(id: ids[2], burst: burst, label: "3")
                    if ids.count > 3 {
                        pane(id: ids[3], burst: burst, label: "4")
                    } else {
                        Color.black
                    }
                }
            }
        }
    }

    /// One photo, as in Photos: the current frame aspect-fit in the middle, and in the spare width beside it the
    /// frames before and after, dimmed and cut at the edges (`CullReviewLayout.carousel`). Tapping one moves to it
    /// (the same step as the arrow keys, so the filmstrip, the haptic and the scrub tick follow). Zoomed in, the
    /// photo has the whole width and nothing peeks.
    private func carousel(id: CullContentID, burst: CullBurstState) -> some View {
        let index = burst.frameIDs.firstIndex(of: id)
        let previousID = index.flatMap { $0 > 0 ? burst.frameIDs[$0 - 1] : nil }
        let nextID = index.flatMap { $0 + 1 < burst.frameIDs.count ? burst.frameIDs[$0 + 1] : nil }
        let currentImage = neighboursReady >= 0 && previewsReady >= 0
            ? (displayImage(id) ?? BurstHeadStrip.bestImage(id, in: model.images)) : nil
        return GeometryReader { box in
            let plan = CullReviewLayout.carousel(boxWidth: Double(box.size.width), boxHeight: Double(box.size.height),
                                                 aspect: currentImage.flatMap(Self.aspect),
                                                 hasPrevious: previousID != nil, hasNext: nextID != nil,
                                                 zoomed: model.zoom.isZoomed)
            let paneWidth = CGFloat(plan.paneWidth)
            let paneMinX = (box.size.width - paneWidth) / 2
            let gap = CGFloat(CullReviewLayout.neighbourGap)
            ZStack(alignment: .topLeading) {
                Color.black
                if plan.previousVisible > 0, let previousID {
                    neighbourPeek(previousID, burst: burst, offset: -1, height: CGFloat(plan.photoHeight),
                                  visible: CGFloat(plan.previousVisible), x: 0, boxHeight: box.size.height)
                }
                if plan.nextVisible > 0, let nextID {
                    neighbourPeek(nextID, burst: burst, offset: 1, height: CGFloat(plan.photoHeight),
                                  visible: CGFloat(plan.nextVisible), x: paneMinX + paneWidth + gap, boxHeight: box.size.height)
                }
                pane(id: id, burst: burst, label: nil)
                    .frame(width: paneWidth, height: box.size.height)
                    .frame(width: box.size.width, height: box.size.height)
            }
            .frame(width: box.size.width, height: box.size.height)
            .clipped()
        }
    }

    /// A frame beside the current one: at the photo's height, dimmed, cut at the box's edge; a tap moves to it.
    /// Only the visible part is a view (and a tap target), so nothing reaches past the photo's box.
    private func neighbourPeek(_ id: CullContentID, burst: CullBurstState, offset: Int, height: CGFloat,
                               visible: CGFloat, x: CGFloat, boxHeight: CGFloat) -> some View {
        let image = neighboursReady >= 0 && previewsReady >= 0 ? model.images.slideImage(id) : nil
        let aspect = image.flatMap(Self.aspect) ?? 1.5
        let width = height * CGFloat(aspect)
        return Button {
            step(offset, burst: burst)
        } label: {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Color.white.opacity(0.08)
                }
            }
            .frame(width: width, height: height)
            .clipped()
            .overlay(CullDecisionBorder(decision: model.decision(id)))
            .opacity(CullReviewLayout.neighbourOpacity)
            // The previous frame shows its trailing side, the next its leading side, as when sliding.
            .frame(width: min(visible, width), height: height, alignment: offset < 0 ? .trailing : .leading)
            .clipped()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The previous frame's part ends at the gap before the photo.
        .offset(x: offset < 0 ? x + visible - min(visible, width) : x, y: (boxHeight - height) / 2)
        .accessibilityLabel(offset < 0 ? "Previous frame" : "Next frame")
        .accessibilityValue(model.item(id)?.name ?? "")
        .help(offset < 0 ? "Previous frame" : "Next frame")
    }

    private static func aspect(_ image: UIImage) -> Double? {
        let size = pixelSize(image)
        return size.width > 0 && size.height > 0 ? Double(size.width / size.height) : nil
    }

    private func pane(id: CullContentID, burst: CullBurstState, label: String?) -> some View {
        let anchor = model.anchor(for: id)
        let zoom = model.zoom
        let reducedPane = isReducedPane(id)
        let full = reducedPane ? nil : (images[id] ?? model.images.cachedDisplay(id))
        // One photo whose full image is not decoded yet (scrubbing, playing): its screen-size preview stands in
        // at once, at the same zoom and position, until the sharp image replaces it.
        let preview = !reducedPane && full == nil && paneIDs.count == 1 && previewsReady >= 0 ? model.images.scrubImage(id) : nil
        let previewEdge = preview.map { CullViewerRules.longEdge(Self.pixelSize($0)) ?? 0 }
        let image = reducedPane
            ? paneCopies[id].map { CullDisplayImage(image: $0, lowConfidence: false, note: nil) }
            : (full ?? preview.map { CullDisplayImage(image: $0, lowConfidence: false, note: nil) })
        // A reduced copy shows the same part of the photo as the current frame's full-size image.
        let scale = reducedPane
            ? CullViewerRules.scale(zoom.scale, referenceLongEdge: referenceLongEdge,
                                    shownLongEdge: CullViewerRules.longEdge(image.map { Self.pixelSize($0.image) }))
            : (preview != nil
               ? BurstScrub.previewScale(zoom.scale.map(Double.init), fullLongEdge: fullLongEdge.map(Double.init),
                                         previewLongEdge: previewEdge.map(Double.init)).map { CGFloat($0) }
               : zoom.scale)
        // One photo: it is given its neighbours, so a swipe slides the next frame in under the finger
        // and Keep / Reject fly off to the frame the review moves to. Compare panes cross-fade.
        let single = paneIDs.count == 1
        let index = single && neighboursReady >= 0 ? burst.frameIDs.firstIndex(of: id) : nil
        let previousID = index.flatMap { $0 > 0 ? burst.frameIDs[$0 - 1] : nil }
        let nextID = index.flatMap { $0 + 1 < burst.frameIDs.count ? burst.frameIDs[$0 + 1] : nil }
        let afterID = single ? frameAfterDecision(on: id, burst: burst) : nil
        return ZStack(alignment: .topLeading) {
            ZoomableImageView(image: image?.image,
                              overlay: showPeaking ? peaks[id] : (showClipping ? clipping.overlay(for: id) : nil),
                              scale: scale,
                              centre: ZoomMath.paneCentre(shared: zoom.centre, sharedAnchor: zoom.anchor, frameAnchor: anchor, headLock: headLock),
                              revision: zoom.revision,
                              anchor: anchor,
                              sync: paneIDs.count > 1 ? sync : nil,
                              onSwipe: { handleSwipe($0, id: id, burst: burst) },
                              onDoubleTap: { point in doubleTap(at: point, on: id) },
                              onUserZoom: { scale, centre in userZoomed(scale: scale, centre: centre, on: id) },
                              previousImage: previousID.flatMap { model.images.slideImage($0) },
                              nextImage: nextID.flatMap { model.images.slideImage($0) },
                              neighboursAreReduced: true,
                              placeholder: image == nil ? model.images.slideImage(id) : nil,
                              canGoPrevious: !single || previousID != nil,
                              canGoNext: !single || nextID != nil,
                              imageAfterDecision: afterID.flatMap { model.images.slideImage($0) },
                              usesImageAfterDecision: single,
                              request: single ? swipeRequest : nil,
                              frameKey: id.rawValue,
                              // One photo: a sideways drag scrubs through the burst, press and hold plays it.
                              onScrub: single ? { scrubDrag($0, burst: burst) } : nil,
                              onHold: single && burst.count > 1 ? { hold($0) } : nil,
                              // A preview or a reduced copy may zoom further, so it can follow the full image to its limit.
                              zoomLimitFactor: CGFloat(reducedPane
                                  ? BurstScrub.zoomLimitFactor(fullLongEdge: referenceLongEdge.map(Double.init),
                                                               previewLongEdge: CullViewerRules.longEdge(image.map { Self.pixelSize($0.image) }).map(Double.init))
                                  : BurstScrub.zoomLimitFactor(fullLongEdge: preview == nil ? nil : fullLongEdge.map(Double.init),
                                                               previewLongEdge: previewEdge.map(Double.init))),
                              imageIsPreview: preview != nil,
                              regionBox: showSubjectBox ? regionBox(id, burst: burst) : nil)
                .accessibilityLabel(paneAccessibilityLabel(id, burst: burst, label: label))
                .accessibilityHint("Actions available: Keep, Reject, Favorite.")
                .accessibilityAction(named: "Keep") { decide(.keep, id: id, burst: burst, advance: false) }
                .accessibilityAction(named: "Reject") { decide(.reject, id: id, burst: burst, advance: false) }
                .accessibilityAction(named: model.isFavorite(id) ? "Remove Favorite" : "Favorite") {
                    let on = !model.isFavorite(id)
                    model.toggleFavorite(id)
                    CullHeartFeedback.tapped(on: on)
                }
                .accessibilityAction(named: "Clear Mark") { decide(.undecided, id: id, burst: burst, advance: false) }
            if image == nil {
                if let reason = imageFailures[id] {
                    CullImageUnavailable(reason: reason)
                } else if model.images.cachedReduced(id) == nil {
                    ProgressView().tint(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            // Nearby, Crop and Edit for the photo being decided: top right on one photo (as in Quick Review,
            // Full Screen and the Best Photos viewer, clear of the Undo message at the bottom); at the side on
            // a Compare pane (its format and heart are at the top, its reason at the bottom).
            if id == current {
                CullEditButtons(source: model.editSource(for: id), nearby: model.item(id)?.assetIdentifier,
                                showNearby: { nearby = $0 }) { editing = $0 }
                    .padding(Spacing.s)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: label == nil ? .topTrailing : .trailing)
            }
            // One photo: its format at the top left, as Apple Photos marks a photo ("JPEG + RAW"); the clipping
            // badge under it. Compare panes show the format beside their heart.
            VStack(alignment: .leading, spacing: 6) {
                if label == nil, let format = model.item(id)?.format {
                    CullFormatBadge(format: format, full: true)
                }
                if showClipping, clipping.showsBadge(for: id) {
                    CullClippingBadge()
                }
            }
            .padding(Spacing.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: label == nil ? .topLeading : .top)
            // One photo: nothing else covers it (its facts are on the line below, Favorite is beside Keep).
            // Compare: each pane says which frame it is, and has its own Favorite and reason.
            if label != nil {
                paneChip(id: id, burst: burst, label: label)
                    .padding(Spacing.s)
                VStack(alignment: .trailing, spacing: 6) {
                    if let format = model.item(id)?.format {
                        CullFormatBadge(format: format, compact: paneIDs.count > 2, full: true)
                    }
                    CullHeartButton(model: model, id: id, size: paneIDs.count > 2 ? 34 : 44)
                }
                .padding(Spacing.s)
                .frame(maxWidth: .infinity, alignment: .topTrailing)
                if showWhy, let caption = model.caption(for: id) {
                    Text(caption)
                        .font(paneIDs.count > 2 ? .caption2 : .caption)
                        .lineLimit(paneIDs.count > 2 ? 2 : 3)
                        .multilineTextAlignment(.leading)
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .overPhotoBackground(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
                        .foregroundStyle(.white)
                        .padding(Spacing.s)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .accessibilityLabel("Why: \(caption)")
                        .allowsHitTesting(false)
                }
            }
        }
        .overlay(CullDecisionBorder(decision: model.decision(id)))
        .clipped()
        // One photo: press and hold plays the burst (like a Live Photo), so its menu is only on Compare panes;
        // everything in it is also a button (Keep, Reject, Clear, Favorite, Crop, Edit) or in the options menu.
        .modifier(BurstPaneMenu(enabled: paneIDs.count > 1) {
            if id != current {
                Button("Make current") { current = id }
                Button("Remove from compare") { compareIDs.removeAll { $0 == id } }
            }
            CullFavoriteMenuButton(model: model, id: id)
            Button("Keep") { decide(.keep, id: id, burst: burst, advance: false) }
            Button("Reject") { decide(.reject, id: id, burst: burst, advance: false) }
            Button("Clear Mark") { decide(.undecided, id: id, burst: burst, advance: false) }
            if let source = model.editSource(for: id) {
                Button {
                    editing = CullEditRequest(source: source, section: .geometry)
                } label: {
                    Label("Crop", systemImage: "crop")
                }
                Button {
                    editing = CullEditRequest(source: source)
                } label: {
                    Label("Edit", systemImage: "slider.horizontal.3")
                }
            }
            blurButton(id)
            findInPhotosButtons(id)
        })
    }

    private func paneAccessibilityLabel(_ id: CullContentID, burst: CullBurstState, label: String?) -> String {
        var parts: [String] = []
        if let label { parts.append(label) }
        parts.append(model.item(id)?.name ?? "Photo")
        switch model.decision(id) {
        case .keep: parts.append("Kept")
        case .reject: parts.append("Rejected")
        case .undecided:
            if let rank = burst.ranks[id] { parts.append("Suggested: \(rank.suggestionLabel)") }
        }
        if model.isFavorite(id) { parts.append("Favorite") }
        if showWhy, let caption = model.caption(for: id) { parts.append(caption) }
        if showSubjectBox, let box = regionBox(id, burst: burst) { parts.append(box.spoken) }
        return parts.joined(separator: ", ")
    }

    /// Whether the burst has a species or kind guess the review names (the subject box can apply).
    private func hasRegionGuess(_ burst: CullBurstState) -> Bool {
        if model.speciesLine(for: burst) != nil { return true }
        switch burst.kind?.kind {
        case .animal?: return model.countsAsAnimal(burst)
        case .plant?: return true
        default: return false
        }
    }

    /// The stored subject region of this frame, outlined with the guess's name; nil without a guess or without a
    /// stored region (nothing is measured here).
    private func regionBox(_ id: CullContentID, burst: CullBurstState) -> SpeciesRegionBox? {
        guard hasRegionGuess(burst) else { return nil }
        let kind = burst.kind?.kind
        return SpeciesRegionRule.box(analysis: model.analyses[id], guessLine: model.speciesLine(for: burst),
                                     evidence: model.guardedSpeciesEvidence(for: burst),
                                     kind: kind == .animal && !model.countsAsAnimal(burst) ? nil : kind)
    }

    /// "Blur is intentional": keeps the frame; blur no longer counts against it.
    @ViewBuilder
    private func blurButton(_ id: CullContentID) -> some View {
        if model.isBlurIntentional(id) {
            Button {
                model.setBlurIntentional(false, for: id)
            } label: {
                Label("Blur is not intentional", systemImage: "wind")
            }
        } else {
            Button {
                model.setBlurIntentional(true, for: id)
            } label: {
                Label("Blur is intentional (keep)", systemImage: "wind")
            }
        }
    }

    /// "Show in Apple Photos", honestly: iOS has no public way to open Photos at one photo.
    @ViewBuilder
    private func findInPhotosButtons(_ id: CullContentID) -> some View {
        if model.sourceKind == .photos {
            Button {
                Task { model.reviewNotice = await model.putInLookAlbum(id) }
            } label: {
                Label("Put in album \"\(CullPhotosActions.lookAtThisAlbumTitle)\" (to find it in Photos)", systemImage: "rectangle.stack.badge.plus")
            }
            .disabled(!CullPhotosAccess.canUseAlbums)
            Button {
                model.reviewNotice = model.copyFindDetails(id)
            } label: {
                Label("Copy capture date (for the Photos search)", systemImage: "doc.on.doc")
            }
        }
    }

    /// Compare panes: which frame this is and its mark, on one line.
    private func paneChip(id: CullContentID, burst: CullBurstState, label: String?) -> some View {
        let rank = burst.ranks[id]
        let mark = model.mark(id)
        return HStack(spacing: 4) {
            if let label { Text(label).bold() }
            Text(model.item(id)?.name ?? "")
            if let symbol = mark.symbol {
                Image(systemName: symbol).foregroundStyle(CullStyle.tint(mark))
            }
            if let pick = model.pickAlsoShown(id), let symbol = pick.symbol {
                Image(systemName: symbol).foregroundStyle(CullStyle.tint(pick))
            }
            if let rank, rank.suggestion != .pending, rank.suggestion != .failed {
                Text("#\(rank.sharpnessRank)").monospaced()
            }
        }
        .font(.caption)
        .lineLimit(1)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .overPhotoBackground(Capsule())
        .foregroundStyle(.white)
        .allowsHitTesting(false)
    }

    // MARK: Controls

    /// Focus stacks: what was detected, the choice for this stack, and a one-tap override.
    private func stackBar(burst: CullBurstState, stack: FocusStackSet) -> some View {
        HStack(spacing: 10) {
            Label(CaptureGroupWording.barLabel(stack),
                  systemImage: stack.isExposureBracket ? "plusminus.circle" : "square.stack.3d.down.right")
                .foregroundStyle(.purple)
            Spacer()
            let chosen = model.stackOption(for: burst)
            StableMenu(key: StackMenuKey(burst: burst.id, option: chosen)) {
                ForEach(FocusStackOption.allCases) { option in
                    Button {
                        model.setStackOption(option, for: burst)
                    } label: {
                        if chosen == option {
                            Label(option.menuLabel(for: stack), systemImage: "checkmark")
                        } else {
                            Text(option.menuLabel(for: stack))
                        }
                    }
                }
            } label: {
                Text(chosen.menuLabel(for: stack))
            }
            .equatable()
            Button("Treat as normal burst") { model.setStack(false, for: burst) }
                .buttonStyle(.bordered)
                .buttonBorderShape(.roundedRectangle(radius: Radius.button))
        }
        .font(.footnote)
        .padding(.horizontal, Spacing.l)
        .padding(.top, Spacing.s)
    }

    /// Under the photo: what the current frame is and why it is ranked that way, with the view tools
    /// (100%, Compare, Peaking, Details) as one group of icons beside it. On a narrow screen the tools
    /// sit on their own line.
    /// Everything between the photo and the filmstrip: the stack bar, name, facts and reason with the view tools,
    /// notes, and the Close-ups row. Scrolls when it is taller than its share of the column.
    @ViewBuilder
    private func details(burst: CullBurstState, wide: Bool, rail: Bool = false) -> some View {
        VStack(spacing: 0) {
            if let stack = burst.stack {
                stackBar(burst: burst, stack: stack)
            }
            inspectorBar(burst: burst, wide: wide, rail: rail)
            // What the camera recorded for this group (OM High Res, Live ND, focus stacking).
            if let line = model.item(burst.bestID)?.shot?.omCapture?.line {
                Text(line)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Spacing.l)
                    .padding(.bottom, Spacing.xs)
            }
            if let notice = model.reviewNotice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Spacing.l)
                    .padding(.bottom, Spacing.xs)
            }
            TakeOffBannerSlot(model: model, frameIDs: burst.frameIDs,
                              onGoTo: { current = $0 }, onUndoMessage: { showToast($0) })
            BurstHeadStrip(model: model, burst: burst, current: current, refresh: images.count) { id in current = id }
        }
    }

    /// The band (`CullReviewLayout.Arrangement.band`): one compact line of name, mark and facts, the reason on one
    /// line (a tap opens it in full), with the Close-ups switch and the view tools beside them. Rare notes (stack bar,
    /// camera capture line, notices, take-off banner) keep their rows above and below.
    @ViewBuilder
    private func bandDetails(burst: CullBurstState) -> some View {
        VStack(spacing: 0) {
            if let stack = burst.stack {
                stackBar(burst: burst, stack: stack)
            }
            HStack(alignment: .center, spacing: Spacing.m) {
                bandSummary(burst: burst)
                    .frame(maxWidth: .infinity, alignment: .leading)
                BurstHeadStrip(model: model, burst: burst, current: current, refresh: images.count, part: .toggle) { id in current = id }
                    .fixedSize()
                ratingStars()
                viewTools(burst: burst)
            }
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.xxs)
            if let line = model.item(burst.bestID)?.shot?.omCapture?.line {
                Text(line)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Spacing.l)
                    .padding(.bottom, Spacing.xs)
            }
            if let notice = model.reviewNotice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Spacing.l)
                    .padding(.bottom, Spacing.xs)
            }
            TakeOffBannerSlot(model: model, frameIDs: burst.frameIDs,
                              onGoTo: { current = $0 }, onUndoMessage: { showToast($0) })
        }
    }

    /// The band's text: "IMG_4002 ★ Best pick · Frame 2 of 5 · Sharpness #1 (100%) · …" on one line, then the flags
    /// and the reason on one line. The full facts are in Details and VoiceOver.
    @ViewBuilder
    private func bandSummary(burst: CullBurstState) -> some View {
        if let id = current {
            let rank = burst.ranks[id]
            let mark = model.mark(id)
            let image = images[id] ?? model.images.cachedDisplay(id)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: 6) {
                    Text(model.item(id)?.name ?? "Photo")
                        .font(.subheadline.weight(.semibold))
                        .layoutPriority(2)
                    if let symbol = mark.symbol {
                        Image(systemName: symbol)
                            .font(.subheadline)
                            .foregroundStyle(CullStyle.tint(mark))
                            .accessibilityHidden(true)
                    }
                    // Your keep that is also the app's pick: both marks.
                    if let pick = model.pickAlsoShown(id), let symbol = pick.symbol {
                        Image(systemName: symbol)
                            .font(.subheadline)
                            .foregroundStyle(CullStyle.tint(pick))
                            .accessibilityHidden(true)
                    }
                    Text(markText(mark: mark, rank: rank))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .layoutPriority(1)
                    Text(factsLine(id: id, burst: burst, rank: rank))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospaced()
                }
                .lineLimit(1)
                HStack(spacing: Spacing.m) {
                    frameFlags(id: id, burst: burst, rank: rank, image: image)
                        .fixedSize()
                    if showWhy, let caption = model.caption(for: id) {
                        Text(caption)
                            .font(.footnote)
                            .lineLimit(reasonExpanded ? nil : 1)
                            .multilineTextAlignment(.leading)
                            .contentShape(Rectangle())
                            .onTapGesture { reasonExpanded.toggle() }
                            .accessibilityLabel("Why: \(caption)")
                    }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityElement(children: .combine)
        }
    }

    /// `rail`: the phone-landscape rail, where the facts and the reason keep to one line each and the padding is
    /// tighter, so the rail's top is not scrolled off the short screen.
    private func inspectorBar(burst: CullBurstState, wide: Bool, rail: Bool = false) -> some View {
        let layout = wide ? AnyLayout(HStackLayout(alignment: .center, spacing: Spacing.m))
                          : AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xs))
        return layout {
            frameSummary(burst: burst, wide: wide, oneLine: rail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if wide {
                ratingStars()
                viewTools(burst: burst)
            } else {
                // The stars beside the tools when both fit (a wide phone), else on their own line above them.
                // The phone-landscape rail is too narrow for a sixth tool: the subject box is in the ··· menu there.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.s) {
                        ratingStars()
                        Spacer(minLength: 0)
                        viewTools(burst: burst, subjectBoxTool: !rail)
                    }
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        ratingStars()
                        viewTools(burst: burst, subjectBoxTool: !rail)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, rail ? Spacing.xs : Spacing.s)
    }

    /// The current frame in words: name and mark, position and sharpness, anything notable (blur, eyes,
    /// a small preview), and the reason. Capped in size so the photo keeps its share of the screen; the
    /// full text is in Details and in VoiceOver.
    @ViewBuilder
    private func frameSummary(burst: CullBurstState, wide: Bool, oneLine: Bool = false) -> some View {
        if let id = current {
            let rank = burst.ranks[id]
            let mark = model.mark(id)
            let image = images[id] ?? model.images.cachedDisplay(id)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: 6) {
                    Text(model.item(id)?.name ?? "Photo")
                        .font(.subheadline.weight(.semibold))
                    if let symbol = mark.symbol {
                        Image(systemName: symbol)
                            .font(.subheadline)
                            .foregroundStyle(CullStyle.tint(mark))
                            .accessibilityHidden(true)
                    }
                    // Your keep that is also the app's pick: both marks.
                    if let pick = model.pickAlsoShown(id), let symbol = pick.symbol {
                        Image(systemName: symbol)
                            .font(.subheadline)
                            .foregroundStyle(CullStyle.tint(pick))
                            .accessibilityHidden(true)
                    }
                    Text(markText(mark: mark, rank: rank))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Text(factsLine(id: id, burst: burst, rank: rank))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospaced()
                    // One line on a wide column (the full facts are in Details and VoiceOver).
                    .lineLimit(wide || oneLine ? 1 : 2)
                frameFlags(id: id, burst: burst, rank: rank, image: image)
                if showWhy, let caption = model.caption(for: id) {
                    Text(caption)
                        .font(.footnote)
                        .lineLimit(oneLine ? 1 : 2)
                        .multilineTextAlignment(.leading)
                        .padding(.top, Spacing.xxs)
                        .accessibilityLabel("Why: \(caption)")
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityElement(children: .combine)
        }
    }

    /// "Keep candidate", or "Kept by you (suggested: near duplicate)".
    private func markText(mark: CullFrameMark, rank: FrameRank?) -> String {
        guard let rank else { return mark.isUserDecision ? mark.label : "" }
        return mark.isUserDecision ? "\(mark.label) (suggested: \(rank.suggestionLabel.lowercased()))" : rank.suggestionLabel
    }

    /// "Frame 12 of 81 · Sharpness #45 (64% of the sharpest) · JPEG + RAW · Similar shots · 81".
    private func factsLine(id: CullContentID, burst: CullBurstState, rank: FrameRank?) -> String {
        var parts: [String] = []
        if burst.count > 1, let index = burst.frameIDs.firstIndex(of: id) {
            parts.append("Frame \(index + 1) of \(burst.count)")
        }
        if let rank, rank.suggestion != .pending, rank.suggestion != .failed {
            parts.append("Sharpness #\(rank.sharpnessRank) (\(CullPercent.of(rank.relativeSharpness))%)")
        }
        if let label = model.item(id)?.format.photosLabel { parts.append(label) }
        if burst.count > 1 { parts.append(groupLabel(burst)) }
        return parts.joined(separator: " · ")
    }

    /// Things worth a second look, each with a symbol and words (never colour alone).
    @ViewBuilder
    private func frameFlags(id: CullContentID, burst: CullBurstState, rank: FrameRank?, image: CullDisplayImage?) -> some View {
        let stackResult = burst.stack.map { $0.result == id } ?? false
        let blurLabel = rank?.why.blur?.label
        let note = image?.note ?? ((image?.lowConfidence == true || model.analyses[id]?.lowConfidence == true)
                                   ? "Judged from a small preview: lower confidence" : nil)
        if stackResult || blurLabel != nil || rank?.eye != nil || note != nil {
            // Side by side when they fit, else one under another: never cut to a few letters each.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.m) {
                    flagLabels(stackResult: stackResult, stack: burst.stack, rank: rank, blurLabel: blurLabel, note: note)
                }
                .lineLimit(1)
                VStack(alignment: .leading, spacing: 2) {
                    flagLabels(stackResult: stackResult, stack: burst.stack, rank: rank, blurLabel: blurLabel, note: note)
                }
                .lineLimit(2)
            }
            .font(.footnote)
        }
    }

    @ViewBuilder
    private func flagLabels(stackResult: Bool, stack: FocusStackSet?, rank: FrameRank?, blurLabel: String?, note: String?) -> some View {
        if stackResult, let stack {
            Label(stack.resultCertain ? "Stacked result" : "Probably the stacked result", systemImage: "square.stack.3d.down.right.fill")
                .foregroundStyle(.purple)
        }
        if let blur = rank?.why.blur, let blurLabel {
            Label(blurLabel, systemImage: blur.kind == .headSoft ? "drop.halffull" : "wind")
                .foregroundStyle(blur.kind == .headSoft ? Color.orange : Color.cyan)
        }
        if let eye = rank?.eye {
            Label(eye.label, systemImage: CullStyle.symbol(eye))
                .foregroundStyle(eye == .uncertain ? Color.yellow : CullStyle.tint(eye))
        }
        if let note {
            Label(note, systemImage: "exclamationmark.circle")
                .foregroundStyle(.orange)
        }
    }

    /// The current frame's star rating (tap a star; the same star again clears).
    @ViewBuilder
    private func ratingStars() -> some View {
        if let id = current {
            CullStarRatingView(stars: model.rating(id)) { stars in rate(stars, id: id) }
        }
    }

    private func rate(_ stars: Int, id: CullContentID) {
        guard let message = model.setRating(stars, for: id) else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        showToast(message)
    }

    /// The view tools as one capsule of icons, like a segmented group in a system toolbar. A tool that
    /// is on gets a white pill behind a dark symbol (and the selected trait), not only a colour.
    private func viewTools(burst: CullBurstState, subjectBoxTool: Bool = true) -> some View {
        HStack(spacing: Spacing.s) {
            if compareMode {
                // Rebuilt only when the frames or the chosen ones change, not for every analysis update.
                StableMenu(key: FramesMenuKey(frames: burst.frameIDs, chosen: compareIDs, current: current)) {
                    ForEach(burst.frameIDs.filter { $0 != current }, id: \.self) { id in
                        Button {
                            toggleCompareFrame(id)
                        } label: {
                            if compareIDs.contains(id) {
                                Label(model.item(id)?.name ?? id.rawValue, systemImage: "checkmark")
                            } else {
                                Text(model.item(id)?.name ?? id.rawValue)
                            }
                        }
                        .disabled(!compareIDs.contains(id) && compareIDs.count >= 3)
                    }
                } label: {
                    Label("Frames", systemImage: "square.grid.2x2")
                        .font(.subheadline)
                        .padding(.horizontal, Spacing.m)
                        .frame(minHeight: HitTarget.minimum)
                        .background(Color.dsFill, in: Capsule())
                }
                .equatable()
                .accessibilityLabel("Frames to compare")
            }
            HStack(spacing: 0) {
                toolButton(model.zoom.isZoomed ? "Fit" : "Focus Check at 100%",
                           symbol: model.zoom.isZoomed ? "arrow.down.right.and.arrow.up.left" : "plus.magnifyingglass",
                           isOn: model.zoom.isZoomed) { toggleDetail() }
                toolButton(compareMode ? "Single Photo" : "Compare", symbol: "rectangle.split.2x1",
                           isOn: compareMode, isDisabled: burst.count < 2 && !compareMode) { toggleCompare(burst: burst) }
                toolButton("Focus Peaking", symbol: "scope", isOn: showPeaking) { showPeaking.toggle() }
                if subjectBoxTool && hasRegionGuess(burst) {
                    toolButton(showSubjectBox ? "Hide Subject Box" : "Show Subject Box", symbol: "viewfinder",
                               isOn: showSubjectBox) { showSubjectBox.toggle() }
                }
                toolButton(CullClippingWarningModel.title, symbol: CullClippingWarningModel.symbol, isOn: showClipping) { showClipping.toggle() }
                toolButton("Photo Details", symbol: "info.circle", isOn: false) { showDetails = true }
            }
            .background(Color.dsFill, in: Capsule())
        }
    }

    private func toolButton(_ title: String, symbol: String, isOn: Bool, isDisabled: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.body.weight(.medium))
                .foregroundStyle(isOn ? Color.black : Color.primary)
                .frame(width: 48, height: HitTarget.minimum)
                .background {
                    if isOn { Capsule().fill(Color.white).padding(4) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .opacity(isDisabled ? 0.35 : 1)
        .disabled(isDisabled)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityShowsLargeContentViewer()
        .help(title)
    }

    /// The burst's frames in a strip that works like the scrubber in Photos (`PhotoStrip`): drag it and the
    /// frame under the centre shows at once; it comes to rest with a frame centred.
    private func filmstrip(burst: CullBurstState, thumbSize: CGFloat, width: CGFloat, compact: Bool = false) -> some View {
        let frames = burst.frameIDs
        return PhotoStrip(ids: frames, current: current, metrics: PhotoStripMetrics(height: thumbSize),
                          animated: !(reduceMotion || scrubber.fingerDown || playing),
                          onScrollSelect: { id in
                              guard id != current else { return }
                              current = id
                              scrubber.ticked(at: frames.firstIndex(of: id) ?? 0, frames: frames,
                                              marks: BurstScrubMarks(model: model, burst: burst))
                          },
                          onScrollingChanged: { moving in
                              if moving { stopPlayback(returning: false) }
                              scrubber.stripScrolling(moving)
                          },
                          accessibilityLabel: "Frames",
                          accessibilityValue: { id in frameStripValue(id, frames: frames, burst: burst) },
                          onSelect: { id in current = id }) { id, cell in
            stripCell(id: id, burst: burst, size: thumbSize, cell: cell)
        }
        // Tighter in the band (an iPad in landscape), where every point under the photo shows.
        .padding(.vertical, compact ? Spacing.xxs : Spacing.xs)
    }

    /// VoiceOver's value for the strip: "Frame 3 of 12", then what the frame's own label says.
    private func frameStripValue(_ id: CullContentID, frames: [CullContentID], burst: CullBurstState) -> String {
        let rank = burst.ranks[id]
        let label = CullDecision.frameLabel(decision: model.decision(id), favorite: model.isFavorite(id), suggestion: rank?.suggestionLabel,
                                            eye: rank?.eye?.label, name: model.item(id)?.name,
                                            format: model.item(id)?.format.accessibilityLabel)
        guard let index = frames.firstIndex(of: id) else { return label }
        return "Frame \(index + 1) of \(frames.count), \(label)"
    }

    private func stripCell(id: CullContentID, burst: CullBurstState, size: CGFloat, cell: PhotoStripCell) -> some View {
        filmstripCell(id: id, burst: burst, size: size, cell: cell)
            .burstScrubRing(scrubber.ring, id: id)
            .onTapGesture { current = id }
            .cullQuickLook(model: model, id: id) {
                Button("Compare with current") {
                    if !compareIDs.contains(id) { compareIDs = Array((compareIDs + [id]).suffix(3)) }
                    compareMode = true
                }
                CullFavoriteMenuButton(model: model, id: id)
                Button("Keep") { decide(.keep, id: id, burst: burst, advance: false) }
                Button("Reject") { decide(.reject, id: id, burst: burst, advance: false) }
                Button("Clear Mark") { decide(.undecided, id: id, burst: burst, advance: false) }
                if id != burst.frameIDs.first {
                    Button("Start a new burst here") { model.split(burst, before: id) }
                }
            }
    }

    private func filmstripCell(id: CullContentID, burst: CullBurstState, size: CGFloat, cell: PhotoStripCell) -> some View {
        let rank = burst.ranks[id]
        let decision = model.decision(id)
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        // The format is on the line under the photo, not repeated on every frame of the strip.
        return CullThumbnail(model: model, id: id, size: size, showsFormat: false, width: cell.width)
            .overlay(alignment: cell.isNarrow ? .top : .topTrailing) {
                if let rank, cell.isNarrow {
                    // A slice has room for the mark only (a pick's star, keep or reject); the rank shows when
                    // the frame is at the centre.
                    let marks = CullFrameMark.marks(suggestion: rank.suggestion, decision: decision)
                    VStack(spacing: 1) {
                        ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
                            if let symbol = mark.symbol {
                                Image(systemName: symbol)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(CullStyle.tint(mark))
                                    .padding(2)
                                    .background(.black.opacity(0.6), in: Circle())
                            }
                        }
                    }
                    .padding(.top, 2)
                } else if let rank {
                    // Your decision replaces the suggestion's mark (filled = yours, outlined = suggestion), except that a
                    // frame you kept that is also the app's pick shows both (`CullFrameMark.marks`).
                    let mark = CullFrameMark.of(suggestion: rank.suggestion, decision: decision)
                    let pick = CullFrameMark.marks(suggestion: rank.suggestion, decision: decision).dropFirst().first
                    HStack(spacing: 2) {
                        if rank.suggestion != .pending, rank.suggestion != .failed {
                            Text("#\(rank.sharpnessRank)")
                                .font(.caption2.monospaced().bold())
                                .foregroundStyle(.white)
                                // A two-digit rank stays on one line instead of wrapping inside the badge.
                                .lineLimit(1)
                                .fixedSize()
                        }
                        if let symbol = mark.symbol {
                            Image(systemName: symbol)
                                .font(.caption2.bold())
                                .foregroundStyle(CullStyle.tint(mark))
                            if let pick, let pickSymbol = pick.symbol {
                                Image(systemName: pickSymbol)
                                    .font(.caption2.bold())
                                    .foregroundStyle(CullStyle.tint(pick))
                            }
                        } else if rank.suggestion == .pending || rank.suggestion == .failed {
                            Image(systemName: CullStyle.symbol(rank.suggestion))
                                .font(.caption2.bold())
                                .foregroundStyle(.gray)
                        }
                    }
                    .fixedSize()
                    .padding(.horizontal, 3)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(2)
                    // The badge is drawn on a small thumbnail and its words are in the frame's spoken label:
                    // it stops growing at xLarge, so at the largest sizes it never covers the photo.
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                }
            }
            .overlay(alignment: .topLeading) {
                if let eye = rank?.eye, eye != .open, !cell.isNarrow {
                    Image(systemName: CullStyle.symbol(eye))
                        .font(.caption2.bold())
                        .foregroundStyle(eye == .uncertain ? Color.yellow : CullStyle.tint(eye))
                        .padding(3)
                        .background(.black.opacity(0.6), in: Circle())
                        .padding(2)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                }
            }
            .overlay(CullDecisionBorder(decision: decision, lineWidth: 2))
            .clipShape(shape)
            .opacity(decision == .reject ? 0.55 : 1)
            .contentShape(Rectangle())
    }

    /// Primary decisions stay large in the thumb zone at every size; the secondary burst actions adapt
    /// (labelled, icons only, or one "Burst Actions" menu).
    private func decisionBar(burst: CullBurstState, width: CGFloat, compact: Bool = false, rail: Bool = false) -> some View {
        VStack(spacing: Spacing.xs) {
            if rail {
                // Phone landscape rail: the band's lower decision row, and no Burst Actions row (its symbol is
                // beside the frames), so the rail's words and view tools fit the short screen instead of
                // scrolling off its top.
                decisionRow(burst: burst, width: width, height: CGFloat(CullReviewLayout.bandButtonHeight))
                KeepBestButtons(model: model, burst: burst, showsKeyHints: showsKeyHints) { keepBestDone($0) }
            } else if compact {
                // Wide and short (an iPad in landscape): one row under the filmstrip, so the photo keeps the height.
                HStack(alignment: .center, spacing: Spacing.m) {
                    // Narrower (the burst list open): the Burst Actions menu shows only its symbol, so Keep Best
                    // keeps room for its words.
                    let narrow = width < 900
                    let share: CGFloat = narrow ? 0.44 : 0.48
                    decisionRow(burst: burst, width: width * share, height: CGFloat(CullReviewLayout.bandButtonHeight))
                        .frame(width: width * share - Spacing.l)
                    KeepBestButtons(model: model, burst: burst, showsKeyHints: showsKeyHints) { keepBestDone($0) }
                        .frame(maxWidth: .infinity)
                    burstActions(burst: burst, width: 150, menuIconOnly: narrow)
                        .fixedSize()
                }
            } else {
                decisionRow(burst: burst, width: width)
                KeepBestButtons(model: model, burst: burst, showsKeyHints: showsKeyHints) { keepBestDone($0) }
            }
            // "Keep Your K" (what "Reject the Other N" did) is one of the keep buttons above.
            if !compact && !rail { burstActions(burst: burst, width: width - 32) }
            // The band's line already says "Analyzing" beside the photo's name: no extra row taken from the photo.
            if !burst.isReady && !compact {
                Text("Still analyzing this burst. Suggestions may change.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(compact ? 1 : 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.l)
        .padding(.top, compact ? Spacing.xxs : Spacing.xs)
        .padding(.bottom, compact ? Spacing.xs : Spacing.s)
    }


    /// Undo, Reject, Keep and Favorite in one floating group (glass on iOS 26 and later).
    private func decisionRow(burst: CullBurstState, width: CGFloat, height: CGFloat = 54) -> some View {
        DecisionRow(width: width - 32 - 12,
                    canUndo: model.canUndo,
                    isFavorite: current.map { model.isFavorite($0) } == true,
                    decision: current.map { model.decision($0) } ?? .undecided,
                    height: height,
                    onUndo: { model.undo(); CullHaptics.undo() },
                    onReject: { requestDecision(.reject, burst: burst) },
                    onKeep: { requestDecision(.keep, burst: burst) },
                    onFavorite: {
                        if let current {
                            let on = !model.isFavorite(current)
                            model.toggleFavorite(current)
                            CullHeartFeedback.tapped(on: on)
                            if on && paneIDs.count == 1 { swipeRequest = CullSwipeRequest(kind: .favorite) }
                        }
                    })
            // One floating group for the four decisions (glass on iOS 26 and later).
            .padding(6)
            .dsFloatingBar(cornerRadius: 40)
    }

    /// Clear, Reject Burst and Next Burst, in words when they fit.
    private func burstActions(burst: CullBurstState, width: CGFloat, menuIconOnly: Bool = false) -> some View {
        AdaptiveActionRow(actions: [
            // "Clear" in the row (it sits beside the photo's mark and keeps the row in words at xLarge); the
            // menus and VoiceOver say "Clear Mark" / "Clear the mark on this photo".
            RowAction(id: "unmark", title: HardwareKeyboard.title("Clear", shortcut: "U", keyboard: showsKeyHints),
                      symbol: "circle.dashed", isDisabled: current.map { model.decision($0) == .undecided } ?? true,
                      accessibilityLabel: "Clear the mark on this photo") {
                if let current { decide(.undecided, id: current, burst: burst, advance: false) }
            },
            RowAction(id: "rejectBurst", title: "Reject Burst", symbol: "xmark.square", isDestructive: true,
                      isDisabled: !model.canRejectWholeBurst(burst),
                      accessibilityLabel: "Reject the whole burst") {
                bulk("Rejected this burst", burst: burst) { model.rejectWholeBurst(burst) }
                CullHaptics.decided(.reject)
                goToNextBurst()
            },
            RowAction(id: "next", title: "Next Burst", symbol: "forward.end") { goToNextBurst() }
        ], width: min(width, 760), menuTitle: "Burst Actions", menuSymbol: "rectangle.stack", allowsIconsOnly: false,
           style: .quiet, menuIconOnly: menuIconOnly)
        .font(.subheadline)
        .frame(maxWidth: 760)
    }

    @ToolbarContentBuilder
    private func toolbar(burst: CullBurstState) -> some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                openFullScreen(burst: burst)
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }
            .disabled(current == nil)
            .accessibilityLabel("Full screen")
            .accessibilityHint(compareMode ? "Shows the compared photos full screen, two side by side." : "Shows this photo full screen.")
            // Undo is in the decision row under the photo (one Undo on screen); Redo is here on iPad.
            if sizeClass == .regular {
                Button {
                    model.redo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                }
                .disabled(!model.canRedo)
                .accessibilityLabel("Redo")
            }
            StableMenu(key: optionsMenuKey(burst)) {
                Section(header: Text("Burst").sectionLabel()) {
                    // Accept Suggestions (moved here from under the photo: Keep Best is the quick way through); hidden
                    // when a keep button under the photo does exactly the same.
                    if model.showsAcceptSuggestions(burst) {
                    Button {
                        if let burst = self.burst {
                            bulk("Suggestions accepted for this burst", burst: burst) { model.acceptSuggestions(burst) }
                            CullHaptics.burstDone()
                            goToNextBurst()
                        }
                    } label: {
                        Label(model.acceptSuggestionsTitle(burst), systemImage: "wand.and.stars")
                    }
                    .disabled(!burst.isReady || !model.hasSuggestionsToAccept(burst))
                    .accessibilityLabel("Accept suggestions for this burst")
                    }
                    Button {
                        // The burst as it is now (the menu keeps the one it was built with).
                        if let burst = self.burst {
                            bulk("Rejected the rest of this burst", burst: burst) { model.rejectAllButPicks(burst) }
                            goToNextBurst()
                        }
                    } label: {
                        Label(model.rejectRestTitle(burst), systemImage: "star.square.on.square")
                    }
                    .disabled(!burst.isReady || burst.count < 2)
                    Button {
                        presentAfterMenu { clipBurst = GroupCompositeTarget(id: burst.id) }
                    } label: {
                        Label("Burst to Video\u{2026}", systemImage: "film.stack")
                    }
                    .disabled(burst.count < 2)
                    Button {
                        presentAfterMenu { liveBurst = GroupCompositeTarget(id: burst.id) }
                    } label: {
                        Label("Make Live Photo\u{2026}", systemImage: "livephoto")
                    }
                    .disabled(burst.count < LivePhotoPlan.minimumFrames)
                    Button {
                        if let burst = self.burst { model.mergeWithPrevious(burst) }
                    } label: {
                        Label("Merge with previous burst", systemImage: "arrow.up.to.line")
                    }
                    .disabled(!model.canMergeWithPrevious(burst))
                    Button {
                        if let burst = self.burst { model.mergeWithNext(burst) }
                    } label: {
                        Label("Merge with next burst", systemImage: "arrow.down.to.line")
                    }
                    .disabled(!model.canMergeWithNext(burst))
                    Button {
                        if let current, let burst = self.burst { model.split(burst, before: current) }
                    } label: {
                        Label("Start a new burst at this frame", systemImage: "scissors")
                    }
                    .disabled(current == nil || current == burst.frameIDs.first)
                    Button {
                        if let burst = self.burst { model.resetBurstEdits(burst) }
                    } label: {
                        Label("Automatic grouping for this burst", systemImage: "arrow.counterclockwise")
                    }
                    // Reject Burst is in the actions under the photo (not repeated here). Deleting goes only through Finish and Last Look (design spec v2), never from here.
                }
                Section(header: Text("Focus stack").sectionLabel()) {
                    if burst.stack == nil {
                        Button {
                            if let burst = self.burst { model.setStack(true, for: burst) }
                        } label: {
                            Label("Treat as focus stack", systemImage: "square.stack.3d.down.right")
                        }
                        .disabled(burst.count < 2)
                    } else {
                        Button {
                            if let burst = self.burst { model.setStack(false, for: burst) }
                        } label: {
                            Label("Treat as normal burst", systemImage: "photo.stack")
                        }
                    }
                    if model.burstEdits.stackChoice(for: burst.frameIDs) != nil {
                        Button {
                            if let burst = self.burst { model.setStack(nil, for: burst) }
                        } label: {
                            Label("Detect automatically", systemImage: "wand.and.stars")
                        }
                    }
                }
                if experimentalComposite && burst.count >= 2 && !(model.analyses[burst.bestID]?.faces ?? []).isEmpty {
                    Section(header: Text("Experimental").sectionLabel()) {
                        Button {
                            presentAfterMenu { compositeBurst = GroupCompositeTarget(id: burst.id) }
                        } label: {
                            Label("Group composite (everyone smiling)...", systemImage: "person.3")
                        }
                        .disabled(!burst.isReady)
                    }
                }
                if let current {
                    Section(header: Text("This frame").sectionLabel()) {
                        blurButton(current)
                    }
                }
                if model.sourceKind == .photos, let current {
                    Section(header: Text("Apple Photos").sectionLabel()) {
                        findInPhotosButtons(current)
                    }
                }
                // Full screen is the toolbar button beside this menu (not repeated here).
                Section(header: Text("View").sectionLabel()) {
                    Toggle(isOn: $headLock) {
                        Label("Lock zoom on the eye / head", systemImage: "scope")
                    }
                    Toggle(isOn: $showPeaking) {
                        Label("Focus peaking", systemImage: "camera.metering.matrix")
                    }
                    Toggle(isOn: $showWhy) {
                        Label("Show why", systemImage: "text.bubble")
                    }
                    Toggle(isOn: $showSubjectBox) {
                        Label("Show subject box (what was identified)", systemImage: "viewfinder")
                    }
                    Button {
                        presentAfterMenu { showKeys = true }
                    } label: {
                        Label("Keyboard Shortcuts", systemImage: "keyboard")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .equatable()
            .accessibilityLabel("Burst and view options")
            Button {
                if let id = model.adjacentBurst(to: burst.id, offset: -1) { model.selectedBurstID = id }
            } label: {
                Image(systemName: "chevron.up")
            }
            .accessibilityLabel("Previous burst")
            Button {
                if let id = model.adjacentBurst(to: burst.id, offset: 1) { model.selectedBurstID = id }
            } label: {
                Image(systemName: "chevron.down")
            }
            .accessibilityLabel("Next burst")
        }
    }

    private func optionsMenuKey(_ burst: CullBurstState) -> OptionsMenuKey {
        OptionsMenuKey(burst: burst.id,
                       frames: burst.frameIDs,
                       isReady: burst.isReady,
                       rejectRestTitle: model.rejectRestTitle(burst),
                       canMergePrevious: model.canMergeWithPrevious(burst),
                       canMergeNext: model.canMergeWithNext(burst),
                       isFullyRejected: model.isFullyRejected(burst),
                       isStack: burst.stack != nil,
                       stackChosen: model.burstEdits.stackChoice(for: burst.frameIDs) != nil,
                       showsComposite: experimentalComposite && burst.count >= 2 && !(model.analyses[burst.bestID]?.faces ?? []).isEmpty,
                       current: current,
                       blurIntentional: current.map { model.isBlurIntentional($0) } ?? false,
                       photosSource: model.sourceKind == .photos,
                       canUseAlbums: CullPhotosAccess.canUseAlbums,
                       headLock: headLock,
                       peaking: showPeaking,
                       showWhy: showWhy,
                       subjectBox: showSubjectBox,
                       clipping: showClipping,
                       acceptTitle: model.acceptSuggestionsTitle(burst),
                       canAccept: burst.isReady && model.hasSuggestionsToAccept(burst),
                       showsAccept: model.showsAcceptSuggestions(burst))
    }

    /// Hardware keyboard (iPad), from the catalogue (`KeyShortcuts.burstReview`). Letter keys, Space,
    /// Return, Delete and ⌘ combinations are titled keyboard shortcuts (listed when ⌘ is held); the arrow
    /// keys without ⌘ go through the focused review (`onKeyPress`) so the burst list or the tab bar never
    /// sees them: ← / → stay inside the burst.
    private func shortcuts(burst: CullBurstState) -> some View {
        let entries = KeyShortcuts.entries(in: .burstReview).filter { !$0.key.isArrow || $0.modifiers.contains(.command) }
        return ShortcutKeyButtons(entries, isEnabled: { entry in
            CullKeyAction(rawValue: entry.action).map { canPerform($0, burst: burst) } ?? false
        }, perform: { entry in
            if let action = CullKeyAction(rawValue: entry.action) { perform(action, burst: burst) }
        })
    }

    /// Whether a key's action applies now (as the button or menu item for it is enabled).
    private func canPerform(_ action: CullKeyAction, burst: CullBurstState) -> Bool {
        switch action {
        case .singlePhoto: return compareMode
        case .edit, .crop: return current.flatMap { model.editSource(for: $0) } != nil
        case .nearby: return current.flatMap { model.item($0)?.assetIdentifier } != nil
        case .details, .fullScreen: return current != nil
        case .addToAlbum: return current != nil && model.sourceKind == .photos && CullPhotosAccess.canUseAlbums
        case .acceptSuggestions: return burst.isReady && model.hasSuggestionsToAccept(burst)
        case .rejectRest: return burst.isReady && burst.count >= 2
        case .mergePrevious: return model.canMergeWithPrevious(burst)
        case .mergeNext: return model.canMergeWithNext(burst)
        case .split: return current != nil && current != burst.frameIDs.first
        case .rate0, .rate1, .rate2, .rate3, .rate4, .rate5: return current != nil
        default: return true
        }
    }

    /// Plain arrow keys (focus-based, so they are consumed here and never move the list selection).
    private func handleArrow(_ press: KeyPress, burst: CullBurstState) -> KeyPress.Result {
        let key: CullKey
        switch press.key {
        case .leftArrow: key = .left
        case .rightArrow: key = .right
        case .upArrow: key = .up
        case .downArrow: key = .down
        default: return .ignored
        }
        var modifiers: CullKeyModifiers = []
        if press.modifiers.contains(.command) { modifiers.insert(.command) }
        if press.modifiers.contains(.shift) { modifiers.insert(.shift) }
        if press.modifiers.contains(.option) { modifiers.insert(.option) }
        guard let action = CullKeyMap.action(for: key, modifiers: modifiers) else { return .ignored }
        if press.phase == .repeat {
            // A held key repeats frame steps only (never a burst change), quietly at the first / last frame.
            switch action {
            case .previousFrame: step(-1, burst: burst, quietAtEnd: true)
            case .nextFrame: step(1, burst: burst, quietAtEnd: true)
            default: break
            }
            return .handled
        }
        perform(action, burst: burst)
        return .handled
    }

    private func perform(_ action: CullKeyAction, burst: CullBurstState) {
        switch action {
        case .keep: requestDecision(.keep, burst: burst)
        case .reject: requestDecision(.reject, burst: burst)
        case .clear: if let current { decide(.undecided, id: current, burst: burst, advance: false) }
        case .previousFrame: step(-1, burst: burst)
        case .nextFrame: step(1, burst: burst)
        case .previousBurst: if let id = model.adjacentBurst(to: burst.id, offset: -1) { model.selectedBurstID = id }
        case .nextBurst: if let id = model.adjacentBurst(to: burst.id, offset: 1) { model.selectedBurstID = id }
        case .nextUndecidedBurst: goToNextBurst()
        case .toggleZoom: toggleDetail()
        case .compare: toggleCompare(burst: burst)
        case .peaking: showPeaking.toggle()
        case .headLock: headLock.toggle()
        case .undo:
            if model.canUndo { model.undo(); CullHaptics.undo() }
        case .redo: model.redo()
        case .rejectBurst:
            // As the Reject Burst button (and Quick Review's key): reject every frame you did not keep, then the next burst.
            guard model.canRejectWholeBurst(burst) else { break }
            bulk("Rejected this burst", burst: burst) { model.rejectWholeBurst(burst) }
            CullHaptics.decided(.reject)
            goToNextBurst()
        case .favorite:
            if let current {
                let on = !model.isFavorite(current)
                model.toggleFavorite(current)
                CullHeartFeedback.tapped(on: on)
            }
        case .keepChoice1, .keepChoice2, .keepChoice3:
            let position = action == .keepChoice1 ? 0 : (action == .keepChoice2 ? 1 : 2)
            if let message = model.applyKeepChoice(at: position, in: self.burst ?? burst) { keepBestDone(message) }
        // The same code as the view tools, the photo's Crop / Edit / Nearby buttons and the ··· menu items.
        case .singlePhoto:
            if compareMode { toggleCompare(burst: burst) }
        case .edit, .crop:
            if let current, let source = model.editSource(for: current) {
                editing = action == .crop ? CullEditRequest(source: source, section: .geometry) : CullEditRequest(source: source)
            }
        case .nearby:
            if let asset = current.flatMap({ model.item($0)?.assetIdentifier }) { nearby = NearbyPhotosTarget(assetIdentifier: asset) }
        case .details:
            if current != nil { showDetails = true }
        case .clipping:
            showClipping.toggle()
        case .fullScreen:
            if current != nil { openFullScreen(burst: burst) }
        case .addToAlbum:
            if let current, model.sourceKind == .photos, CullPhotosAccess.canUseAlbums {
                Task { model.reviewNotice = await model.putInLookAlbum(current) }
            }
        case .acceptSuggestions:
            let burst = self.burst ?? burst
            guard burst.isReady, model.hasSuggestionsToAccept(burst) else { break }
            bulk("Suggestions accepted for this burst", burst: burst) { model.acceptSuggestions(burst) }
            CullHaptics.burstDone()
            goToNextBurst()
        case .rejectRest:
            let burst = self.burst ?? burst
            guard burst.isReady, burst.count >= 2 else { break }
            bulk("Rejected the rest of this burst", burst: burst) { model.rejectAllButPicks(burst) }
            goToNextBurst()
        case .mergePrevious:
            if model.canMergeWithPrevious(burst) { model.mergeWithPrevious(burst) }
        case .mergeNext:
            if model.canMergeWithNext(burst) { model.mergeWithNext(burst) }
        case .split:
            if let current, current != burst.frameIDs.first { model.split(burst, before: current) }
        case .rate0, .rate1, .rate2, .rate3, .rate4, .rate5:
            if let current, let stars = CullStarRating.stars(for: action) { rate(stars, id: current) }
        }
        keyFocus = true
    }

    /// After Keep Best 1 or 2 changed the burst: its Undo message, the burst-done haptic, the next burst.
    private func keepBestDone(_ message: String) {
        showToast(message)
        CullHaptics.burstDone()
        goToNextBurst()
    }

    // MARK: Behaviour

    /// A new burst: start at its best frame, at fit size.
    private func resetIfNeeded(_ burst: CullBurstState) {
        guard loadedBurst != burst.id else { return }
        // The burst being restored after iOS ended the app opens on the frame that was on screen then; any
        // other opening starts on the best pick (or your first kept frame).
        let restored = model.takeRestoredFrame(in: burst)
        let start = restored
            ?? CullViewerRules.frameOnOpening(burst: burst.id, frames: burst.frameIDs, best: burst.bestID,
                                              firstKept: firstKept(burst),
                                              previousBurst: loadedBurst, current: current)
        loadedBurst = burst.id
        sync.headLock = headLock
        guard let start else {
            compareIDs = compareIDs.filter { burst.frameIDs.contains($0) }
            return
        }
        // Set before `current`, so moving to the opening frame does not count as you moving.
        openedOn = start
        // A frame restored after a relaunch is yours: the review never moves off it to a pick found later.
        movedInBurst = restored != nil
        current = start
        compareIDs = defaultCompare(for: start, burst: burst).map { [$0] } ?? []
        if burst.count < 2 { compareMode = false }
        model.zoom = CullZoomState(revision: model.zoom.revision + 1)
    }

    private func firstKept(_ burst: CullBurstState) -> CullContentID? {
        burst.frameIDs.first { model.decision($0) == .keep }
    }

    /// Analysis found the best pick after the burst opened: show it, unless you have moved in this burst.
    private func moveToPickIfUntouched() {
        guard let burst, loadedBurst == burst.id,
              let target = CullViewerRules.frameWhenPickKnown(openedOn: openedOn, current: current, userMoved: movedInBurst,
                                                              frames: burst.frameIDs, best: burst.bestID,
                                                              firstKept: firstKept(burst)) else { return }
        openedOn = target
        current = target
        if !compareMode { compareIDs = defaultCompare(for: target, burst: burst).map { [$0] } ?? [] }
    }

    /// The burst kept its id but the frame on screen left it (Start a new burst here, a split at a scene change):
    /// show its opening frame, so the photo is one of the frames the strip and the counter show.
    private func keepCurrentInBurst() {
        guard let burst, loadedBurst == burst.id,
              let target = CullViewerRules.frameWhenFramesChange(current: current, frames: burst.frameIDs, best: burst.bestID,
                                                                 firstKept: firstKept(burst)) else { return }
        openedOn = target
        current = target
        compareIDs = compareIDs.filter { burst.frameIDs.contains($0) }
        if !compareMode || compareIDs.isEmpty { compareIDs = defaultCompare(for: target, burst: burst).map { [$0] } ?? [] }
        if burst.count < 2 { compareMode = false }
    }

    /// iOS asked for memory, or the app left the screen: the frames beside the one on screen and the overlays go;
    /// the photo on screen stays.
    private func releaseForMemory() {
        model.images.releaseNeighbours()
        peaks = [:]
        // Compare panes beside the current frame go too (they are loaded again when shown).
        images = images.filter { $0.key == current }
        paneCopies = [:]
    }

    /// The neighbours and the scrub previews are loaded again (the previews planned with the budget of the moment).
    private func reloadAroundCurrent() {
        neighboursReady += 1
        memoryGeneration += 1
    }

    private func defaultCompare(for id: CullContentID, burst: CullBurstState) -> CullContentID? {
        let picks = burst.picks
        if let best = picks.first, best != id { return best }
        if picks.count > 1 { return picks[1] }
        let ordered = burst.frameIDs.sorted { (burst.ranks[$0]?.score ?? -10) > (burst.ranks[$1]?.score ?? -10) }
        return ordered.first { $0 != id }
    }

    private func toggleCompare(burst: CullBurstState) {
        guard burst.count > 1 || compareMode else { return }
        compareMode.toggle()
        if compareMode, let current, compareIDs.filter({ $0 != current }).isEmpty {
            compareIDs = defaultCompare(for: current, burst: burst).map { [$0] } ?? []
        }
    }

    /// Opens the full-screen viewer on the current frame; from Compare, with Compare 2 on (the current
    /// frame pinned on one side, the first compare frame on the other).
    private func openFullScreen(burst: CullBurstState) {
        guard let current else { return }
        if compareMode, burst.count > 1 {
            fullScreenStart = CullFullScreenPanes(pinned: current, other: compareIDs.first { $0 != current }, frames: burst.frameIDs)
        } else {
            fullScreenStart = CullFullScreenPanes(single: current)
        }
        CullFullScreenPresentation.perform(reduceMotion: reduceMotion) { showFullScreen = true }
    }

    /// Back from full screen: the review shows what the viewer showed last.
    private func closeFullScreen(_ panes: CullFullScreenPanes) {
        current = panes.ids[0]
        if panes.isComparing {
            let other = panes.ids[1]
            compareIDs = Array(([other] + compareIDs.filter { $0 != other && $0 != panes.ids[0] }).prefix(3))
        }
        CullFullScreenPresentation.perform(reduceMotion: reduceMotion) { showFullScreen = false }
        keyFocus = true
    }

    private func toggleCompareFrame(_ id: CullContentID) {
        if compareIDs.contains(id) {
            compareIDs.removeAll { $0 == id }
        } else if compareIDs.count < 3 {
            compareIDs.append(id)
        }
    }

    /// 100% (one image pixel per point) on the current frame's eye / head (or subject), or back to fit.
    private func toggleDetail() {
        var zoom = model.zoom
        zoom.revision += 1
        if zoom.isZoomed {
            zoom.scale = nil
        } else {
            // Focus Check: the eye, head or subject; for plants and scenes the sharpest area.
            let check = current.map { model.focusCheck(for: $0) }
            zoom.scale = 1
            zoom.centre = check?.point ?? CGPoint(x: 0.5, y: 0.5)
            zoom.anchor = current.flatMap { model.anchor(for: $0) }
            if let check { showFocusNote(check.phrase) }
        }
        model.zoom = zoom
    }

    private func showFocusNote(_ text: String) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { focusNote = text }
        AccessibilityNotification.Announcement(text).post()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: CullFocusNoteTiming.nanoseconds(voiceOver: UIAccessibility.isVoiceOverRunning))
            if focusNote == text { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { focusNote = nil } }
        }
    }

    /// Double-tap: zoomed in -> back to fit; at fit -> 100% on the tapped point.
    private func doubleTap(at point: CGPoint, on id: CullContentID) {
        var zoom = model.zoom
        zoom.revision += 1
        if zoom.isZoomed {
            zoom.scale = nil
        } else {
            zoom.scale = 1
            zoom.centre = point
            zoom.anchor = model.anchor(for: id)
        }
        model.zoom = zoom
    }

    /// The user pinched or panned: that becomes the shared zoom (not re-applied to the pane it came from).
    private func userZoomed(scale: CGFloat?, centre: CGPoint, on id: CullContentID) {
        keyFocus = true
        var scale = scale
        if isReducedPane(id), let shown = paneCopies[id] {
            // Measured on a reduced copy: stored as the scale for the full-size image.
            scale = CullViewerRules.scale(scale, referenceLongEdge: CullViewerRules.longEdge(Self.pixelSize(shown)),
                                          shownLongEdge: referenceLongEdge)
        } else if displayImage(id) == nil, let preview = model.images.scrubImage(id) {
            // Measured on a scrub preview: stored as the scale for the full-size image.
            scale = BurstScrub.sharedScale(fromPreview: scale.map(Double.init), fullLongEdge: fullLongEdge.map(Double.init),
                                           previewLongEdge: CullViewerRules.longEdge(Self.pixelSize(preview)).map(Double.init))
                .map { CGFloat($0) }
        }
        model.zoom.scale = scale
        model.zoom.centre = centre
        model.zoom.anchor = model.anchor(for: id)
    }

    private func focusPoint(_ id: CullContentID?) -> CGPoint {
        guard let id else { return CGPoint(x: 0.5, y: 0.5) }
        if let anchor = model.anchor(for: id) { return anchor }
        if let box = model.analyses[id]?.subjectBox { return CGPoint(x: box.midX, y: box.midY) }
        return CGPoint(x: 0.5, y: 0.5)
    }

    private func step(_ offset: Int, burst: CullBurstState, quietAtEnd: Bool = false) {
        stopPlayback(returning: false)
        guard let current, let index = burst.frameIDs.firstIndex(of: current) else {
            self.current = burst.frameIDs.first
            return
        }
        if let target = CullKeyMap.step(from: index, by: offset, count: burst.frameIDs.count) {
            self.current = burst.frameIDs[target]
            scrubber.noteStep()
        } else if !quietAtEnd {
            // At the first / last frame: stay in this burst.
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }
    }

    // MARK: Scrubbing

    /// Shows frame `index` of the burst on screen, with the selection tick, when it is not shown already.
    private func scrubTo(_ index: Int, frames: [CullContentID]) {
        guard frames.indices.contains(index), frames[index] != current else { return }
        current = frames[index]
        scrubber.ticked(at: index, frames: frames, marks: BurstScrubMarks(model: model, burst: burst))
    }

    /// A sideways drag on the photo: the frame under the drag's distance, shown at once.
    private func scrubDrag(_ event: ZoomScrub, burst: CullBurstState) {
        let frames = burst.frameIDs
        switch event {
        case .began:
            stopPlayback(returning: false)
            scrubber.beginDrag(at: current.flatMap { frames.firstIndex(of: $0) } ?? 0)
        case .changed(let dx, let width):
            scrubTo(scrubber.dragTarget(dragX: dx, width: width, count: frames.count), frames: frames)
        case .ended:
            scrubber.endDrag()
        }
    }

    /// Press and hold on the photo: the burst plays from its first frame at the rate it was shot; letting go
    /// returns to the frame that was shown.
    private func hold(_ down: Bool) {
        guard down else {
            stopPlayback(returning: true)
            return
        }
        guard let burst, burst.count > 1, let current else { return }
        heldFrame = current
        playing = true
        let frames = burst.frameIDs
        let interval = BurstPlayback.frameInterval(captureDates: frames.map { model.item($0)?.captureDate })
        scrubber.play(count: frames.count, interval: interval) { index in
            guard playing, frames.indices.contains(index) else { return }
            self.current = frames[index]
        }
    }

    private func stopPlayback(returning: Bool) {
        scrubber.stopPlaying()
        guard playing else { return }
        playing = false
        if returning, let held = heldFrame, burst?.frameIDs.contains(held) == true { current = held }
        heldFrame = nil
    }

    /// Compare with three or four panes: every pane but the current frame's shows a reduced copy.
    private func isReducedPane(_ id: CullContentID) -> Bool {
        let ids = paneIDs
        guard let index = ids.firstIndex(of: id) else { return false }
        return CullViewerRules.comparePaneUsesReducedImage(paneIndex: index, paneCount: ids.count)
    }

    /// The long edge, in pixels, of the image the shared zoom is measured on: the current frame's full image.
    private var referenceLongEdge: CGFloat? {
        guard let current, let image = displayImage(current) else { return nil }
        return CullViewerRules.longEdge(Self.pixelSize(image))
    }

    private static func pixelSize(_ image: UIImage) -> CGSize {
        CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
    }

    private func displayImage(_ id: CullContentID) -> UIImage? {
        (images[id] ?? model.images.cachedDisplay(id))?.image
    }

    /// The frame a Keep or Reject on `id` moves to: the next undecided one after it, else the first
    /// undecided one; nil when that decision finishes the burst. The same rule as `decide`.
    private func frameAfterDecision(on id: CullContentID, burst: CullBurstState) -> CullContentID? {
        CullViewerRules.frameAfterDecision(on: id, frames: burst.frameIDs) { model.decision($0) == .undecided }
    }

    /// Keep / Reject by button or key. One photo: it plays the swipe's fly-off, which then decides (as
    /// a swipe does). Compare, or a photo that is not shown yet: decides at once.
    private func requestDecision(_ decision: CullDecision, burst: CullBurstState) {
        guard let current else { return }
        if paneIDs.count == 1, displayImage(current) != nil {
            guard CullViewerRules.acceptsDecisionPress(pending: swipeRequest, shown: current) else { return }
            swipeRequest = CullSwipeRequest(kind: decision == .keep ? .keep : .reject, frameID: current)
        } else {
            decide(decision, id: current, burst: burst, advance: true)
        }
    }

    /// `id` is the frame of the pane that was swiped (or whose button fly-off played), as it was when the
    /// gesture ended. The decision is for that frame; the review moves on only if it is still the current
    /// frame (a quick tap on another frame or burst during the fly-off is not overridden).
    private func handleSwipe(_ swipe: ZoomSwipe, id: CullContentID, burst: CullBurstState) {
        // A button's fly-off request is used once. Left set, a pane created later (another burst, the
        // layout changing) would play it again and decide a frame nobody chose.
        swipeRequest = nil
        let onScreen = CullViewerRules.movesOn(after: id, current: current)
        // Compare panes page the current frame from any pane, as before.
        let pages = onScreen || paneIDs.count > 1
        switch swipe {
        case .left: if pages { step(1, burst: burst) }
        case .right: if pages { step(-1, burst: burst) }
        case .up: decide(.keep, id: id, burst: burst, advance: onScreen)
        case .down: decide(.reject, id: id, burst: burst, advance: onScreen)
        }
    }

    private func showToast(_ text: String) {
        // The shell's Undo message, bound to exactly this change (see CullSessionModel.postUndo).
        model.postUndo(text)
    }

    /// A decision for many frames at once, with its Undo message, as in Quick Review. No message when it
    /// changed nothing (the Undo would otherwise undo an earlier change under this one's name).
    private func bulk(_ message: String, burst: CullBurstState, _ change: () -> Void) {
        let before = burst.frameIDs.map { model.decision($0) }
        change()
        guard burst.frameIDs.map({ model.decision($0) }) != before else { return }
        showToast(message)
    }

    /// Records a decision; with `advance`, moves to the next undecided frame, and to the next burst that
    /// needs review once this burst is fully decided.
    private func decide(_ decision: CullDecision, id: CullContentID, burst: CullBurstState, advance: Bool) {
        let hadUndecided = burst.frameIDs.contains { model.decision($0) == .undecided }
        let changed = model.setDecision(decision, for: id)
        if changed && decision != .undecided {
            showToast("\(decision == .keep ? "Kept" : "Rejected") \(model.item(id)?.name ?? "")")
        }
        let undecided = burst.frameIDs.filter { model.decision($0) == .undecided }
        // One haptic per tap: the burst-done one when this decision finished the burst, else the decision's own.
        if advance && undecided.isEmpty && hadUndecided {
            CullHaptics.burstDone()
        } else {
            CullHaptics.decided(decision)
        }
        guard advance else { return }
        if undecided.isEmpty {
            if hadUndecided {
                goToNextBurst()
            }
            return
        }
        if let index = burst.frameIDs.firstIndex(of: id) {
            let after = burst.frameIDs[(index + 1)...].first { model.decision($0) == .undecided }
            current = after ?? undecided.first
        }
    }

    private func goToNextBurst() {
        swipeRequest = nil
        model.finishBurstIfStarted(burstID)
        let nextBurst = model.nextBurstNeedingReview(after: burstID) ?? model.adjacentBurst(to: burstID, offset: 1)
        if let next = nextBurst {
            model.selectedBurstID = next
        }
        allReviewed = CullBurstsEnd.shows(nextBurst: nextBurst)
    }

    // MARK: Loading

    private func loadPanes() async {
        let ids = paneIDs
        guard let source = model.source else { return }
        if ids.count == 1 {
            // Scrubbing: the sharp image only once the finger rests on a frame; while the burst plays, the
            // previews only (`BurstSharpenRule`).
            guard let delay = scrubber.fullImageDelay(playing: playing) else { return }
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                if Task.isCancelled { return }
            }
        }
        async let neighbours: Void = loadNeighbours(source: source)
        var loaded: [CullContentID: CullDisplayImage] = [:]
        // Three or four panes: the frames beside the current one load as reduced copies (about 2048 px),
        // never four full-size images at once. The current frame loads first: its size is what their zoom
        // is matched to.
        let reduced = Set(ids.indices.filter { CullViewerRules.comparePaneUsesReducedImage(paneIndex: $0, paneCount: ids.count) }.map { ids[$0] })
        for id in ids where !reduced.contains(id) {
            if let cached = images[id] ?? model.images.cachedDisplay(id) {
                loaded[id] = cached
                if !cached.lowConfidence { fullLongEdge = CullViewerRules.longEdge(Self.pixelSize(cached.image)) }
            }
        }
        images = loaded
        paneCopies = paneCopies.filter { reduced.contains($0.key) }
        for id in ids where reduced.contains(id) {
            if let copy = paneCopies[id] { loaded[id] = CullDisplayImage(image: copy, lowConfidence: false, note: nil) }
        }
        for id in ids where loaded[id] == nil {
            guard let item = model.item(id) else { continue }
            // Tried again each time the frame is shown: an earlier failure may have been a busy moment.
            imageFailures[id] = nil
            if reduced.contains(id) {
                let copy = await model.images.reducedImage(for: item, source: source)
                if Task.isCancelled { return }
                if let copy {
                    loaded[id] = CullDisplayImage(image: copy, lowConfidence: false, note: nil)
                    paneCopies[id] = copy
                } else {
                    imageFailures[id] = model.images.failure(id) ?? "\(item.name) could not be loaded."
                }
                continue
            }
            let image = await model.images.display(for: item, source: source)
            // Cancelled (the frame changed): a load cut short is not a failure, and the next task owns the panes.
            if Task.isCancelled { return }
            if let image {
                loaded[id] = image
                images[id] = image
                if !image.lowConfidence { fullLongEdge = CullViewerRules.longEdge(Self.pixelSize(image.image)) }
            } else {
                imageFailures[id] = model.images.failure(id) ?? "\(item.name) could not be loaded."
            }
        }
        if showPeaking {
            var overlays: [CullContentID: UIImage] = [:]
            let edge = CullImageSizing.peakingEdge(zoomed: model.zoom.scale != nil,
                                                   viewportLongEdgePixels: viewportLongEdgePixels)
            for id in ids {
                guard let display = loaded[id] else { continue }
                // A reduced copy gives a mask no larger than itself (so the cached mask is as good as one made
                // from the full image at that size).
                let paneEdge = reduced.contains(id) ? min(edge, CullImageSizing.neighbourLongEdge) : edge
                if let overlay = await model.images.peaking(for: id, display: display, edge: paneEdge) {
                    if Task.isCancelled { return }
                    overlays[id] = overlay
                    peaks = overlays
                }
            }
            peaks = overlays
        } else if !peaks.isEmpty {
            // Peaking is off: the overlays are dropped, not just hidden.
            peaks = [:]
            model.images.releasePeaking()
        }
        await neighbours
    }

    /// Reduced copies of both neighbours and of the frame a decision moves to, so a swipe slides in a
    /// photo that is ready (next first: it is the likeliest). Never a second full-size image. Runs
    /// alongside the current photo's own load, not after it: a large photo takes long enough to decode
    /// that the next swipe would otherwise come before its neighbours are ready.
    private func loadNeighbours(source: CullSource) async {
        guard let current, let burst, let index = burst.frameIDs.firstIndex(of: current) else { return }
        var wanted = [1, -1].compactMap { burst.frameIDs.indices.contains(index + $0) ? burst.frameIDs[index + $0] : nil }
        if let after = frameAfterDecision(on: current, burst: burst), !wanted.contains(after) { wanted.append(after) }
        for id in wanted where model.images.cachedReduced(id) == nil {
            guard let item = model.item(id) else { continue }
            _ = await model.images.reducedImage(for: item, source: source)
            if Task.isCancelled { return }
            neighboursReady += 1
        }
        neighboursReady += 1
    }
}

/// The measured values behind a suggestion, so the user can judge and tune.
struct CullFrameDetailsView: View {
    let model: CullSessionModel
    let id: CullContentID
    let rank: FrameRank?
    /// Settings › Advanced › Diagnostics: the measured numbers are shown only with it on.
    @AppStorage(DiagnosticsSetting.key) private var diagnostics = false

    var body: some View {
        NavigationStack {
            List {
                if let item = model.item(id) {
                    Section(header: Text("Shot").sectionLabel()) {
                        row("Name", item.name)
                        if !item.files.isEmpty {
                            row("Files", item.fileNames.joined(separator: ", "))
                        }
                        if let date = item.captureDate {
                            row("Captured", date.formatted(.dateTime.year().month().day().hour().minute().second().secondFraction(.fractional(2))))
                        }
                        row("Format", item.format.photosLabel ?? item.format.detail)
                        if let types = item.format.rawTypesLine { row("RAW file type", types) }
                        row("Camera", item.cameraName ?? item.cameraKey)
                        row("Decision", model.decision(id).spoken)
                    }
                    if let file = item.files.first {
                        ProvenanceFileSection(url: file.url)
                    }
                }
                if let burst = model.burst(id) {
                    CullSubjectKindSection(model: model, burst: burst, frameKind: model.analyses[id]?.kind)
                }
                if let rank {
                    Section(header: Text("Suggestion").sectionLabel()) {
                        row("Suggestion", rank.suggestion.label)
                        if diagnostics {
                            row("Score in burst", String(format: "%.3f", rank.score))
                        }
                        row("Sharpness vs best", "\(CullPercent.of(rank.relativeSharpness))%")
                        row("Sharpness rank", "#\(rank.sharpnessRank)")
                        if let caption = model.caption(for: id) {
                            Text(caption).font(.callout)
                        }
                        if let unlearned = rank.why.unlearnedPick {
                            row("Without your taste, the pick would be", model.item(unlearned)?.name ?? "another frame")
                        }
                        ForEach(rank.reasons, id: \.self) { reason in
                            Label(reason, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                        }
                    }
                    if SubjectWords(model.burst(id)?.kind).allowsAnatomy {
                    Section {
                        row("Eye", rank.eye?.label ?? "No eye evidence")
                        if diagnostics, let eye = model.analyses[id]?.eye {
                            row("Eye found by", eye.source.label)
                            if let aspect = eye.aspectRatio {
                                row("Eye openness (height / width)", String(format: "%.2f", aspect))
                            }
                            if let blink = eye.blinkBothClosed {
                                row("Blink detector", blink ? "both eyes closed" : "not closed")
                            }
                            if let confidence = eye.jointConfidence {
                                row("Eye joint confidence", String(format: "%.2f", confidence))
                            }
                            ForEach(Array(eye.blobs.prefix(3).enumerated()), id: \.offset) { index, blob in
                                row("Dark blob \(index + 1)", String(format: "contrast %.2f, round %.2f, catchlight %.2f", blob.contrast, blob.roundness, blob.highlight))
                            }
                        }
                    } header: {
                        Text("Eye").sectionLabel()
                    } footer: {
                        Text("Vision recognises eyes only for people (face landmarks) and cats and dogs (body pose). For birds and other animals the app looks for a dark, round spot with a catchlight; anything unclear is \"uncertain\" and does not change the ranking.")
                    }
                    }
                }
                if diagnostics, let a = model.analyses[id] {
                    Section(header: Text("Focus measures").sectionLabel()) {
                        row("Subject sharpness (texture-normalised)", String(format: "%.4f", a.subjectSharpness))
                        row("Subject gradient energy", String(format: "%.4f", a.subjectMeanSharpness))
                        row("Subject structure", String(format: "%.4f", a.subjectStructure))
                        row("Whole-frame sharpness", String(format: "%.4f", a.frameSharpness))
                        if let ratio = a.subjectToBackground {
                            row("Subject / background", String(format: "%.2f", ratio))
                        }
                        row("Motion anisotropy", String(format: "%.3f", a.motionAnisotropy))
                        row("Noise σ", String(format: "%.4f", a.noiseSigma))
                    }
                    Section(header: Text("Subject and exposure").sectionLabel()) {
                        row("Found by", a.subjectMethod.label)
                        row("Subject area", String(format: "%.1f%% of frame", a.subjectArea * 100))
                        row("Cut off by edge", a.subjectTouchesEdge ? "yes" : "no")
                        row("Clipped highlights", String(format: "%.1f%%", a.clippedHighlights * 100))
                        row("Clipped shadows", String(format: "%.1f%%", a.clippedShadows * 100))
                        row("Mean brightness", String(format: "%.2f", a.meanLuma))
                        if a.faceCount > 0 {
                            row("Faces", "\(a.faceCount)" + (a.faceQuality.map { String(format: ", capture quality %.2f", $0) } ?? ""))
                        }
                        if let aesthetics = a.aesthetics {
                            row("Aesthetics (Apple)", String(format: "%.2f", aesthetics) + (a.isUtility == true ? " (utility image)" : ""))
                        }
                        row("Analyzed at", "\(a.workingLongEdge) px" + (a.lowConfidence ? " (small preview)" : ""))
                    }
                    if let scene = a.scene {
                        Section(header: Text("Whole frame").sectionLabel()) {
                            row("Horizon tilt", scene.horizonTilt.map { String(format: "%.1f° (%@)", $0, scene.horizonSource == "vision" ? "Vision" : "edges") } ?? "no clear horizon")
                            row("Verticals lean", scene.verticalTilt.map { String(format: "%.1f°", $0) } ?? "not enough vertical lines")
                            if let convergence = scene.verticalConvergence {
                                row("Verticals converge", String(format: "%.1f°", convergence))
                            }
                            row("Clipped sky (top third)", String(format: "%.1f%%", scene.skyClipped * 100))
                            row("Contrast range", String(format: "%.2f", scene.contrastRange))
                            row("Whole-frame detail", String(format: "%.4f", scene.frameDetail))
                            if let corners = scene.cornerToCentre {
                                row("Corners vs centre", String(format: "%.2f", corners))
                            }
                        }
                    }
                } else if let failure = model.failures[id] {
                    Section(header: Text("Not analyzed").sectionLabel()) { Text(failure) }
                }
            }
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
        }
        .frame(minWidth: 320, minHeight: 480)
    }

    private func row(_ label: String, _ value: String) -> some View {
        CullDetailRow(label: label, value: value)
    }
}

/// A label and value side by side, stacked when large text does not fit on one line.
struct CullDetailRow: View {
    let label: String
    let value: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                Spacer()
                Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                Text(value).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }
}

/// "Looks like: plant / macro" with a one-tap correction ("Treat as") for the whole group, which re-ranks
/// and re-words it.
struct CullSubjectKindSection: View {
    let model: CullSessionModel
    let burst: CullBurstState
    let frameKind: SubjectKindEvidence?

    var body: some View {
        let override = model.subjectKindOverride(burst)
        Section {
            CullDetailRow(label: "Looks like", value: lookLabel(override: override))
            Menu {
                Picker("Treat as", selection: Binding(get: { override }, set: { model.setSubjectKind($0, for: burst) })) {
                    Text("Automatic (as detected)").tag(SubjectKind?.none)
                    ForEach(SubjectKind.allCases.filter { $0 != .unknown }) { kind in
                        Text(kind.menuTitle).tag(SubjectKind?.some(kind))
                    }
                }
            } label: {
                Label(override == nil ? "Treat as…" : "Treat as: \(override!.menuTitle)", systemImage: "tag")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let frameKind, !frameKind.labels.isEmpty {
                CullDetailRow(label: "Classifier labels (this frame)",
                              value: frameKind.labels.prefix(3).map { "\($0.identifier.replacingOccurrences(of: "_", with: " ")) \(CullPercent.of($0.confidence))%" }.joined(separator: ", "))
            }
        } header: {
            Text("Subject").sectionLabel()
        } footer: {
            Text("Decides the words and the measures used for this group: eyes and heads only for people and animals; the sharpest area and background blur for plants; horizon, sky and corners for landscapes; straight lines for buildings. Changing it re-ranks the group.")
        }
    }

    private func lookLabel(override: SubjectKind?) -> String {
        if let override { return "\(override.label) (your choice)" }
        guard let kind = burst.kind else { return "not analyzed yet" }
        if kind.kind == .unknown { return "not sure" }
        let noun = kind.kind == .plant && kind.noun == "flower" ? "flower / macro" : kind.kind.label
        return "\(noun) (\(CullPercent.of(kind.confidence))%, \(kind.source.label))"
    }
}
