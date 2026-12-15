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
    @State private var toast: Toast?
    /// Bumped when the neighbours' images are decoded (the image cache is not observable).
    @State private var neighboursReady = 0
    /// The full-size photo has taken longer than a few seconds (says so over the preview).
    @State private var loadingTooLong = false
    /// "100% on the eye" for a moment after Focus Check.
    @State private var focusNote: String?
    @AppStorage(SettingsKey.cullHeadLock) private var headLock = false
    @FocusState private var keyFocus: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.horizontalSizeClass) private var sizeClass

    struct Toast: Equatable {
        let text: String
        /// Shown with the decision's colour and symbol (swipes in Compare 2).
        var decision: CullDecision? = nil
        let id = UUID()
    }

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
            content(insets: outer.safeAreaInsets)
        }
        .environment(\.colorScheme, .dark)
        .statusBarHidden(!showsOverlay)
        .persistentSystemOverlays(showsOverlay ? .automatic : .hidden)
        .focusable()
        .focusEffectDisabled()
        .focused($keyFocus)
        .onKeyPress(phases: .down) { press in handleKey(press) }
        .onAppear {
            sync.headLock = headLock
            keyFocus = true
        }
        .onChange(of: headLock) { _, value in sync.headLock = value }
        .onChange(of: frames) { _, newFrames in
            panes.reconcile(frames: newFrames)
        }
        .onChange(of: panes) { _, _ in keyFocus = true }
        .task(id: loadKey) { await load() }
        .task(id: loadKey) {
            loadingTooLong = false
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { loadingTooLong = true }
        }
    }

    private func content(insets: EdgeInsets) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if frames.isEmpty {
                VStack(spacing: 16) {
                    Text("This burst is no longer there. It may have been regrouped.")
                        .multilineTextAlignment(.center)
                    Button("Close") { close() }
                        .buttonStyle(.borderedProminent)
                }
                .foregroundStyle(.white)
                .padding()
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
        panes.ids.map(\.rawValue).joined(separator: "|") + "#\(panes.active)"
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
        let image = display(id)
        let zoom = model.zoom
        let anchor = model.anchor(for: id)
        let comparing = panes.isComparing
        let isActive = index == panes.active
        // Paging previews only for the single photo (compare panes page without a slide).
        let previousID = !comparing && neighboursReady >= 0 ? panes.neighbour(-1, frames: frames) : nil
        let nextID = !comparing ? panes.neighbour(1, frames: frames) : nil
        return ZStack(alignment: .topLeading) {
            ZoomableImageView(image: image?.image,
                              scale: ZoomMath.paneScale(shared: zoom.scale, reference: zoomReference,
                                                        image: Self.pixelSize(image?.image), viewport: size),
                              centre: ZoomMath.paneCentre(shared: zoom.centre, sharedAnchor: zoom.anchor,
                                                          frameAnchor: anchor, headLock: headLock),
                              revision: zoom.revision,
                              anchor: anchor,
                              sync: comparing ? sync : nil,
                              onSwipe: { handleSwipe($0, pane: index) },
                              onDoubleTap: { point in doubleTap(at: point, pane: index) },
                              onSingleTap: { _ in tapped(pane: index) },
                              onUserZoom: { scale, centre in userZoomed(scale: scale, centre: centre, pane: index) },
                              previousImage: previousID.flatMap { model.images.cachedDisplay($0)?.image },
                              nextImage: nextID.flatMap { model.images.cachedDisplay($0)?.image },
                              canGoPrevious: comparing || previousID != nil,
                              canGoNext: comparing || nextID != nil,
                              request: isActive && !comparing ? swipeRequest : nil)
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
                } else {
                    // Never blank: the small preview stands in until the full-size photo is decoded.
                    loadingPlaceholder(id)
                }
            }
            if comparing && showsOverlay {
                paneChip(id, letter: index == 0 ? "A" : "B", isActive: isActive)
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

    /// "3 of 12 · IMG_0003" over each compare photo; the steered one says so.
    private func paneChip(_ id: CullContentID, letter: String, isActive: Bool) -> some View {
        HStack(spacing: 6) {
            Text(letter)
                .font(.caption.weight(.heavy))
                .foregroundStyle(.black)
                .frame(minWidth: 18, minHeight: 18)
                .background(.white, in: RoundedRectangle(cornerRadius: 4))
            Text(frameText(id))
                .monospacedDigit()
            switch model.decision(id) {
            case .keep: Label("Kept", systemImage: "checkmark").labelStyle(.titleAndIcon)
            case .reject: Label("Rejected", systemImage: "xmark").labelStyle(.titleAndIcon)
            case .undecided:
                if let suggestion = model.burst(id)?.ranks[id]?.suggestion, suggestion == .best || suggestion == .keep {
                    Label("Suggested", systemImage: "sparkles").labelStyle(.titleAndIcon)
                }
            }
            if model.isFavorite(id) {
                Image(systemName: "heart.fill").foregroundStyle(.pink)
                    .accessibilityHidden(true)
            }
        }
        .font(.caption.weight(.semibold))
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .overPhotoBackground(Capsule())
        .overlay(Capsule().strokeBorder(isActive ? Color.accentColor : .clear, lineWidth: 2))
        .foregroundStyle(.white)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
                Spacer(minLength: 0)
                bottomPanel(width: geometry.size.width)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// Labelled when it fits; at large text sizes on a phone, Focus Check shows only its icon.
    private var topBar: some View {
        ViewThatFits(in: .horizontal) {
            topBarRow(iconOnlyFocus: false)
            topBarRow(iconOnlyFocus: true)
        }
    }

    private func topBarRow(iconOnlyFocus: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                close()
            } label: {
                Label("Close", systemImage: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .overPhotoBackground(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close full screen")
            Spacer(minLength: 8)
            Button {
                toggleZoom()
            } label: {
                Label(model.zoom.isZoomed ? "Fit" : "Focus Check",
                      systemImage: model.zoom.isZoomed ? "arrow.down.right.and.arrow.up.left" : "viewfinder.circle")
                    .labelStyle(AdaptiveLabelStyle(iconOnly: iconOnlyFocus))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .overPhotoBackground(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .accessibilityLabel(model.zoom.isZoomed ? "Fit" : "Focus Check")
            .accessibilityHint(model.zoom.isZoomed ? "Shows the whole photo." : "Zooms to 100% where focus matters.")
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
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    private func bottomPanel(width: CGFloat) -> some View {
        let id = panes.activeID
        let panelWidth = min(width, 640)
        return VStack(spacing: 8) {
            infoLine(id)
            filmstrip
            if panes.isComparing {
                compareDecisions
                    .padding(.horizontal, 12)
            } else {
                DecisionRow(width: panelWidth - 24,
                            canUndo: model.canUndo,
                            isFavorite: model.isFavorite(id),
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
            HStack {
                Button {
                    undo()
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                        .frame(minHeight: 44)
                }
                .disabled(!model.canUndo)
                Spacer()
                Text("Only these two frames.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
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
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
            Text(model.item(id)?.name ?? "")
                .font(.subheadline)
                .lineLimit(1)
                .truncationMode(.middle)
            if let format = model.item(id)?.format {
                CullFormatBadge(format: format)
            }
            Spacer(minLength: 0)
            CullDecisionTag(decision: model.decision(id))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
    }

    /// Thin filmstrip of the burst: a tap shows that frame in the steered photo.
    private var filmstrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 4) {
                    ForEach(frames, id: \.self) { id in
                        let decision = model.decision(id)
                        let isActive = id == panes.activeID
                        let isOther = id == panes.otherID
                        Button {
                            panes.show(id)
                        } label: {
                            CullThumbnail(model: model, id: id, size: 40, showsFormat: false)
                                .overlay {
                                    if isActive {
                                        Rectangle().strokeBorder(Color.accentColor, lineWidth: 3)
                                    } else if isOther {
                                        Rectangle().strokeBorder(.white, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                                    } else {
                                        CullDecisionBorder(decision: decision, lineWidth: 2)
                                    }
                                }
                                .opacity(decision == .reject ? 0.55 : 1)
                        }
                        .buttonStyle(.plain)
                        .cullQuickLook(model: model, id: id)
                        .id(id)
                        .accessibilityLabel(filmstripLabel(id, isActive: isActive, isOther: isOther))
                        .accessibilityAddTraits(isActive ? [.isSelected] : [])
                    }
                }
                .padding(.horizontal, 12)
            }
            .frame(height: 44)
            .onAppear { proxy.scrollTo(panes.activeID, anchor: .center) }
            .onChange(of: panes.activeID) { _, id in
                withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(id, anchor: .center) }
            }
        }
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

    @ViewBuilder
    private var toastView: some View {
        if let toast {
            VStack {
                Spacer()
                HStack {
                    if let decision = toast.decision, decision != .undecided {
                        Image(systemName: decision == .keep ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(CullStyle.color(decision))
                            .accessibilityHidden(true)
                    }
                    Text(toast.text).font(.subheadline).lineLimit(1)
                    Spacer()
                    Button("Undo") { undo() }
                        .font(.subheadline.bold())
                        .frame(minWidth: 44, minHeight: 44)
                }
                .padding(.horizontal, 14)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    if let decision = toast.decision, decision != .undecided {
                        RoundedRectangle(cornerRadius: 12).strokeBorder(CullStyle.color(decision), lineWidth: 2)
                    }
                }
                .frame(maxWidth: 520)
                .padding(.horizontal, 12)
                // Above the decision buttons when they show.
                .padding(.bottom, showsOverlay ? 190 : 12)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .motionAwareTransition()
        }
    }

    // MARK: Behaviour

    private func close() {
        onClose(panes)
    }

    private func setCompare(_ on: Bool) {
        // A new pane must never replay an earlier button's fly-off (it would decide again).
        swipeRequest = nil
        panes.setCompare(on, frames: frames)
    }

    /// One tap: on the photo you steer, shows or hides the controls; on the other compare photo,
    /// makes it the steered one.
    private func tapped(pane index: Int) {
        if panes.isComparing && index != panes.active {
            panes.activate(index)
            UISelectionFeedbackGenerator().selectionChanged()
            return
        }
        withAnimation(.easeInOut(duration: 0.2)) { overlayVisible.toggle() }
    }

    private func step(_ offset: Int) {
        if panes.step(offset, frames: frames) {
            UISelectionFeedbackGenerator().selectionChanged()
        } else {
            // At the first / last frame: stay in this burst.
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }
    }

    private func handleSwipe(_ swipe: ZoomSwipe, pane index: Int) {
        // The request (if a button started this) is used up.
        swipeRequest = nil
        panes.activate(index)
        switch swipe {
        case .left: step(1)
        case .right: step(-1)
        // Single photo: as in the review, keep / reject and move on. Compare: marks that photo only.
        case .up: decide(.keep, pane: index, advance: !panes.isComparing, bySwipe: panes.isComparing)
        case .down: decide(.reject, pane: index, advance: !panes.isComparing, bySwipe: panes.isComparing)
        }
    }

    /// Keep / Reject buttons. Single photo: the photo plays the swipe's fly-off, which then decides and
    /// moves on (as in the review). Compare: marks the steered photo and stays.
    private func requestDecision(_ decision: CullDecision) {
        if !panes.isComparing, display(panes.activeID) != nil {
            swipeRequest = CullSwipeRequest(kind: decision == .keep ? .keep : .reject)
        } else {
            decide(decision, pane: panes.active, advance: false)
        }
    }

    /// The review's decision call (`setDecision`), with haptic and Undo.
    /// `bySwipe` in Compare 2: a swipe on a small pane is easy to make by accident, so the banner says
    /// it was a swipe, shows the decision's colour and stays longer, with Undo.
    private func decide(_ decision: CullDecision, pane index: Int, advance: Bool, bySwipe: Bool = false) {
        guard panes.ids.indices.contains(index) else { return }
        let id = panes.ids[index]
        model.setDecision(decision, for: id)
        CullHaptics.decided(decision)
        let name = model.item(id)?.name ?? ""
        let verb: String
        switch decision {
        case .keep: verb = "Kept"
        case .reject: verb = "Rejected"
        case .undecided: verb = "Unmarked"
        }
        showToast(bySwipe ? "Swiped: \(verb) \(name)" : "\(verb) \(name)",
                  decision: bySwipe ? decision : nil, seconds: bySwipe ? 8 : 6)
        if advance {
            panes.activate(index)
            panes.step(1, frames: frames)
        }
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
        withAnimation(reduceMotion ? nil : .default) { toast = nil }
    }

    private func showToast(_ text: String, decision: CullDecision? = nil, seconds: Double = 6) {
        let next = Toast(text: text, decision: decision)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { toast = next }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if toast == next { withAnimation(reduceMotion ? nil : .default) { toast = nil } }
        }
    }

    /// Double-tap: zoomed in -> fit; at fit -> 100% on the tapped point of that photo.
    private func doubleTap(at point: CGPoint, pane index: Int) {
        panes.activate(index)
        let id = panes.ids[index]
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

    private func showFocusNote(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) { focusNote = text }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if focusNote == text { withAnimation(.easeInOut(duration: 0.3)) { focusNote = nil } }
        }
    }

    /// A pinch or pan ended: that becomes the shared zoom, measured on this photo.
    private func userZoomed(scale: CGFloat?, centre: CGPoint, pane index: Int) {
        guard panes.ids.indices.contains(index) else { return }
        let id = panes.ids[index]
        panes.activate(index)
        zoomReference = Self.pixelSize(display(id)?.image)
        model.zoom.scale = scale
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
        for id in ids where images[id] == nil {
            if let cached = model.images.cachedDisplay(id) {
                images[id] = cached
                continue
            }
            guard let item = model.item(id) else { continue }
            if let image = await model.images.display(for: item, source: source) {
                if Task.isCancelled { return }
                images[id] = image
            } else {
                failures[id] = model.images.failure(id) ?? "\(item.name) could not be shown."
            }
        }
        // Decode the steered photo's neighbours, so a swipe slides in a photo that is ready.
        guard !panes.isComparing else { return }
        for offset in [1, -1] {
            guard let id = panes.neighbour(offset, frames: frames), model.images.cachedDisplay(id) == nil,
                  let item = model.item(id) else { continue }
            _ = await model.images.display(for: item, source: source)
            if Task.isCancelled { return }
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
