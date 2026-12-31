import SwiftUI
import UIKit

/// Full-screen look at one photo of a burst, or two side by side ("Compare 2"), on black with only a
/// small overlay that a tap hides. Zoom is the review's shared zoom: stepping through frames keeps the
/// same magnification and the same part of the image, and in Compare 2 zooming or panning one photo
/// moves the other to the same part of its own image. Keep, Reject and Favorite use the review's own
/// decision calls (nothing here deletes anything).
struct CullFullScreenViewer: View {
    let model: CullSessionModel
    let burstID: CullContentID
    /// Called with the panes as they are when the viewer closes (pane 0 becomes the review's frame).
    let onClose: (CullFullScreenPanes) -> Void

    @State private var panes: CullFullScreenPanes
    @State private var images: [CullContentID: CullDisplayImage] = [:]
    @State private var failures: [CullContentID: String] = [:]
    @State private var overlayVisible = true
    @State private var sync: ZoomSyncGroup = {
        let group = ZoomSyncGroup()
        group.matchesRegion = true
        return group
    }()
    /// Pixel size of the image the shared zoom scale was measured on (nil = use the scale as is).
    @State private var zoomReference: CGSize?
    @State private var swipeRequest: CullSwipeRequest?
    /// Bumped when the neighbours' images are decoded (the image cache is not observable).
    @State private var neighboursReady = 0
    /// The full-size photo has taken longer than a few seconds (says so over the preview).
    @State private var loadingTooLong = false
    /// "100% on the eye" for a moment after Focus Check.
    @State private var focusNote: String?
    /// Compare 2: how the two panes' zoom is linked (design spec v2, screen 17).
    @State private var linkMode: CullLinkedZoom = .samePosition
    /// Pane B's own zoom while Linked Zoom is off.
    @State private var paneBZoom = CullZoomState()
    /// Focus Check mode (one photo; spec screens 21 to 23): the examined box, its verdict, the 100% crop.
    @State private var focusCheckOn = false
    @State private var checkBox: NormRect?
    @State private var dragOrigin: NormRect?
    @State private var areaVerdict: CullFocusVerdict.Result?
    @State private var checkCrop: UIImage?
    @State private var showSharpnessList = false
    /// The photo editor for the steered photo (Photos items and files kept in this app only).
    @State private var editing: CullEditRequest?
    @State private var nearby: NearbyPhotosTarget?
    /// Scrubbing like a Live Photo (one photo): see `BurstScrubber`.
    @State private var scrubber = BurstScrubber()
    @State private var playing = false
    @State private var heldFrame: CullContentID?
    @State private var previewsReady = 0
    @State private var previewPixels = 1200
    @State private var memoryGeneration = 0
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(SettingsKey.cullHeadLock) private var headLock = false
    @FocusState private var keyFocus: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    init(model: CullSessionModel, burstID: CullContentID, start: CullFullScreenPanes,
         onClose: @escaping (CullFullScreenPanes) -> Void) {
        self.model = model
        self.burstID = burstID
        self.onClose = onClose
        _panes = State(initialValue: start)
    }

    private var frames: [CullContentID] { model.burst(burstID)?.frameIDs ?? [] }
    /// With VoiceOver the controls never hide.
    private var showsOverlay: Bool { overlayVisible || voiceOver }

    var body: some View {
        GeometryReader { outer in
            content(insets: outer.safeAreaInsets, size: outer.size)
                .onAppear { previewPixels = Int(min(outer.size.width, outer.size.height) * displayScale) }
                .onChange(of: outer.size) { _, size in previewPixels = Int(min(size.width, size.height) * displayScale) }
        }
        .environment(\.colorScheme, .dark)
        .statusBarHidden(!showsOverlay)
        .persistentSystemOverlays(showsOverlay ? .automatic : .hidden)
        // Swipe up keeps and swipe down rejects: a swipe that starts near the bottom or top edge decides
        // instead of going Home or opening Notification Center (the system gesture then needs a second swipe).
        .defersSystemGestures(on: .vertical)
        .focusable()
        .focusEffectDisabled()
        .focused($keyFocus)
        // Repeats too: a held left / right arrow runs through the frames (only frame steps repeat).
        .onKeyPress(phases: [.down, .repeat]) { press in handleKey(press) }
        .shortcutScreen([.fullScreen])
        .task(id: BurstScrubPreload.key(model: model, burst: burstID, frames: frames, current: panes.activeID,
                                        viewportPixels: previewPixels, generation: memoryGeneration)) {
            await BurstScrubPreload.run(model: model, frames: frames, current: panes.activeID, viewportPixels: previewPixels) { id in
                if id == panes.activeID { previewsReady += 1 }
            }
            previewsReady += 1
        }
        .onDisappear {
            stopPlayback(returning: false)
            scrubber.cancelAll()
        }
        .onAppear {
            sync.headLock = linkMode == .followSubject
            keyFocus = true
        }
        .onChange(of: linkMode) { _, mode in
            sync.headLock = mode == .followSubject
            // Relinking: B jumps to A's view.
            if mode != .off { model.zoom.revision += 1 }
        }
        .onChange(of: frames) { _, newFrames in
            panes.reconcile(frames: newFrames)
        }
        .onChange(of: panes) { old, new in
            keyFocus = true
            if old.activeID != new.activeID {
                checkBox = nil
                areaVerdict = nil
            }
        }
        .task(id: focusTaskKey) { await updateFocusCheck() }
        .cullPhotoEditor($editing)
        .cullNearbyPhotos($nearby)
        .sheet(isPresented: $showSharpnessList) {
            CullSharpnessList(model: model, frames: frames, current: panes.activeID) { id in
                panes.show(id)
                showSharpnessList = false
            }
        }
        .task(id: loadKey) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            // The frames beside the one on screen (and any overlay) go; the photos on screen stay.
            model.images.releaseNeighbours()
            neighboursReady += 1
            memoryGeneration += 1
        }
        // Leaving the app: the neighbours go the same way (the photos on screen stay), and come back only when
        // the app is in front again, so nothing is decoded in the background.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            model.images.releaseNeighbours()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            neighboursReady += 1
            memoryGeneration += 1
        }
        .task(id: loadKey) {
            loadingTooLong = false
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { loadingTooLong = true }
        }
    }

    /// Compare 2 with the choices beneath the panes (not over them): accessibility sizes, and xLarge and
    /// up on a phone, where the overlay would cover most of pane B.
    private var usesStackedCompare: Bool {
        panes.isComparing && (typeSize >= .accessibility3 || (typeSize >= .xLarge && (sizeClass == .compact || verticalSizeClass == .compact)))
    }

    private func content(insets: EdgeInsets, size: CGSize) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if frames.isEmpty {
                VStack(spacing: 16) {
                    Text("This burst is no longer there. It may have been regrouped.")
                        .multilineTextAlignment(.center)
                    Button("Close") { close() }
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(Color.dsOnAccent)
                }
                .foregroundStyle(.white)
                .padding()
            } else if usesStackedCompare {
                // AX3 and larger, and large text on a phone (design spec v2, 19 and 20): the panes pinned
                // on top, the choices as full-width rows that scroll beneath, so nothing covers pane B;
                // Linked Zoom, Undo and the frame menus in More.
                GeometryReader { geometry in
                    axCompareLayout(size: geometry.size)
                }
                toastView
            } else if CompactHeightLayout.usesSideRail(compactHeight: verticalSizeClass == .compact, width: size.width,
                                                       height: size.height) {
                // Phone landscape: the controls in a rail beside the photo, so they cover none of it. Hiding the
                // controls (a tap) gives the photo the whole width again.
                HStack(spacing: 0) {
                    GeometryReader { geometry in
                        imageArea(size: geometry.size, insets: insets)
                    }
                    .ignoresSafeArea(edges: showsOverlay ? [.vertical, .leading] : .all)
                    if showsOverlay {
                        CullWorkspace.hairline.frame(width: 0.5).ignoresSafeArea(edges: .vertical)
                        let railWidth = CGFloat(CompactHeightLayout.railWidth(containerWidth: Double(size.width),
                                                                              sizeIndex: typeSize.layoutIndex))
                        chrome
                            .frame(width: railWidth)
                            .background(CullWorkspace.panel.ignoresSafeArea(edges: [.vertical, .trailing]))
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                if let focusNote {
                    Text(focusNote)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .overPhotoBackground(Capsule())
                        .foregroundStyle(.white)
                        .padding(.top, 12)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .allowsHitTesting(false)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .transition(.opacity)
                }
                toastView
            } else {
                GeometryReader { geometry in
                    imageArea(size: geometry.size, insets: insets)
                }
                .ignoresSafeArea()
                if showsOverlay {
                    chrome
                        .transition(.opacity)
                }
                if let focusNote {
                    Text(focusNote)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .overPhotoBackground(Capsule())
                        .foregroundStyle(.white)
                        .padding(.top, 60)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .allowsHitTesting(false)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .transition(.opacity)
                }
                toastView
            }
        }
    }

    // MARK: Images

    private var loadKey: String {
        panes.ids.map(\.rawValue).joined(separator: "|") + "#\(panes.active)" + (playing ? "|playing" : "")
    }

    private func display(_ id: CullContentID) -> CullDisplayImage? {
        images[id] ?? model.images.cachedDisplay(id)
    }

    private static func pixelSize(_ image: UIImage?) -> CGSize? {
        guard let image else { return nil }
        return CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
    }

    @ViewBuilder
    private func imageArea(size: CGSize, insets: EdgeInsets) -> some View {
        if panes.isComparing {
            let sideBySide = CullFullScreenLayout.sideBySide(width: size.width, height: size.height,
                                                             regularWidth: sizeClass == .regular)
            let paneSize = sideBySide
                ? CGSize(width: max(1, (size.width - 2) / 2), height: size.height)
                : CGSize(width: size.width, height: max(1, (size.height - 2) / 2))
            let layout = sideBySide ? AnyLayout(HStackLayout(spacing: 2)) : AnyLayout(VStackLayout(spacing: 2))
            layout {
                ForEach(0..<2, id: \.self) { index in
                    // The chips sit below the top bar and clear of the Dynamic Island / notch.
                    let chipInset = EdgeInsets(top: index == 0 || sideBySide ? insets.top + 56 : 8,
                                               leading: index == 0 || !sideBySide ? insets.leading + 8 : 8,
                                               bottom: 0, trailing: 8)
                    pane(index, size: paneSize, sideBySide: sideBySide, chipInset: chipInset)
                }
            }
        } else {
            pane(0, size: size, sideBySide: false, chipInset: EdgeInsets())
        }
    }

    private func pane(_ index: Int, size: CGSize, sideBySide: Bool, chipInset: EdgeInsets) -> some View {
        let id = panes.ids[min(index, panes.ids.count - 1)]
        let comparing = panes.isComparing
        let full = display(id)
        // One photo whose full image is not decoded yet (scrubbing, playing): its preview, at the same zoom.
        let preview = !comparing && full == nil && previewsReady >= 0 ? model.images.scrubImage(id) : nil
        let image = full ?? preview.map { CullDisplayImage(image: $0, lowConfidence: false, note: nil) }
        let previewEdge = preview.map { Double(max($0.size.width * $0.scale, $0.size.height * $0.scale)) }
        let referenceEdge = zoomReference.map { Double(max($0.width, $0.height)) }
        let linked = comparing && linkMode != .off
        // Linked Zoom off: B keeps its own zoom.
        let zoom = comparing && linkMode == .off && index == 1 ? paneBZoom : model.zoom
        let anchor = paneAnchor(id)
        let lock = comparing ? linkMode == .followSubject : headLock
        let isActive = index == panes.active
        // Paging previews only for the single photo (compare panes page without a slide).
        let previousID = !comparing && neighboursReady >= 0 ? panes.neighbour(-1, frames: frames) : nil
        let nextID = !comparing ? panes.neighbour(1, frames: frames) : nil
        // Keep / Reject moves to the next undecided frame (as in the reviews): that frame flies in.
        let afterID = !comparing ? (frameAfterDecision(on: id) ?? nextID) : nil
        return ZStack(alignment: .topLeading) {
            ZoomableImageView(image: image?.image,
                              scale: ZoomMath.paneScale(shared: zoom.scale, reference: zoomReference,
                                                        image: Self.pixelSize(image?.image), viewport: size),
                              centre: ZoomMath.paneCentre(shared: zoom.centre, sharedAnchor: zoom.anchor,
                                                          frameAnchor: anchor, headLock: lock),
                              revision: zoom.revision,
                              anchor: anchor,
                              sync: linked ? sync : nil,
                              onSwipe: { handleSwipe($0, id: id, pane: index) },
                              onDoubleTap: { point in doubleTap(at: point, pane: index) },
                              onSingleTap: { _ in tapped(pane: index) },
                              onUserZoom: { scale, centre in userZoomed(scale: scale, centre: centre, pane: index) },
                              previousImage: previousID.flatMap { model.images.slideImage($0) },
                              nextImage: nextID.flatMap { model.images.slideImage($0) },
                              neighboursAreReduced: true,
                              placeholder: image == nil ? model.images.slideImage(id) : nil,
                              canGoPrevious: comparing || previousID != nil,
                              canGoNext: comparing || nextID != nil,
                              imageAfterDecision: afterID.flatMap { model.images.slideImage($0) },
                              usesImageAfterDecision: !comparing,
                              request: isActive && !comparing ? swipeRequest : nil,
                              frameKey: id.rawValue,
                              // One photo: a sideways drag scrubs through the burst, press and hold plays it.
                              onScrub: comparing ? nil : { scrubDrag($0) },
                              onHold: comparing || frames.count < 2 ? nil : { hold($0) },
                              zoomLimitFactor: CGFloat(BurstScrub.zoomLimitFactor(fullLongEdge: preview == nil ? nil : referenceEdge,
                                                                                  previewLongEdge: previewEdge)),
                              imageIsPreview: preview != nil)
                .accessibilityLabel(paneLabel(id, index: index, sideBySide: sideBySide))
                .accessibilityHint(comparing && !isActive ? "Double-tap to steer this photo." : "Actions available: Keep, Reject, Favorite, next and previous photo.")
                .accessibilityAction(named: "Keep") { decide(.keep, pane: index, advance: false) }
                .accessibilityAction(named: "Reject") { decide(.reject, pane: index, advance: false) }
                .accessibilityAction(named: model.isFavorite(id) ? "Remove Favorite" : "Favorite") { toggleFavorite(pane: index) }
                .accessibilityAction(named: "Next photo") { panes.activate(index); step(1) }
                .accessibilityAction(named: "Previous photo") { panes.activate(index); step(-1) }
            if image == nil {
                if let reason = failures[id] ?? model.images.failure(id) {
                    CullImageUnavailable(reason: reason)
                } else if model.images.cachedReduced(id) == nil {
                    // Never blank: the small preview stands in until the full-size photo is decoded (a
                    // reduced copy of a neighbour stands in on its own).
                    loadingPlaceholder(id)
                }
            }
            if !comparing && focusCheckOn, let pixels = Self.pixelSize(full?.image) {
                focusBox(size: size, pixels: pixels, id: id)
            }
            if comparing && showsOverlay {
                paneChip(id, index: index, isActive: isActive, paneWidth: size.width - chipInset.leading - chipInset.trailing)
                    .padding(chipInset)
            }
        }
        .frame(width: size.width, height: size.height)
        .overlay {
            if showsOverlay {
                CullDecisionBorder(decision: model.decision(id), lineWidth: 3)
                if comparing && isActive {
                    Rectangle().strokeBorder(Color.accentColor, lineWidth: 3).padding(3)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        .clipped()
    }

    private func loadingPlaceholder(_ id: CullContentID) -> some View {
        ZStack {
            if neighboursReady >= 0, let thumb = model.images.cachedThumbnail(id) {
                Image(uiImage: thumb)
                    .resizable()
                    .scaledToFit()
                    .accessibilityHidden(true)
            }
            VStack(spacing: 8) {
                ProgressView().tint(.white)
                if loadingTooLong {
                    Text("Still loading the full-size photo\u{2026}")
                        .font(.footnote)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .overPhotoBackground(Capsule())
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    /// "A Frame 4 ⌄" over each compare photo: a menu of the burst's frames, so either pane can be
    /// replaced; B also has Previous and Next (design spec v2, screen 17).
    private func paneChip(_ id: CullContentID, index: Int, isActive: Bool, paneWidth: CGFloat) -> some View {
        let letter = index == 0 ? "A" : "B"
        let showsWord = CompactHeightLayout.compareChipShowsDecisionWord(paneWidth: Double(paneWidth),
                                                                         hasSteps: index == 1 && !usesStackedCompare)
        // Rebuilt only when what the chip and its menu show changes, not on every analysis update.
        let key = ChipMenuKey(frames: frames, id: id, letter: letter, isActive: isActive, decision: model.decision(id),
                              favorite: model.isFavorite(id), suggested: isSuggested(id), stacked: usesStackedCompare,
                              showsWord: showsWord)
        return HStack(spacing: 4) {
            StableMenu(key: key) {
                ForEach(frames, id: \.self) { frame in
                    Button {
                        panes.activate(index)
                        panes.show(frame)
                    } label: {
                        if frame == id {
                            Label(frameText(frame), systemImage: "checkmark")
                        } else {
                            Text(frameText(frame))
                        }
                    }
                }
            } label: {
                chipLabel(id, letter: letter, isActive: isActive, showsWord: showsWord)
            }
            .equatable()
            .accessibilityLabel(chipAccessibilityLabel(id, letter: letter))
            .accessibilityHint("Choose the frame shown in \(letter).")
            if index == 1 && !usesStackedCompare {
                chipStep("chevron.left", label: "Previous Frame in B") { panes.activate(1); step(-1) }
                chipStep("chevron.right", label: "Next Frame in B") { panes.activate(1); step(1) }
            }
        }
    }

    private struct ChipMenuKey: Equatable {
        let frames: [CullContentID]
        let id: CullContentID
        let letter: String
        let isActive: Bool
        let decision: CullDecision
        let favorite: Bool
        let suggested: Bool
        let stacked: Bool
        let showsWord: Bool
    }

    private struct MoreMenuKey: Equatable {
        let frames: [CullContentID]
        let modes: [CullLinkedZoom]
        let mode: CullLinkedZoom
        let canUndo: Bool
        let capsule: String
        let iconOnly: Bool
    }

    /// Suggested as a keeper (Best or Keep), as the chip shows it.
    private func isSuggested(_ id: CullContentID) -> Bool {
        guard let suggestion = model.burst(id)?.ranks[id]?.suggestion else { return false }
        return suggestion == .best || suggestion == .keep
    }

    private func chipStep(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .overPhotoBackground(Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func chipLabel(_ id: CullContentID, letter: String, isActive: Bool, showsWord: Bool = true) -> some View {
        HStack(spacing: 6) {
            Text(letter)
                .font(.caption.weight(.heavy))
                .foregroundStyle(.black)
                .frame(minWidth: 18, minHeight: 18)
                .background(.white, in: RoundedRectangle(cornerRadius: 4))
            Text(frameText(id))
                .monospaced()
                .lineLimit(1)
                .fixedSize()
            // The photo's border shows its decision; the half-width chips of the stacked layout keep to
            // the letter and the frame so the words never break.
            // A narrow side-by-side pane (phone landscape) keeps to them as well (`compareChipShowsDecisionWord`).
            let words = showsWord && !usesStackedCompare
            switch words ? model.decision(id) : CullDecision.undecided {
            case .keep: Label("Kept", systemImage: "checkmark").labelStyle(.titleAndIcon)
            case .reject: Label("Rejected", systemImage: "xmark").labelStyle(.titleAndIcon)
            case .undecided:
                if words, let suggestion = model.burst(id)?.ranks[id]?.suggestion, suggestion == .best || suggestion == .keep {
                    Label("Suggested", systemImage: "sparkles").labelStyle(.titleAndIcon)
                }
            }
            if model.isFavorite(id) {
                Image(systemName: "heart.fill").foregroundStyle(.pink)
                    .accessibilityHidden(true)
            }
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.bold))
                .accessibilityHidden(true)
        }
        .font(.caption.weight(.semibold))
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        // One line: a half-width pane (Compare 2 in phone landscape) never stacks "Re- / ject / ed".
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .frame(minHeight: 32)
        .overPhotoBackground(Capsule())
        .overlay(Capsule().strokeBorder(isActive ? Color.accentColor : .clear, lineWidth: 2))
        .foregroundStyle(.white)
        .contentShape(Capsule())
    }

    /// "A, frame 4, suggested, undecided."
    private func chipAccessibilityLabel(_ id: CullContentID, letter: String) -> String {
        var parts = [letter, frameText(id).lowercased()]
        switch model.decision(id) {
        case .keep: parts.append("kept")
        case .reject: parts.append("rejected")
        case .undecided:
            if let suggestion = model.burst(id)?.ranks[id]?.suggestion, suggestion == .best || suggestion == .keep {
                parts.append("suggested")
            }
            parts.append("undecided")
        }
        return parts.joined(separator: ", ")
    }

    /// Where a pane centres for Linked Zoom: the subject with Follow Subject, else the eye / head anchor.
    private func paneAnchor(_ id: CullContentID) -> CGPoint? {
        if panes.isComparing && linkMode == .followSubject { return model.subjectPoint(for: id) }
        return model.anchor(for: id)
    }

    /// "Frame 4".
    private func frameText(_ id: CullContentID) -> String {
        frames.firstIndex(of: id).map { "Frame \($0 + 1)" } ?? (model.item(id)?.name ?? "")
    }

    private func paneLabel(_ id: CullContentID, index: Int, sideBySide: Bool) -> String {
        var parts: [String] = []
        if panes.isComparing {
            parts.append(index == 0 ? "A" : "B")
            if index == panes.active { parts.append("steered") }
        }
        if let position = CullFullScreenPanes.position(of: id, in: frames) { parts.append("Photo \(position)") }
        parts.append(model.item(id)?.name ?? "Photo")
        switch model.decision(id) {
        case .keep: parts.append("Kept")
        case .reject: parts.append("Rejected")
        case .undecided: break
        }
        if model.isFavorite(id) { parts.append("Favorite") }
        return parts.joined(separator: ", ")
    }

    // MARK: Overlay

    private var chrome: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                topBar
                if focusCheckOn && !panes.isComparing {
                    Text("Drag the box to check another area")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .overPhotoBackground(Capsule())
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                        .allowsHitTesting(false)
                }
                if let note = display(panes.activeID)?.note {
                    // Not the full-size photo (a smaller copy, or only a small preview is on the device).
                    CullImageNoteLabel(note: note)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                }
                Spacer(minLength: 0)
                bottomPanel(width: geometry.size.width)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// Close sits on its own at the right, so it never moves off screen. The other controls fit in the rest:
    /// labelled when they fit; then Focus Check as an icon; then (a phone with Nearby, Crop and Edit) One |
    /// Compare 2 as one button and Nearby, Crop and Edit in one Photo Actions menu.
    private var topBar: some View {
        HStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                topBarRow(iconOnlyFocus: false, compact: false)
                topBarRow(iconOnlyFocus: true, compact: false)
                topBarRow(iconOnlyFocus: true, compact: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Close is top-right in workspaces too (design rules §10).
            Button {
                close()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .overPhotoBackground(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close Full Screen")
            .layoutPriority(1)
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    private func topBarRow(iconOnlyFocus: Bool, compact: Bool) -> some View {
        HStack(spacing: 10) {
            if compact {
                compareToggle
            } else {
                // Viewer mode (design spec 03): One | Compare 2.
                Picker("View", selection: Binding(get: { panes.isComparing }, set: { setCompare($0) })) {
                    Text("One").tag(false)
                    Text("Compare 2").tag(true)
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .disabled(frames.count < 2)
                .accessibilityHint("Compare 2 shows two photos of this burst together, zoomed to the same place.")
            }
            Spacer(minLength: 8)
            if panes.isComparing {
                linkedZoomMenu(iconOnly: iconOnlyFocus)
            } else {
                if !focusCheckOn { zoomCapsule }
                focusCheckButton(iconOnly: iconOnlyFocus)
                if compact {
                    photoActionsMenu
                } else {
                    CullEditButtons(source: model.editSource(for: panes.activeID), nearby: model.item(panes.activeID)?.assetIdentifier,
                                    showNearby: { nearby = $0 }) { editing = $0 }
                }
            }
        }
    }

    /// One | Compare 2 as one button, where the segmented control does not fit.
    private var compareToggle: some View {
        Button {
            setCompare(!panes.isComparing)
        } label: {
            Image(systemName: panes.isComparing ? "rectangle" : "rectangle.split.2x1")
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .overPhotoBackground(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .disabled(frames.count < 2)
        .opacity(frames.count < 2 ? 0.4 : 1)
        .accessibilityLabel(panes.isComparing ? "One Photo" : "Compare 2")
        .accessibilityHint("Compare 2 shows two photos of this burst together, zoomed to the same place.")
    }

    private struct PhotoActionsKey: Equatable {
        let id: CullContentID
        let canEdit: Bool
        let nearby: String?
    }

    /// Nearby, Crop and Edit in one menu, where the three buttons do not fit.
    @ViewBuilder
    private var photoActionsMenu: some View {
        let id = panes.activeID
        let source = model.editSource(for: id)
        let asset = model.item(id)?.assetIdentifier
        if source != nil || asset != nil {
            StableMenu(key: PhotoActionsKey(id: id, canEdit: source != nil, nearby: asset)) {
                if let asset {
                    Button {
                        presentAfterMenu { nearby = NearbyPhotosTarget(assetIdentifier: asset) }
                    } label: {
                        Label("Photos Near This One", systemImage: "photo.on.rectangle.angled")
                    }
                }
                if let source {
                    Button {
                        presentAfterMenu { editing = CullEditRequest(source: source, section: .geometry) }
                    } label: {
                        Label("Crop", systemImage: "crop")
                    }
                    Button {
                        presentAfterMenu { editing = CullEditRequest(source: source) }
                    } label: {
                        Label("Edit", systemImage: "slider.horizontal.3")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .overPhotoBackground(Circle())
                    .foregroundStyle(.white)
            }
            .equatable()
            .accessibilityLabel("More actions for this photo")
        }
    }

    /// "Fit", "100%" or the pinch value (design spec v2, 16); a tap toggles Fit and 100% on the subject.
    private var zoomCapsule: some View {
        let text = model.zoom.scale.map { "\(Int(($0 * 100).rounded()))%" } ?? "Fit"
        return Button {
            toggleZoom()
        } label: {
            Text(text)
                .font(.subheadline.weight(.semibold))
                .monospaced()
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minWidth: 56, minHeight: 44)
                .overPhotoBackground(Capsule())
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Zoom")
        .accessibilityValue(model.zoom.scale == nil ? "Fit" : text)
        .accessibilityHint(model.zoom.isZoomed ? "Shows the whole photo." : "Zooms to 100% on the subject.")
    }

    // MARK: Compare 2 at accessibility sizes

    private func axCompareLayout(size: CGSize) -> some View {
        // Landscape on a phone (compact height): photos on the left (about 60% of the width), the title
        // row and the scrolling choices on the right. Portrait: photos on top, choices beneath.
        if verticalSizeClass == .compact || size.width > size.height {
            return AnyView(axCompareLandscape(size: size))
        }
        return AnyView(axComparePortrait(size: size))
    }

    private var axHeader: some View {
        HStack {
            Text("Compare 2")
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 8)
            axMoreMenu
            Button {
                close()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close Full Screen")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
    }

    private var axChoices: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                axChoice("Keep A Only", detail: axDetail(keep: 0)) { decideCompare(.keepAOnly) }
                axChoice("Keep B Only", detail: axDetail(keep: 1)) { decideCompare(.keepBOnly) }
                axChoice("Keep Both", detail: "Both frames are kept.") { decideCompare(.keepBoth) }
                Text(compareScopeText)
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
        }
    }

    private func axComparePortrait(size: CGSize) -> some View {
        let paneHeight = max(140, size.height * 0.45)
        let paneSize = CGSize(width: max(1, (size.width - 2) / 2), height: paneHeight)
        return VStack(spacing: 0) {
            axHeader
            HStack(spacing: 2) {
                ForEach(0..<2, id: \.self) { index in
                    pane(index, size: paneSize, sideBySide: true, chipInset: EdgeInsets(top: 6, leading: 6, bottom: 0, trailing: 6))
                }
            }
            .frame(height: paneHeight)
            axChoices
        }
    }

    private func axCompareLandscape(size: CGSize) -> some View {
        let photosWidth = size.width * 0.6
        let paneSize = CGSize(width: max(1, (photosWidth - 2) / 2), height: max(1, size.height))
        return HStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(0..<2, id: \.self) { index in
                    pane(index, size: paneSize, sideBySide: true, chipInset: EdgeInsets(top: 6, leading: 6, bottom: 0, trailing: 6))
                }
            }
            .frame(width: photosWidth, height: size.height)
            VStack(spacing: 0) {
                axHeader
                axChoices
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// "Frame 4 kept, frame 5 rejected."
    private func axDetail(keep index: Int) -> String {
        guard panes.ids.count == 2 else { return "" }
        let kept = frameText(panes.ids[index])
        let rejected = frameText(panes.ids[1 - index]).lowercased()
        return "\(kept) kept, \(rejected) rejected."
    }

    private func axChoice(_ title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.body).opacity(0.8)
            }
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.white, in: RoundedRectangle(cornerRadius: 14))
            .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.plain)
    }

    /// Linked Zoom, Undo, the frame in A and in B, and back to one photo.
    private var axMoreMenu: some View {
        let subjectInBoth = panes.ids.allSatisfy { model.subjectPoint(for: $0) != nil }
        let modes = CullLinkedZoom.available(subjectInBoth: subjectInBoth)
        let key = MoreMenuKey(frames: frames, modes: modes, mode: linkMode, canUndo: model.canUndo, capsule: "", iconOnly: false)
        return StableMenu(key: key) {
            Picker("Linked Zoom", selection: $linkMode) {
                ForEach(modes) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            Button {
                undo()
            } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
            }
            .disabled(!model.canUndo)
            ForEach(0..<2, id: \.self) { index in
                Menu(index == 0 ? "Frame in A" : "Frame in B") {
                    ForEach(frames, id: \.self) { frame in
                        Button(frameText(frame)) {
                            panes.activate(index)
                            panes.show(frame)
                        }
                    }
                }
            }
            Button {
                setCompare(false)
            } label: {
                Label("One Photo", systemImage: "rectangle")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
        }
        .equatable()
        .accessibilityLabel("More compare options")
    }

    /// Focus Check stays on (filled) across frames until turned off. F on a keyboard.
    private func focusCheckButton(iconOnly: Bool) -> some View {
        Button {
            setFocusCheck(!focusCheckOn)
        } label: {
            Label("Focus Check", systemImage: "viewfinder.circle")
                .labelStyle(AdaptiveLabelStyle(iconOnly: iconOnly))
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .foregroundStyle(focusCheckOn ? Color.black : Color.white)
                .background {
                    if focusCheckOn {
                        Capsule().fill(.white)
                    } else {
                        Capsule().fill(.clear).overPhotoBackground(Capsule())
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Focus Check")
        .accessibilityValue(focusCheckOn ? "On" : "Off")
        .accessibilityHint("Shows the area that decides sharpness, with a verdict and a 100% crop.")
    }

    /// "Linked Zoom · 200%": Same Position, Follow Subject (when both panes have a subject), Off. L on a keyboard.
    private func linkedZoomMenu(iconOnly: Bool) -> some View {
        let subjectInBoth = panes.ids.allSatisfy { model.subjectPoint(for: $0) != nil }
        let modes = CullLinkedZoom.available(subjectInBoth: subjectInBoth)
        let capsule = CullLinkedZoom.capsule(linkMode, scale: model.zoom.scale)
        let key = MoreMenuKey(frames: [], modes: modes, mode: linkMode, canUndo: false, capsule: capsule, iconOnly: iconOnly)
        return StableMenu(key: key) {
            Picker("Linked Zoom", selection: $linkMode) {
                ForEach(modes) { mode in
                    Text(mode.label).tag(mode)
                }
            }
        } label: {
            Label(capsule, systemImage: "link")
                .labelStyle(AdaptiveLabelStyle(iconOnly: iconOnly))
                .font(.subheadline.weight(.semibold))
                .monospaced()
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .overPhotoBackground(Capsule())
                .foregroundStyle(.white)
        }
        .equatable()
        .accessibilityLabel("Linked Zoom")
        .accessibilityValue(linkMode.label)
    }

    private func bottomPanel(width: CGFloat) -> some View {
        let id = panes.activeID
        let panelWidth = min(width, 640)
        return VStack(spacing: 8) {
            if focusCheckOn && !panes.isComparing {
                focusPanel(id)
            } else if !panes.isComparing {
                infoLine(id)
                PhotoCoachCullButton(session: model, id: id, burstLength: frames.isEmpty ? nil : frames.count)   // Learn: Photo Coach
                    .padding(.horizontal, 12).frame(maxWidth: .infinity, alignment: .leading)
                filmstrip
            }
            // Compare 2 keeps the panel short so pane B stays visible on a small iPhone: the frames
            // are chosen with the A / B menus on the panes.
            if panes.isComparing {
                compareDecisions
                    .padding(.horizontal, 12)
            } else {
                DecisionRow(width: panelWidth - 24,
                            canUndo: model.canUndo,
                            isFavorite: model.isFavorite(id),
                            decision: model.decision(id),
                            height: 48,
                            onUndo: { undo() },
                            onReject: { requestDecision(.reject) },
                            onKeep: { requestDecision(.keep) },
                            onFavorite: { toggleFavorite(pane: panes.active) })
                    .padding(.horizontal, 12)
            }
        }
        .padding(.vertical, 8)
        .frame(width: panelWidth)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
        .frame(maxWidth: .infinity)
        .padding(.bottom, 4)
    }

    /// Compare 2 (design spec 04): two equal choices, neither tinted, then Undo and Keep Both. They apply
    /// only to the two frames shown.
    private var compareDecisions: some View {
        VStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { compareButtons }
                VStack(spacing: 8) { compareButtons }
            }
            Text(compareScopeText)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button {
                    undo()
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                        .frame(minHeight: 44)
                }
                .disabled(!model.canUndo)
                Spacer()
                Button {
                    decideCompare(.keepBoth)
                } label: {
                    Text("Keep Both")
                        .font(.body.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .accessibilityHint("Keeps A and B.")
            }
            .foregroundStyle(.white)
        }
    }

    @ViewBuilder
    private var compareButtons: some View {
        compareButton("Keep A Only", hint: "Keeps A and rejects B. The next frame not decided comes into B.") { decideCompare(.keepAOnly) }
        compareButton("Keep B Only", hint: "Keeps B and rejects A. B moves into A and the next frame not decided comes into B.") { decideCompare(.keepBOnly) }
    }

    private func compareButton(_ title: String, hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(.white, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityHint(hint)
    }

    /// "3 of 12  IMG_0003  RAW+J  Kept"
    private func infoLine(_ id: CullContentID) -> some View {
        HStack(spacing: 8) {
            Text(CullFullScreenPanes.position(of: id, in: frames) ?? "")
                .font(.subheadline.weight(.semibold))
                .monospaced()
                .lineLimit(1)
                .fixedSize()
            Text(model.item(id)?.name ?? "")
                .font(.subheadline)
                .lineLimit(1)
                .truncationMode(.middle)
            if let format = model.item(id)?.format {
                CullFormatBadge(format: format, full: true)
            }
            Spacer(minLength: 0)
            // Never broken over lines ("Re- / jected") in the narrower landscape rail: the name gives way.
            CullDecisionTag(decision: model.decision(id))
                .fixedSize()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
    }

    /// The burst's frames in a strip that works like the scrubber in Photos (`PhotoStrip`): drag it and the
    /// frame under the centre shows in the steered photo at once; a tap on a frame slides it to the centre.
    private var filmstrip: some View {
        let frames = self.frames
        return PhotoStrip(ids: frames, current: panes.activeID, metrics: PhotoStripMetrics(height: 44),
                          animated: !(reduceMotion || scrubber.fingerDown || playing),
                          onScrollSelect: { id in
                              guard id != panes.activeID else { return }
                              panes.show(id)
                              scrubber.ticked(at: frames.firstIndex(of: id) ?? 0, frames: frames,
                                              marks: BurstScrubMarks(model: model, burst: model.burst(burstID)))
                          },
                          onScrollingChanged: { moving in
                              if moving { stopPlayback(returning: false) }
                              scrubber.stripScrolling(moving)
                          },
                          accessibilityLabel: "Frames",
                          accessibilityValue: { id in
                              filmstripLabel(id, isActive: id == panes.activeID, isOther: id == panes.otherID)
                          },
                          onSelect: { id in panes.show(id) }) { id, cell in
            stripCell(id, cell: cell)
        }
    }

    private func stripCell(_ id: CullContentID, cell: PhotoStripCell) -> some View {
        let decision = model.decision(id)
        let isOther = id == panes.otherID
        return Button {
            panes.show(id)
        } label: {
            CullThumbnail(model: model, id: id, size: 44, showsFormat: false, width: cell.width)
                .overlay {
                    if isOther {
                        Rectangle().strokeBorder(.white, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                    } else {
                        CullDecisionBorder(decision: decision, lineWidth: 2)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                .opacity(decision == .reject ? 0.55 : 1)
                .burstScrubRing(scrubber.ring, id: id, cornerRadius: 3)
        }
        .buttonStyle(.plain)
        .cullQuickLook(model: model, id: id)
    }

    private func filmstripLabel(_ id: CullContentID, isActive: Bool, isOther: Bool) -> String {
        var parts = [model.item(id)?.name ?? "Photo"]
        if let position = CullFullScreenPanes.position(of: id, in: frames) { parts.append(position) }
        if isActive { parts.append("shown, steered") } else if isOther { parts.append("shown in the other photo") }
        switch model.decision(id) {
        case .keep: parts.append("Kept")
        case .reject: parts.append("Rejected")
        case .undecided: break
        }
        return parts.joined(separator: ", ")
    }

    /// The shell's Undo message, shown here because a full-screen cover hides the tab's slot.
    private var toastView: some View {
        VStack {
            Spacer()
            UndoBanner(center: UndoCenter.shared, commandZ: false)
                // Above the decision buttons when they show.
                .padding(.bottom, showsOverlay ? 190 : 12)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    // MARK: Behaviour

    private func close() {
        onClose(panes)
    }

    private func setCompare(_ on: Bool) {
        // A new pane must never replay an earlier button's fly-off (it would decide again).
        swipeRequest = nil
        if on { focusCheckOn = false }
        panes.setCompare(on, frames: frames)
    }

    /// One tap: on the photo you steer, shows or hides the controls; on the other compare photo,
    /// makes it the steered one.
    private func tapped(pane index: Int) {
        if panes.isComparing && index != panes.active {
            panes.activate(index)
            return
        }
        withAnimation(.easeInOut(duration: 0.2)) { overlayVisible.toggle() }
    }

    private func step(_ offset: Int, quietAtEnd: Bool = false) {
        stopPlayback(returning: false)
        // No haptic for changing frame (design spec v2); at the first / last frame: stay in this burst.
        if panes.step(offset, frames: frames) {
            scrubber.noteStep()
        } else if !quietAtEnd {
            CullHaptics.play(.error)
        }
    }

    // MARK: Scrubbing

    /// Shows frame `index` in the steered photo, with the selection tick, when it is not shown already.
    private func scrubTo(_ index: Int) {
        guard frames.indices.contains(index), frames[index] != panes.activeID else { return }
        panes.show(frames[index])
        scrubber.ticked(at: index, frames: frames, marks: BurstScrubMarks(model: model, burst: model.burst(burstID)))
    }

    private func scrubDrag(_ event: ZoomScrub) {
        switch event {
        case .began:
            stopPlayback(returning: false)
            scrubber.beginDrag(at: frames.firstIndex(of: panes.activeID) ?? 0)
        case .changed(let dx, let width):
            scrubTo(scrubber.dragTarget(dragX: dx, width: width, count: frames.count))
        case .ended:
            scrubber.endDrag()
        }
    }

    /// Press and hold: the burst plays from its first frame at its shooting rate; letting go returns.
    private func hold(_ down: Bool) {
        guard down else {
            stopPlayback(returning: true)
            return
        }
        guard !panes.isComparing, frames.count > 1 else { return }
        heldFrame = panes.activeID
        playing = true
        let frames = self.frames
        let interval = BurstPlayback.frameInterval(captureDates: frames.map { model.item($0)?.captureDate })
        scrubber.play(count: frames.count, interval: interval) { index in
            guard playing, frames.indices.contains(index) else { return }
            panes.show(frames[index])
        }
    }

    private func stopPlayback(returning: Bool) {
        scrubber.stopPlaying()
        guard playing else { return }
        playing = false
        if returning, let held = heldFrame, frames.contains(held) { panes.show(held) }
        heldFrame = nil
    }

    /// `id` is the photo that was in the pane when the swipe ended (or the button's fly-off started). The
    /// decision is for that photo; the viewer moves on only if the pane still shows it.
    private func handleSwipe(_ swipe: ZoomSwipe, id: CullContentID, pane index: Int) {
        // The request (if a button started this) is used up.
        swipeRequest = nil
        let onScreen = panes.ids.indices.contains(index) && CullViewerRules.movesOn(after: id, current: panes.ids[index])
        let comparing = panes.isComparing
        if onScreen { panes.activate(index) }
        switch swipe {
        case .left: if onScreen { step(1) }
        case .right: if onScreen { step(-1) }
        // Single photo: as in the review, keep / reject and move on. Compare: marks that photo only.
        case .up: decide(.keep, id: id, pane: index, advance: !comparing && onScreen, bySwipe: comparing)
        case .down: decide(.reject, id: id, pane: index, advance: !comparing && onScreen, bySwipe: comparing)
        }
    }

    /// Keep / Reject buttons. Single photo: the photo plays the swipe's fly-off, which then decides and
    /// moves on (as in the review). Compare: marks the steered photo and stays.
    private func requestDecision(_ decision: CullDecision) {
        if !panes.isComparing, display(panes.activeID) != nil {
            guard CullViewerRules.acceptsDecisionPress(pending: swipeRequest, shown: panes.activeID) else { return }
            swipeRequest = CullSwipeRequest(kind: decision == .keep ? .keep : .reject, frameID: panes.activeID)
        } else {
            decide(decision, pane: panes.active, advance: false)
        }
    }

    /// The review's decision call (`setDecision`), with haptic and Undo.
    /// `bySwipe` in Compare 2: a swipe on a small pane is easy to make by accident, so the banner says
    /// it was a swipe, shows the decision's colour and stays longer, with Undo.
    private func decide(_ decision: CullDecision, pane index: Int, advance: Bool, bySwipe: Bool = false) {
        guard panes.ids.indices.contains(index) else { return }
        decide(decision, id: panes.ids[index], pane: index, advance: advance, bySwipe: bySwipe)
    }

    private func decide(_ decision: CullDecision, id: CullContentID, pane index: Int, advance: Bool, bySwipe: Bool = false) {
        let changed = model.setDecision(decision, for: id)
        CullHaptics.decided(decision)
        let name = model.item(id)?.name ?? ""
        let verb: String
        switch decision {
        case .keep: verb = "Kept"
        case .reject: verb = "Rejected"
        case .undecided: verb = "Cleared mark on"
        }
        // No message when the photo already had this mark: its Undo would undo an earlier change.
        if changed {
            showToast(bySwipe ? "Swiped: \(verb) \(name)" : "\(verb) \(name)",
                      decision: bySwipe ? decision : nil, seconds: bySwipe ? 8 : 6)
        }
        if advance {
            panes.activate(index)
            // The next undecided frame, as in Burst Review and Quick Review; with none left, the next frame.
            if let next = frameAfterDecision(on: id) {
                panes.show(next)
            } else {
                panes.step(1, frames: frames)
            }
        }
    }

    /// The frame a Keep or Reject on `id` moves to: the next undecided one (nil when none is left).
    private func frameAfterDecision(on id: CullContentID) -> CullContentID? {
        CullViewerRules.frameAfterDecision(on: id, frames: frames) { model.decision($0) == .undecided }
    }

    /// Keep A Only / Keep B Only / Keep Both: one Undo step for both frames.
    private func decideCompare(_ choice: CullCompareChoice) {
        guard let outcome = CullCompareChoice.outcome(choice, panes: panes, frames: frames, decisions: model.decisions) else { return }
        swipeRequest = nil
        model.setDecisions(outcome.decisions)
        CullHaptics.decided(.keep)
        let summary = CullCompareChoice.summary(outcome, frames: frames)
        if let next = outcome.next {
            panes = next
            showToast(summary)
        } else {
            panes = CullFullScreenPanes(single: outcome.winner)
            let kept = frames.filter { model.decision($0) == .keep }.count
            let rejected = frames.filter { model.decision($0) == .reject }.count
            CullHaptics.burstDone()
            showToast("Burst done: \(kept) kept, \(rejected) rejected")
        }
    }

    private func toggleFavorite(pane index: Int) {
        guard panes.ids.indices.contains(index) else { return }
        let id = panes.ids[index]
        let on = !model.isFavorite(id)
        model.toggleFavorite(id)
        CullHeartFeedback.tapped(on: on)
        if on && !panes.isComparing { swipeRequest = CullSwipeRequest(kind: .favorite) }
        showToast(on ? "Favorite: \(model.item(id)?.name ?? "")" : "Removed Favorite")
    }

    private func undo() {
        guard model.canUndo else { return }
        model.undo()
        CullHaptics.undo()
    }

    private func showToast(_ text: String, decision: CullDecision? = nil, seconds: Double = 6) {
        // The shell's Undo message, bound to exactly this change (see CullSessionModel.postUndo).
        model.postUndo(text)
    }

    /// Double-tap: zoomed in -> fit; at fit -> 100% on the tapped point of that photo. In Focus Check the
    /// box moves to the tapped point instead.
    private func doubleTap(at point: CGPoint, pane index: Int) {
        // A double-tap on a pane that went (compare ended in the same moment) is ignored, as Keep and Reject are.
        guard panes.ids.indices.contains(index) else { return }
        panes.activate(index)
        let id = panes.ids[index]
        if focusCheckOn && !panes.isComparing {
            moveBox(id: id, to: point)
            return
        }
        if panes.isComparing && linkMode == .off && index == 1 {
            var zoom = paneBZoom
            zoom.revision += 1
            if zoom.isZoomed {
                zoom.scale = nil
            } else {
                zoom.scale = 1
                zoom.centre = point
            }
            paneBZoom = zoom
            return
        }
        var zoom = model.zoom
        zoom.revision += 1
        if zoom.isZoomed {
            zoom.scale = nil
        } else {
            zoom.scale = 1
            zoom.centre = point
            zoom.anchor = model.anchor(for: id)
            zoomReference = Self.pixelSize(display(id)?.image)
        }
        model.zoom = zoom
    }

    /// Space: 100% on the steered photo's eye / head (or subject), or back to fit.
    private func toggleZoom() {
        let id = panes.activeID
        var zoom = model.zoom
        zoom.revision += 1
        if zoom.isZoomed {
            zoom.scale = nil
        } else {
            // Focus Check: the eye, head or subject; for plants and scenes the sharpest area.
            let check = model.focusCheck(for: id)
            zoom.scale = 1
            zoom.centre = check.point
            zoom.anchor = model.anchor(for: id)
            zoomReference = Self.pixelSize(display(id)?.image)
            showFocusNote(check.phrase)
        }
        model.zoom = zoom
    }

    // MARK: Focus Check

    /// "Decides frames 4 and 5 only. “Only” rejects the other one."
    private var compareScopeText: String {
        let numbers = panes.ids.compactMap { frames.firstIndex(of: $0).map { "\($0 + 1)" } }
        let which = numbers.count == 2 ? "frames \(numbers[0]) and \(numbers[1])" : "these two frames"
        return "Decides \(which) only. \u{201C}Only\u{201D} rejects the other one."
    }

    private func setFocusCheck(_ on: Bool) {
        focusCheckOn = on
        checkBox = nil
        areaVerdict = nil
        if on {
            // The whole photo with the box; the 100% view is the crop in the panel.
            model.zoom = CullZoomState(revision: model.zoom.revision + 1)
        }
    }

    /// Box size: 104 points of the panel's crop at one image pixel per screen pixel.
    private var boxPixels: Double { 104 * Double(displayScale) }

    private func currentBox(id: CullContentID, pixels: CGSize) -> NormRect {
        if let checkBox { return checkBox }
        let point = model.focusCheck(for: id).point
        return CullFocusVerdict.box(centre: (Double(point.x), Double(point.y)), pixels: boxPixels,
                                    imageWidth: Double(pixels.width), imageHeight: Double(pixels.height))
    }

    private func moveBox(id: CullContentID, to point: CGPoint) {
        guard let pixels = Self.pixelSize(display(id)?.image) else { return }
        checkBox = CullFocusVerdict.box(centre: (Double(point.x), Double(point.y)), pixels: boxPixels,
                                        imageWidth: Double(pixels.width), imageHeight: Double(pixels.height))
    }

    private func nudgeBox(id: CullContentID, dx: Double, dy: Double) {
        guard let pixels = Self.pixelSize(display(id)?.image) else { return }
        let box = currentBox(id: id, pixels: pixels)
        moveBox(id: id, to: CGPoint(x: box.midX + dx, y: box.midY + dy))
    }

    private func backToSubject() {
        checkBox = nil
        areaVerdict = nil
        CullHaptics.play(.detent)
    }

    /// The white box over the photo (fit): drag it or its handle; double-tap to go back to the subject.
    private func focusBox(size: CGSize, pixels: CGSize, id: CullContentID) -> some View {
        let fit = min(size.width / pixels.width, size.height / pixels.height)
        let drawn = CGSize(width: pixels.width * fit, height: pixels.height * fit)
        let origin = CGPoint(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2)
        let box = currentBox(id: id, pixels: pixels)
        let rect = CGRect(x: origin.x + box.x * drawn.width, y: origin.y + box.y * drawn.height,
                          width: max(28, box.width * drawn.width), height: max(28, box.height * drawn.height))
        return Rectangle()
            .strokeBorder(.white, lineWidth: 2)
            .background(Color.white.opacity(0.001))
            .frame(width: rect.width, height: rect.height)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "hand.point.up.left.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.black)
                    .frame(width: 28, height: 28)
                    .background(.white, in: Circle())
                    .offset(x: 14, y: 14)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle().inset(by: -16))
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        let start = dragOrigin ?? box
                        if dragOrigin == nil { dragOrigin = box }
                        let centre = CGPoint(x: start.midX + value.translation.width / drawn.width,
                                             y: start.midY + value.translation.height / drawn.height)
                        moveBox(id: id, to: centre)
                    }
                    .onEnded { _ in dragOrigin = nil }
            )
            .onTapGesture(count: 2) { backToSubject() }
            .position(x: rect.midX, y: rect.midY)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .accessibilityElement()
            .accessibilityLabel("Checked area")
            .accessibilityValue("\(Int((box.midX * 100).rounded()))% across, \(Int((box.midY * 100).rounded()))% down")
            .accessibilityHint("Swipe up or down to move it up or down; actions move it left or right.")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: nudgeBox(id: id, dx: 0, dy: -0.05)
                case .decrement: nudgeBox(id: id, dx: 0, dy: 0.05)
                @unknown default: break
                }
            }
            .accessibilityAction(named: "Move Left") { nudgeBox(id: id, dx: -0.05, dy: 0) }
            .accessibilityAction(named: "Move Right") { nudgeBox(id: id, dx: 0.05, dy: 0) }
            .accessibilityAction(named: "Back to Subject") { backToSubject() }
    }

    private var focusTaskKey: String {
        guard focusCheckOn, !panes.isComparing else { return "off" }
        let id = panes.activeID
        let box = checkBox.map { String(format: "%.4f,%.4f", $0.x, $0.y) } ?? "subject"
        return "\(id.rawValue)|\(box)|\(display(id) != nil)|\(displayScale)"
    }

    /// The 100% crop of the box and, after the box was moved, that area's verdict.
    private func updateFocusCheck() async {
        guard focusCheckOn, !panes.isComparing else {
            checkCrop = nil
            return
        }
        let id = panes.activeID
        guard let shown = display(id), let image = shown.image.cgImage else {
            checkCrop = nil
            return
        }
        let pixels = CGSize(width: image.width, height: image.height)
        let box = currentBox(id: id, pixels: pixels)
        let rect = CGRect(x: box.x * Double(image.width), y: box.y * Double(image.height),
                          width: box.width * Double(image.width), height: box.height * Double(image.height)).integral
        // A copy in its own bitmap: `cropping` would keep the whole full-size image alive.
        checkCrop = CullImageResize.copyCrop(image, rect: rect).map { UIImage(cgImage: $0) }
        guard let moved = checkBox else {
            areaVerdict = nil
            return
        }
        // Wait for the drag to settle before measuring.
        try? await Task.sleep(nanoseconds: 150_000_000)
        guard !Task.isCancelled else { return }
        let ratio = await CullBlockingWork.perform(.interactive) { CullFocusArea.ratio(image: image, box: moved) }
        guard !Task.isCancelled else { return }
        let source = model.focusSource(for: id, display: shown)
        areaVerdict = ratio.map { CullFocusVerdict.area(ratio: $0, source: source) }
            ?? CullFocusVerdict.Result(symbol: .info, title: "This area is too small or too plain to judge.",
                                       evidence: "Drag the box to a part with detail.", source: source.line)
    }

    /// Crop, verdict, evidence and source; then the sharpness of every frame (a chart, or a list at
    /// accessibility sizes and with VoiceOver).
    private func focusPanel(_ id: CullContentID) -> some View {
        let verdict = areaVerdict ?? model.focusVerdict(for: id, display: display(id))
        let useList = typeSize.isAccessibilitySize || voiceOver
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                ZStack(alignment: .bottomLeading) {
                    Color(white: 0.15)
                    if let checkCrop {
                        Image(uiImage: checkCrop)
                            .resizable()
                            .interpolation(.none)
                            .scaledToFill()
                    }
                    Text("100%")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.7), in: Capsule())
                        .padding(4)
                }
                .frame(width: 104, height: 104)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Label(verdict.title, systemImage: verdict.symbol.rawValue)
                        .font(.headline)
                    if !verdict.evidence.isEmpty {
                        Text(verdict.evidence)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    Text(verdict.source)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.85))
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
            if useList {
                Button("Show Frames by Sharpness") { showSharpnessList = true }
                    .frame(minHeight: 44)
            } else {
                sharpnessChart
                HStack {
                    Text("Estimated sharpness by frame")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    Button("Show as List") { showSharpnessList = true }
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
    }

    /// One bar per frame, height = estimated sharpness; 1st, 2nd and 3rd as text; tap a bar to go there.
    private var sharpnessChart: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(frames, id: \.self) { frame in
                let rank = model.burst(frame)?.ranks[frame]
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(frame == panes.activeID ? Color.white : Color.white.opacity(0.35))
                        .frame(height: max(4, 40 * CGFloat(rank?.relativeSharpness ?? 0)))
                    Text(rank.flatMap { CullFocusVerdict.placeLabel(rank: $0.sharpnessRank) } ?? " ")
                        .font(.caption2.weight(frame == panes.activeID ? .bold : .regular))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { panes.show(frame) }
            }
        }
        .frame(height: 60)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Estimated sharpness by frame")
        .accessibilityHint("Show as List gives the frames in order.")
    }

    private func showFocusNote(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) { focusNote = text }
        AccessibilityNotification.Announcement(text).post()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: CullFocusNoteTiming.nanoseconds(voiceOver: UIAccessibility.isVoiceOverRunning))
            if focusNote == text { withAnimation(.easeInOut(duration: 0.3)) { focusNote = nil } }
        }
    }

    /// A pinch or pan ended: that becomes the shared zoom, measured on this photo.
    private func userZoomed(scale: CGFloat?, centre: CGPoint, pane index: Int) {
        guard panes.ids.indices.contains(index) else { return }
        let id = panes.ids[index]
        panes.activate(index)
        if focusCheckOn && !panes.isComparing {
            // Focus Check shows the whole photo with the box; the 100% view is the crop below.
            if scale != nil { model.zoom = CullZoomState(revision: model.zoom.revision + 1) }
            return
        }
        if panes.isComparing && linkMode == .off && index == 1 {
            paneBZoom.scale = scale
            paneBZoom.centre = centre
            return
        }
        // Measured on the full image, or on a scrub preview standing in for it (then the reference stays the
        // full image's size, and the scale is converted to it).
        if let shown = display(id)?.image {
            zoomReference = Self.pixelSize(shown)
            model.zoom.scale = scale
        } else if let preview = model.images.scrubImage(id), let reference = zoomReference {
            model.zoom.scale = BurstScrub.sharedScale(fromPreview: scale.map(Double.init),
                                                      fullLongEdge: Double(max(reference.width, reference.height)),
                                                      previewLongEdge: Double(max(preview.size.width * preview.scale,
                                                                                  preview.size.height * preview.scale))).map { CGFloat($0) }
        } else {
            model.zoom.scale = scale
        }
        model.zoom.centre = centre
        model.zoom.anchor = model.anchor(for: id)
    }

    /// iPad keyboard: ← / → within this burst only, Esc closes, Tab switches the steered photo, C turns
    /// Compare 2 on or off, and the review's keys for Keep, Reject, Unmark, Favorite, Undo and zoom.
    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let key: CullKey
        switch press.key {
        case .leftArrow: key = .left
        case .rightArrow: key = .right
        case .upArrow: key = .up
        case .downArrow: key = .down
        case .space: key = .space
        case .return: key = .returnKey
        case .escape: key = .escape
        case .tab: key = .tab
        case .delete, .deleteForward: key = .delete
        default:
            guard let character = press.characters.first else { return .ignored }
            key = .character(character)
        }
        var modifiers: CullKeyModifiers = []
        if press.modifiers.contains(.command) { modifiers.insert(.command) }
        if press.modifiers.contains(.shift) { modifiers.insert(.shift) }
        if press.modifiers.contains(.option) { modifiers.insert(.option) }
        if press.modifiers.contains(.control) { modifiers.insert(.control) }
        guard let command = CullFullScreenCommand.command(for: key, modifiers: modifiers) else { return .ignored }
        if press.phase == .repeat {
            // A held key repeats frame steps only, quietly at the first / last frame.
            if case .step(let offset) = command { step(offset, quietAtEnd: true) }
            return .handled
        }
        switch command {
        case .close: close()
        case .step(let offset): step(offset)
        case .switchPane:
            guard panes.isComparing else { return .ignored }
            panes.switchPane()
        case .toggleCompare:
            guard frames.count > 1 else { return .ignored }
            setCompare(!panes.isComparing)
        case .compare(let choice):
            guard panes.isComparing else { return .ignored }
            decideCompare(choice)
        case .focusCheck:
            guard !panes.isComparing else { return .ignored }
            setFocusCheck(!focusCheckOn)
        case .linkedZoom:
            guard panes.isComparing else { return .ignored }
            linkMode = linkMode == .off ? .samePosition : .off
        case .action(let action):
            switch action {
            case .keep: requestDecision(.keep)
            case .reject: requestDecision(.reject)
            case .clear: decide(.undecided, pane: panes.active, advance: false)
            case .favorite: toggleFavorite(pane: panes.active)
            case .undo: undo()
            case .redo: model.redo()
            case .toggleZoom: toggleZoom()
            default: return .ignored
            }
        }
        return .handled
    }

    // MARK: Loading

    private func load() async {
        guard let source = model.source else { return }
        let ids = panes.ids
        if !panes.isComparing {
            // Scrubbing: the sharp image only once the finger rests; while playing, previews only.
            guard let delay = scrubber.fullImageDelay(playing: playing) else { return }
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                if Task.isCancelled { return }
            }
        }
        // Only the photos on screen stay referenced here (full-size images are large).
        images = images.filter { ids.contains($0.key) }
        // The small previews first (quick), shown until the full-size photos are decoded.
        var newPreviews = false
        for id in ids where display(id) == nil && model.images.cachedThumbnail(id) == nil {
            guard let item = model.item(id) else { continue }
            if await model.images.thumbnail(for: item, source: source) != nil { newPreviews = true }
            if Task.isCancelled { return }
        }
        if newPreviews { neighboursReady += 1 }
        async let neighbours: Void = loadNeighbours(source: source)
        for id in ids where images[id] == nil {
            if let cached = model.images.cachedDisplay(id) {
                images[id] = cached
                continue
            }
            guard let item = model.item(id) else { continue }
            // Tried again each time the photo is shown: an earlier failure may have been a busy moment.
            failures[id] = nil
            let image = await model.images.display(for: item, source: source)
            // Cancelled (the photo changed, the viewer closed): a load cut short is not a failure.
            if Task.isCancelled { return }
            if let image {
                images[id] = image
                if !image.lowConfidence, zoomReference == nil || model.zoom.scale == nil { zoomReference = Self.pixelSize(image.image) }
            } else {
                failures[id] = model.images.failure(id) ?? "\(item.name) could not be loaded."
            }
        }
        await neighbours
    }

    /// Reduced copies of the steered photo's neighbours, so a swipe slides in a photo that is ready
    /// (never a second full-size image). Runs alongside the photo's own load, not after it.
    private func loadNeighbours(source: CullSource) async {
        guard !panes.isComparing else { return }
        var wanted = [1, -1].compactMap { panes.neighbour($0, frames: frames) }
        if let after = frameAfterDecision(on: panes.activeID), !wanted.contains(after) { wanted.append(after) }
        for id in wanted {
            guard model.images.cachedReduced(id) == nil, let item = model.item(id) else { continue }
            _ = await model.images.reducedImage(for: item, source: source)
            if Task.isCancelled { return }
            neighboursReady += 1
        }
        neighboursReady += 1
    }
}

/// Opens the full-screen viewer with Reduce Motion respected (no slide-up when it is on).
enum CullFullScreenPresentation {
    @MainActor
    static func perform(reduceMotion: Bool, _ apply: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = reduceMotion
        withTransaction(transaction) { apply() }
    }
}

/// "Frames by Sharpness" (design spec v2, screen 23): the chart as a list, sharpest first; tap a row to
/// go to that frame.
struct CullSharpnessList: View {
    let model: CullSessionModel
    let frames: [CullContentID]
    let current: CullContentID
    let onChoose: (CullContentID) -> Void

    @Environment(\.dismiss) private var dismiss

    private var ordered: [CullContentID] {
        frames.sorted { (model.burst($0)?.ranks[$0]?.sharpnessRank ?? Int.max) < (model.burst($1)?.ranks[$1]?.sharpnessRank ?? Int.max) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(ordered, id: \.self) { id in
                        row(id)
                    }
                } footer: {
                    Text("Estimated from the photos as decoded. The order compares these \(frames.count) frames with each other only.")
                }
            }
            .dsInlineTitle("Frames by Sharpness")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                }
            }
        }
    }

    private func row(_ id: CullContentID) -> some View {
        let rank = model.burst(id)?.ranks[id]
        let number = (frames.firstIndex(of: id) ?? 0) + 1
        let place = rank.map { CullFocusVerdict.rankSentence(rank: $0.sharpnessRank, of: frames.count) } ?? ""
        let decision: String
        switch model.decision(id) {
        case .keep: decision = "Kept"
        case .reject: decision = "Rejected"
        case .undecided: decision = "Undecided"
        }
        return Button {
            onChoose(id)
        } label: {
            HStack(spacing: 12) {
                CullThumbnail(model: model, id: id, size: 48, showsFormat: false)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Frame \(number)" + (place.isEmpty ? "" : " \u{00B7} " + place.replacingOccurrences(of: ".", with: "")))
                        .font(.body.weight(id == current ? .semibold : .regular))
                    Text(decision)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                ProgressView(value: min(1, max(0, rank?.relativeSharpness ?? 0)))
                    .frame(width: 60)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(id == current ? .isSelected : [])
    }
}
