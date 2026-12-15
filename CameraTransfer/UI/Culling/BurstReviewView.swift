import SwiftUI
import UIKit

extension SettingsKey {
    /// Review: focus-peaking overlay (off by default).
    static let cullShowPeaking = "cullShowPeaking"
    /// Review: "why" caption on the image (on by default).
    static let cullShowWhy = "cullShowWhy"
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
    @State private var sync = ZoomSyncGroup()
    @State private var images: [CullContentID: CullDisplayImage] = [:]
    @State private var imageFailures: [CullContentID: String] = [:]
    @State private var peaks: [CullContentID: UIImage] = [:]
    @State private var loadedBurst: CullContentID?
    @AppStorage(SettingsKey.cullHeadLock) private var headLock = false
    @AppStorage(SettingsKey.cullShowPeaking) private var showPeaking = false
    @AppStorage(SettingsKey.cullShowWhy) private var showWhy = true
    @AppStorage(SettingsKey.cullExperimentalComposite) private var experimentalComposite = false
    @State private var compositeBurst: GroupCompositeTarget?
    @State private var clipBurst: GroupCompositeTarget?
    @State private var confirmDeleteBurst = false
    @State private var showKeys = false
    /// Full-screen viewer (one photo, or two with Compare 2) and the panes it opens with.
    @State private var showFullScreen = false
    @State private var fullScreenStart: CullFullScreenPanes?
    /// "100% on the eye" for a moment after Focus Check.
    @State private var focusNote: String?
    /// After each Keep or Reject (button, key or swipe): what happened, with Undo in thumb reach.
    @State private var toast: DecisionToast?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// Key letters on buttons only on a wide layout with a hardware keyboard (iPad), never on a phone.
    private var showsKeyHints: Bool { HardwareKeyboard.shared.isConnected && sizeClass == .regular }

    struct DecisionToast: Equatable {
        let text: String
        let id = UUID()
    }
    @FocusState private var keyFocus: Bool

    private var burst: CullBurstState? { model.burst(burstID) }

    /// Frames on screen: the current one, then the compare frames.
    private var paneIDs: [CullContentID] {
        guard let current else { return [] }
        guard compareMode else { return [current] }
        return [current] + compareIDs.filter { $0 != current }.prefix(3)
    }

    private var loadKey: String {
        paneIDs.map(\.rawValue).joined(separator: "|") + (showPeaking ? "|peak" : "")
    }

    var body: some View {
        Group {
            if let burst {
                GeometryReader { geometry in
                    let wide = geometry.size.width >= 700
                    VStack(spacing: 0) {
                        imageArea(burst: burst, wide: wide)
                            .frame(minHeight: geometry.size.height * ControlLayout.minimumImageShare(sizeIndex: typeSize.layoutIndex))
                            .overlay(alignment: .bottom) { toastView }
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
                        if let stack = burst.stack {
                            stackBar(burst: burst, stack: stack)
                        }
                        controlBar(burst: burst, width: geometry.size.width)
                        if let notice = model.reviewNotice {
                            Text(notice)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal)
                        }
                        filmstrip(burst: burst, thumbSize: wide ? 84 : 60)
                        decisionBar(burst: burst, width: geometry.size.width)
                    }
                }
                // The review's own key shortcuts are off while the full-screen viewer has the keyboard.
                .background {
                    if !showFullScreen { shortcuts(burst: burst) }
                }
                .focusable()
                .focusEffectDisabled()
                .focused($keyFocus)
                .onKeyPress(phases: .down) { press in handleArrow(press, burst: burst) }
                .onAppear {
                    resetIfNeeded(burst)
                    keyFocus = true
                }
                .onChange(of: compareMode) { _, _ in keyFocus = true }
                .onChange(of: current) { _, _ in keyFocus = true }
                .sheet(isPresented: $showKeys) { CullShortcutsSheet() }
                .fullScreenCover(isPresented: $showFullScreen) {
                    if let start = fullScreenStart {
                        CullFullScreenViewer(model: model, burstID: burstID, start: start) { panes in
                            closeFullScreen(panes)
                        }
                    }
                }
                .onChange(of: burstID) { _, _ in
                    if let burst = self.burst { resetIfNeeded(burst) }
                    keyFocus = true
                }
                .onChange(of: headLock) { _, value in sync.headLock = value }
                .navigationTitle(title(burst))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar(burst: burst) }
                .sheet(item: $compositeBurst) { target in
                    GroupCompositeView(session: model, burstID: target.id)
                }
                .sheet(item: $clipBurst) { target in
                    BurstVideoSheet(model: model, burstID: target.id)
                }
                .confirmationDialog(deleteBurstTitle(burst), isPresented: $confirmDeleteBurst, titleVisibility: .visible) {
                    Button("Delete \(burst.count) photos", role: .destructive) {
                        Task { model.reviewNotice = await model.deleteWholeBurst(burst) }
                    }
                } message: {
                    Text(deleteBurstMessage(burst))
                }
            } else {
                ContentUnavailableView("Burst not found", systemImage: "photo.stack",
                                       description: Text("It may have been regrouped. Pick a burst from the list."))
            }
        }
        .task(id: loadKey) { await loadPanes() }
        .onChange(of: current) { _, _ in model.reviewNotice = nil }
        .cullWorkspace()
    }

    private func deleteBurstTitle(_ burst: CullBurstState) -> String {
        "Delete all \(burst.count) photos of this burst?"
    }

    private func deleteBurstMessage(_ burst: CullBurstState) -> String {
        let summary = model.deletionSummary(burst)
        var text = "\(summary.shots) photos (\(summary.files) files) are marked reject and deleted."
        if summary.pairs > 0 { text += " \(summary.pairs) of them are RAW + JPEG: both versions are deleted." }
        text += model.sourceKind == .photos
            ? " iOS asks you to confirm once more; they stay in Recently Deleted for about 30 days."
            : " This cannot be undone."
        return text
    }

    private func title(_ burst: CullBurstState) -> String {
        let time = model.item(burst.id)?.captureDate.map { $0.formatted(date: .omitted, time: .standard) } ?? ""
        if let stack = burst.stack { return "Focus stack · \(stack.count) frames \(time)" }
        return "\(burst.label) \(time)"
    }

    // MARK: Image area

    @ViewBuilder
    private func imageArea(burst: CullBurstState, wide: Bool) -> some View {
        let ids = paneIDs
        switch ids.count {
        case 0:
            Color.black
        case 1:
            pane(id: ids[0], burst: burst, label: nil)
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

    private func pane(id: CullContentID, burst: CullBurstState, label: String?) -> some View {
        let anchor = model.anchor(for: id)
        let zoom = model.zoom
        let image = images[id] ?? model.images.cachedDisplay(id)
        return ZStack(alignment: .topLeading) {
            ZoomableImageView(image: image?.image,
                              overlay: showPeaking ? peaks[id] : nil,
                              scale: zoom.scale,
                              centre: ZoomMath.paneCentre(shared: zoom.centre, sharedAnchor: zoom.anchor, frameAnchor: anchor, headLock: headLock),
                              revision: zoom.revision,
                              anchor: anchor,
                              sync: paneIDs.count > 1 ? sync : nil,
                              onSwipe: { handleSwipe($0, burst: burst) },
                              onDoubleTap: { point in doubleTap(at: point, on: id) },
                              onUserZoom: { scale, centre in userZoomed(scale: scale, centre: centre, on: id) })
                .accessibilityLabel(paneAccessibilityLabel(id, burst: burst, label: label))
                .accessibilityHint("Actions available: Keep, Reject, Favorite.")
                .accessibilityAction(named: "Keep") { decide(.keep, id: id, burst: burst, advance: false) }
                .accessibilityAction(named: "Reject") { decide(.reject, id: id, burst: burst, advance: false) }
                .accessibilityAction(named: model.isFavorite(id) ? "Remove Favorite" : "Favorite") {
                    let on = !model.isFavorite(id)
                    model.toggleFavorite(id)
                    CullHeartFeedback.tapped(on: on)
                }
                .accessibilityAction(named: "Unmark") { decide(.undecided, id: id, burst: burst, advance: false) }
            if image == nil {
                if let reason = imageFailures[id] {
                    CullImageUnavailable(reason: reason)
                } else {
                    ProgressView().tint(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            paneBadge(id: id, burst: burst, label: label, image: image)
                .padding(6)
            VStack(alignment: .trailing, spacing: 6) {
                if let format = model.item(id)?.format {
                    CullFormatBadge(format: format, compact: paneIDs.count > 2)
                }
                CullHeartButton(model: model, id: id, size: paneIDs.count > 2 ? 34 : 44)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .topTrailing)
            if showWhy, let caption = model.caption(for: id) {
                VStack {
                    Spacer()
                    Text(caption)
                        .font(paneIDs.count > 2 ? .caption2 : .caption)
                        .lineLimit(paneIDs.count > 2 ? 2 : 3)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.black.opacity(0.55))
                        .foregroundStyle(.white)
                        .accessibilityLabel("Why: \(caption)")
                }
                .allowsHitTesting(false)
            }
        }
        .overlay(CullDecisionBorder(decision: model.decision(id)))
        .clipped()
        .contextMenu {
            if id != current {
                Button("Make current") { current = id }
                Button("Remove from compare") { compareIDs.removeAll { $0 == id } }
            }
            CullFavoriteMenuButton(model: model, id: id)
            Button("Keep") { decide(.keep, id: id, burst: burst, advance: false) }
            Button("Reject") { decide(.reject, id: id, burst: burst, advance: false) }
            Button("Unmark") { decide(.undecided, id: id, burst: burst, advance: false) }
            blurButton(id)
            findInPhotosButtons(id)
        }
    }

    private func paneAccessibilityLabel(_ id: CullContentID, burst: CullBurstState, label: String?) -> String {
        var parts: [String] = []
        if let label { parts.append(label) }
        parts.append(model.item(id)?.name ?? "Photo")
        switch model.decision(id) {
        case .keep: parts.append("Kept")
        case .reject: parts.append("Rejected")
        case .undecided:
            if let suggestion = burst.ranks[id]?.suggestion { parts.append("Suggested: \(suggestion.label)") }
        }
        if model.isFavorite(id) { parts.append("Favorite") }
        if showWhy, let caption = model.caption(for: id) { parts.append(caption) }
        return parts.joined(separator: ", ")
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

    private func paneBadge(id: CullContentID, burst: CullBurstState, label: String?, image: CullDisplayImage?) -> some View {
        let rank = burst.ranks[id]
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if let label { Text(label).bold() }
                Text(model.item(id)?.name ?? "")
                let mark = model.mark(id)
                if mark.isUserDecision, let symbol = mark.symbol {
                    Image(systemName: symbol).foregroundStyle(CullStyle.tint(mark))
                    Text(mark.label)
                }
                if let rank {
                    if !mark.isUserDecision {
                        Image(systemName: CullStyle.symbol(rank.suggestion)).foregroundStyle(CullStyle.tint(rank.suggestion))
                    }
                    Text(mark.isUserDecision ? "(suggested: \(rank.suggestion.label.lowercased()))" : rank.suggestion.label)
                    if rank.suggestion != .pending && rank.suggestion != .failed {
                        Text("· sharpness #\(rank.sharpnessRank) (\(Int((rank.relativeSharpness * 100).rounded()))%)")
                    }
                }
            }
            if let stack = burst.stack, stack.result == id {
                Label(stack.resultCertain ? "Stacked result" : "Probably the stacked result", systemImage: "square.stack.3d.down.right.fill")
                    .foregroundStyle(.purple)
            }
            if let format = model.item(id)?.format {
                Text(format.detail)
            }
            if let blur = rank?.why.blur, let label = blur.label {
                Label(label, systemImage: blur.kind == .headSoft ? "drop.halffull" : "wind")
                    .foregroundStyle(blur.kind == .headSoft ? Color.orange : Color.cyan)
            }
            if let eye = rank?.eye {
                Label(eye.label, systemImage: CullStyle.symbol(eye))
                    .foregroundStyle(eye == .uncertain ? Color.yellow : CullStyle.tint(eye))
            }
            if let note = image?.note {
                Text(note).foregroundStyle(.orange)
            } else if image?.lowConfidence == true || model.analyses[id]?.lowConfidence == true {
                Text("Judged from a small preview: lower confidence").foregroundStyle(.orange)
            }
        }
        .font(.caption)
        // Over the photo: one line per fact (truncated, never broken mid-word), capped in size so the
        // photo stays visible; the full text is in Details and in VoiceOver.
        .lineLimit(1)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
        .foregroundStyle(.white)
        .allowsHitTesting(false)
    }

    // MARK: Controls

    /// Focus stacks: what was detected, the choice for this stack, and a one-tap override.
    private func stackBar(burst: CullBurstState, stack: FocusStackSet) -> some View {
        HStack(spacing: 10) {
            Label(stack.evidence == .heuristic ? "Looks like a focus stack (\(stack.count) frames)" : "Focus stack (\(stack.count) frames)",
                  systemImage: "square.stack.3d.down.right")
                .foregroundStyle(.purple)
            Spacer()
            Menu {
                ForEach(FocusStackOption.allCases) { option in
                    Button {
                        model.setStackOption(option, for: burst)
                    } label: {
                        if model.stackOption(for: burst) == option {
                            Label(option.label, systemImage: "checkmark")
                        } else {
                            Text(option.label)
                        }
                    }
                }
            } label: {
                Text(model.stackOption(for: burst).label)
            }
            Button("Treat as normal burst") { model.setStack(false, for: burst) }
                .buttonStyle(.bordered)
        }
        .font(.caption)
        .padding(.horizontal)
        .padding(.vertical, 4)
        .background(Color.purple.opacity(0.08))
    }

    /// View tools (100%, Compare, Peaking, Details): labelled when they fit, icons or one "View" menu
    /// when the width or the text size leaves no room (never labels broken mid-word).
    private func controlBar(burst: CullBurstState, width: CGFloat) -> some View {
        VStack(spacing: 4) {
            if compareMode {
                Menu {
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
                    Label("Frames to Compare", systemImage: "square.grid.2x2")
                        .frame(minHeight: 44)
                }
            }
            AdaptiveActionRow(actions: [
                RowAction(id: "zoom", title: model.zoom.isZoomed ? "Fit" : "Focus Check",
                          symbol: model.zoom.isZoomed ? "arrow.down.right.and.arrow.up.left" : "viewfinder.circle",
                          accessibilityLabel: model.zoom.isZoomed ? "Fit" : "Focus Check at 100%") { toggleDetail() },
                RowAction(id: "compare", title: compareMode ? "Single" : "Compare",
                          symbol: compareMode ? "rectangle" : "rectangle.split.2x2",
                          isDisabled: burst.count < 2 && !compareMode) { toggleCompare(burst: burst) },
                RowAction(id: "peaking", title: showPeaking ? "Peaking On" : "Peaking", symbol: "scope",
                          accessibilityLabel: showPeaking ? "Focus peaking, on" : "Focus peaking") { showPeaking.toggle() },
                RowAction(id: "details", title: "Details", symbol: "info.circle") { showDetails = true }
            ], width: width - 32, menuTitle: "View", menuSymbol: "eye")
        }
        .font(.subheadline)
        .padding(.horizontal)
        .padding(.vertical, 4)
        .sheet(isPresented: $showDetails) {
            if let current {
                CullFrameDetailsView(model: model, id: current, rank: burst.ranks[current])
                    .presentationDetents([.medium, .large])
            }
        }
    }

    private func filmstrip(burst: CullBurstState, thumbSize: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(burst.frameIDs, id: \.self) { id in
                        filmstripCell(id: id, burst: burst, size: thumbSize)
                            .id(id)
                            .onTapGesture { current = id }
                            .cullQuickLook(model: model, id: id) {
                                Button("Compare with current") {
                                    if !compareIDs.contains(id) { compareIDs = Array((compareIDs + [id]).suffix(3)) }
                                    compareMode = true
                                }
                                CullFavoriteMenuButton(model: model, id: id)
                                Button("Keep") { decide(.keep, id: id, burst: burst, advance: false) }
                                Button("Reject") { decide(.reject, id: id, burst: burst, advance: false) }
                                Button("Unmark") { decide(.undecided, id: id, burst: burst, advance: false) }
                                if id != burst.frameIDs.first {
                                    Button("Start a new burst here") { model.split(burst, before: id) }
                                }
                            }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .frame(height: thumbSize + 14)
            .onChange(of: current) { _, id in
                if let id { withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(id, anchor: .center) } }
            }
        }
        .background(CullWorkspace.panel)
        .overlay(alignment: .top) { CullWorkspace.hairline.frame(height: 0.5) }
    }

    private func filmstripCell(id: CullContentID, burst: CullBurstState, size: CGFloat) -> some View {
        let rank = burst.ranks[id]
        let decision = model.decision(id)
        return CullThumbnail(model: model, id: id, size: size)
            .overlay(alignment: .topTrailing) {
                if let rank {
                    // Your decision replaces the suggestion's mark (filled = yours, outlined = suggestion).
                    let mark = CullFrameMark.of(suggestion: rank.suggestion, decision: decision)
                    HStack(spacing: 2) {
                        if rank.suggestion != .pending, rank.suggestion != .failed {
                            Text("#\(rank.sharpnessRank)")
                                .font(.caption2.monospacedDigit().bold())
                                .foregroundStyle(.white)
                        }
                        if let symbol = mark.symbol {
                            Image(systemName: symbol)
                                .font(.caption2.bold())
                                .foregroundStyle(CullStyle.tint(mark))
                        } else if rank.suggestion == .pending || rank.suggestion == .failed {
                            Image(systemName: CullStyle.symbol(rank.suggestion))
                                .font(.caption2.bold())
                                .foregroundStyle(.gray)
                        }
                    }
                    .padding(.horizontal, 3)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(2)
                }
            }
            .overlay(alignment: .topLeading) {
                if let eye = rank?.eye, eye != .open {
                    Image(systemName: CullStyle.symbol(eye))
                        .font(.caption2.bold())
                        .foregroundStyle(eye == .uncertain ? Color.yellow : CullStyle.tint(eye))
                        .padding(3)
                        .background(.black.opacity(0.6), in: Circle())
                        .padding(2)
                }
            }
            .overlay {
                if id == current {
                    Rectangle().strokeBorder(Color.accentColor, lineWidth: 3)
                } else {
                    CullDecisionBorder(decision: decision, lineWidth: 2)
                }
            }
            .opacity(decision == .reject ? 0.55 : 1)
            .accessibilityLabel("\(model.item(id)?.name ?? ""), \(model.item(id)?.format.accessibilityLabel ?? ""), \(rank?.suggestion.label ?? ""), \(rank?.eye?.label ?? ""), \(decision.rawValue)")
    }

    /// Primary decisions stay large in the thumb zone at every size; the secondary burst actions adapt
    /// (labelled, icons only, or one "Burst Actions" menu).
    private func decisionBar(burst: CullBurstState, width: CGFloat) -> some View {
        VStack(spacing: 8) {
            DecisionRow(width: width - 32,
                        canUndo: model.canUndo,
                        isFavorite: current.map { model.isFavorite($0) } == true,
                        onUndo: { model.undo(); toast = nil },
                        onReject: { if let current { decide(.reject, id: current, burst: burst, advance: true) } },
                        onKeep: { if let current { decide(.keep, id: current, burst: burst, advance: true) } },
                        onFavorite: {
                            if let current {
                                let on = !model.isFavorite(current)
                                model.toggleFavorite(current)
                                CullHeartFeedback.tapped(on: on)
                            }
                        })
            AdaptiveActionRow(actions: [
                RowAction(id: "unmark", title: HardwareKeyboard.title("Unmark", shortcut: "U", keyboard: showsKeyHints),
                          symbol: "circle.dashed", isDisabled: current.map { model.decision($0) == .undecided } ?? true,
                          accessibilityLabel: "Unmark this photo") {
                    if let current { decide(.undecided, id: current, burst: burst, advance: false) }
                },
                RowAction(id: "accept", title: burst.isReady ? model.acceptSuggestionsTitle(burst) : "Accept Suggestions",
                          symbol: "wand.and.stars", isDisabled: !burst.isReady || !model.hasSuggestionsToAccept(burst),
                          accessibilityLabel: "Accept suggestions for this burst") {
                    model.acceptSuggestions(burst)
                    goToNextBurst()
                },
                RowAction(id: "rejectBurst", title: "Reject Burst", symbol: "xmark.square", isDestructive: true,
                          isDisabled: burst.count < 2 || model.isFullyRejected(burst),
                          accessibilityLabel: "Reject the whole burst") {
                    model.rejectWholeBurst(burst)
                    goToNextBurst()
                },
                RowAction(id: "next", title: "Next Burst", symbol: "forward.end") { goToNextBurst() }
            ], width: width - 32, menuTitle: "Burst Actions", menuSymbol: "rectangle.stack", allowsIconsOnly: false)
            .font(.subheadline)
            if !burst.isReady {
                Text("Still analysing this burst. Suggestions may change.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private func bigButton(_ title: String, symbol: String, color: Color, shortcut: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.title2.bold())
                Text(HardwareKeyboard.title(title, shortcut: shortcut, keyboard: showsKeyHints)).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 54)
        }
        .buttonStyle(.borderedProminent)
        .tint(color)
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
            if sizeClass == .regular {
                Button {
                    model.undo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .disabled(!model.canUndo)
                .accessibilityLabel("Undo")
                Button {
                    model.redo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                }
                .disabled(!model.canRedo)
                .accessibilityLabel("Redo")
            }
            Menu {
                Section("Burst") {
                    Button {
                        model.rejectAllButPicks(burst)
                        goToNextBurst()
                    } label: {
                        Label(model.rejectRestTitle(burst), systemImage: "star.square.on.square")
                    }
                    .disabled(!burst.isReady || burst.count < 2)
                    Button {
                        clipBurst = GroupCompositeTarget(id: burst.id)
                    } label: {
                        Label("Burst to Video\u{2026}", systemImage: "film.stack")
                    }
                    .disabled(burst.count < 2)
                    Button {
                        model.mergeWithPrevious(burst)
                    } label: {
                        Label("Merge with previous burst", systemImage: "arrow.up.to.line")
                    }
                    .disabled(!model.canMergeWithPrevious(burst))
                    Button {
                        model.mergeWithNext(burst)
                    } label: {
                        Label("Merge with next burst", systemImage: "arrow.down.to.line")
                    }
                    .disabled(!model.canMergeWithNext(burst))
                    Button {
                        if let current { model.split(burst, before: current) }
                    } label: {
                        Label("Start a new burst at this frame", systemImage: "scissors")
                    }
                    .disabled(current == nil || current == burst.frameIDs.first)
                    Button {
                        model.resetBurstEdits(burst)
                    } label: {
                        Label("Automatic grouping for this burst", systemImage: "arrow.counterclockwise")
                    }
                    Button(role: .destructive) {
                        model.rejectWholeBurst(burst)
                    } label: {
                        Label("Reject whole burst (\(burst.count) frames)", systemImage: "xmark.square")
                    }
                    .disabled(model.isFullyRejected(burst))
                    if model.canDeleteDirectly {
                        Button(role: .destructive) {
                            confirmDeleteBurst = true
                        } label: {
                            Label("Delete whole burst...", systemImage: "trash")
                        }
                    }
                }
                Section("Focus stack") {
                    if burst.stack == nil {
                        Button {
                            model.setStack(true, for: burst)
                        } label: {
                            Label("Treat as focus stack", systemImage: "square.stack.3d.down.right")
                        }
                        .disabled(burst.count < 2)
                    } else {
                        Button {
                            model.setStack(false, for: burst)
                        } label: {
                            Label("Treat as normal burst", systemImage: "photo.stack")
                        }
                    }
                    if model.burstEdits.forceStack.contains(burst.id) || model.burstEdits.forceNormal.contains(burst.id) {
                        Button {
                            model.setStack(nil, for: burst)
                        } label: {
                            Label("Detect automatically", systemImage: "wand.and.stars")
                        }
                    }
                }
                if experimentalComposite && burst.count >= 2 && !(model.analyses[burst.bestID]?.faces ?? []).isEmpty {
                    Section("Experimental") {
                        Button {
                            compositeBurst = GroupCompositeTarget(id: burst.id)
                        } label: {
                            Label("Group composite (everyone smiling)...", systemImage: "person.3")
                        }
                        .disabled(!burst.isReady)
                    }
                }
                if let current {
                    Section("This frame") {
                        blurButton(current)
                    }
                }
                if model.sourceKind == .photos, let current {
                    Section("Apple Photos") {
                        findInPhotosButtons(current)
                    }
                }
                Section("View") {
                    Button {
                        openFullScreen(burst: burst)
                    } label: {
                        Label("Full screen", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .disabled(current == nil)
                    Toggle(isOn: $headLock) {
                        Label("Lock zoom on the eye / head", systemImage: "scope")
                    }
                    Toggle(isOn: $showPeaking) {
                        Label("Focus peaking", systemImage: "camera.metering.matrix")
                    }
                    Toggle(isOn: $showWhy) {
                        Label("Show why", systemImage: "text.bubble")
                    }
                    Button {
                        showKeys = true
                    } label: {
                        Label("Keyboard shortcuts", systemImage: "keyboard")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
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

    /// Hardware keyboard (iPad), mapped by `CullKeyMap`. Letter keys, Space, Return and ⌘ combinations
    /// are titled keyboard shortcuts (listed when ⌘ is held); the plain arrow keys go through the focused
    /// review (`onKeyPress`) so the burst list or the tab bar never sees them: ← / → stay inside the burst.
    private func shortcuts(burst: CullBurstState) -> some View {
        let bindings: [(KeyEquivalent, EventModifiers, CullKey, CullKeyModifiers)] = [
            ("k", [], .character("k"), []), ("p", [], .character("p"), []),
            ("x", [], .character("x"), []), ("x", .shift, .character("x"), .shift),
            ("u", [], .character("u"), []),
            (.space, [], .space, []), (.return, [], .returnKey, []),
            ("c", [], .character("c"), []), ("f", [], .character("f"), []), ("h", [], .character("h"), []),
            (".", [], .character("."), []),
            ("z", .command, .character("z"), .command), ("z", [.command, .shift], .character("z"), [.command, .shift]),
            (.leftArrow, .command, .left, .command), (.rightArrow, .command, .right, .command)
        ]
        return ZStack {
            ForEach(Array(bindings.enumerated()), id: \.offset) { _, binding in
                if let action = CullKeyMap.action(for: binding.2, modifiers: binding.3) {
                    Button(action.title) { perform(action, burst: burst) }
                        .keyboardShortcut(binding.0, modifiers: binding.1)
                }
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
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
        guard let action = CullKeyMap.action(for: key, modifiers: modifiers) else { return .ignored }
        perform(action, burst: burst)
        return .handled
    }

    private func perform(_ action: CullKeyAction, burst: CullBurstState) {
        switch action {
        case .keep: if let current { decide(.keep, id: current, burst: burst, advance: true) }
        case .reject: if let current { decide(.reject, id: current, burst: burst, advance: true) }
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
        case .undo: model.undo()
        case .redo: model.redo()
        case .rejectBurst: if burst.count > 1 { model.rejectWholeBurst(burst) }
        case .favorite:
            if let current {
                let on = !model.isFavorite(current)
                model.toggleFavorite(current)
                CullHeartFeedback.tapped(on: on)
            }
        }
        keyFocus = true
    }

    // MARK: Behaviour

    /// A new burst: start at its best frame, at fit size.
    private func resetIfNeeded(_ burst: CullBurstState) {
        guard loadedBurst != burst.id else { return }
        let sameBurstRegrouped = loadedBurst.map { burst.frameIDs.contains($0) } ?? false
        loadedBurst = burst.id
        sync.headLock = headLock
        if sameBurstRegrouped, let current, burst.frameIDs.contains(current) {
            compareIDs = compareIDs.filter { burst.frameIDs.contains($0) }
            return
        }
        current = burst.bestID
        compareIDs = defaultCompare(for: burst.bestID, burst: burst).map { [$0] } ?? []
        if burst.count < 2 { compareMode = false }
        model.zoom = CullZoomState(revision: model.zoom.revision + 1)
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
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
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

    private func step(_ offset: Int, burst: CullBurstState) {
        guard let current, let index = burst.frameIDs.firstIndex(of: current) else {
            self.current = burst.frameIDs.first
            return
        }
        if let target = CullKeyMap.step(from: index, by: offset, count: burst.frameIDs.count) {
            self.current = burst.frameIDs[target]
        } else {
            // At the first / last frame: stay in this burst.
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }
    }

    private func handleSwipe(_ swipe: ZoomSwipe, burst: CullBurstState) {
        switch swipe {
        case .left: step(1, burst: burst)
        case .right: step(-1, burst: burst)
        case .up: if let current { decide(.keep, id: current, burst: burst, advance: true) }
        case .down: if let current { decide(.reject, id: current, burst: burst, advance: true) }
        }
    }

    /// Records a decision; with `advance`, moves to the next undecided frame, and to the next burst that
    /// needs review once this burst is fully decided.
    @ViewBuilder
    private var toastView: some View {
        if let toast {
            HStack {
                Text(toast.text).font(.subheadline).lineLimit(1)
                Spacer()
                Button("Undo") {
                    model.undo()
                    self.toast = nil
                }
                .font(.subheadline.bold())
                .frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal, 14)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
            .padding(10)
            .motionAwareTransition()
        }
    }

    private func showToast(_ text: String) {
        let next = DecisionToast(text: text)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { toast = next }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if toast == next { withAnimation(reduceMotion ? nil : .default) { toast = nil } }
        }
    }

    private func decide(_ decision: CullDecision, id: CullContentID, burst: CullBurstState, advance: Bool) {
        let hadUndecided = burst.frameIDs.contains { model.decision($0) == .undecided }
        model.setDecision(decision, for: id)
        CullHaptics.decided(decision)
        if decision != .undecided {
            showToast("\(decision == .keep ? "Kept" : "Rejected") \(model.item(id)?.name ?? "")")
        }
        guard advance else { return }
        let undecided = burst.frameIDs.filter { model.decision($0) == .undecided }
        if undecided.isEmpty {
            if hadUndecided {
                CullHaptics.burstDone()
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
        if let next = model.nextBurstNeedingReview(after: burstID) ?? model.adjacentBurst(to: burstID, offset: 1) {
            model.selectedBurstID = next
        }
    }

    // MARK: Loading

    private func loadPanes() async {
        let ids = paneIDs
        guard let source = model.source else { return }
        var loaded: [CullContentID: CullDisplayImage] = [:]
        for id in ids {
            if let cached = images[id] ?? model.images.cachedDisplay(id) {
                loaded[id] = cached
            }
        }
        images = loaded
        for id in ids where loaded[id] == nil {
            guard let item = model.item(id) else { continue }
            if let image = await model.images.display(for: item, source: source) {
                if Task.isCancelled { return }
                loaded[id] = image
                images[id] = image
            } else if let reason = model.images.failure(id) {
                imageFailures[id] = reason
            }
        }
        if showPeaking {
            var overlays: [CullContentID: UIImage] = [:]
            for id in ids {
                guard let display = loaded[id] else { continue }
                if let overlay = await model.images.peaking(for: id, display: display) {
                    if Task.isCancelled { return }
                    overlays[id] = overlay
                    peaks = overlays
                }
            }
            peaks = overlays
        }
        // Prefetch the next frame.
        if let current, let burst, let index = burst.frameIDs.firstIndex(of: current), index + 1 < burst.frameIDs.count,
           let next = model.item(burst.frameIDs[index + 1]) {
            _ = await model.images.display(for: next, source: source)
        }
    }
}

/// The measured values behind a suggestion, so the user can judge and tune.
struct CullFrameDetailsView: View {
    let model: CullSessionModel
    let id: CullContentID
    let rank: FrameRank?

    var body: some View {
        NavigationStack {
            List {
                if let item = model.item(id) {
                    Section("Shot") {
                        row("Name", item.name)
                        if !item.files.isEmpty {
                            row("Files", item.fileNames.joined(separator: ", "))
                        }
                        if let date = item.captureDate {
                            row("Captured", date.formatted(.dateTime.year().month().day().hour().minute().second().secondFraction(.fractional(2))))
                        }
                        row("Format", item.format.detail)
                        row("Camera", item.cameraName ?? item.cameraKey)
                        row("Decision", model.decision(id).rawValue)
                    }
                    if let file = item.files.first {
                        ProvenanceFileSection(url: file.url)
                    }
                }
                if let burst = model.burst(id) {
                    CullSubjectKindSection(model: model, burst: burst, frameKind: model.analyses[id]?.kind)
                }
                if let rank {
                    Section("Suggestion") {
                        row("Suggestion", rank.suggestion.label)
                        row("Score in burst", String(format: "%.3f", rank.score))
                        row("Sharpness vs best", "\(Int((rank.relativeSharpness * 100).rounded()))%")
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
                        if let eye = model.analyses[id]?.eye {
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
                        Text("Eye")
                    } footer: {
                        Text("Vision recognises eyes only for people (face landmarks) and cats and dogs (body pose). For birds and other animals the app looks for a dark, round spot with a catchlight; anything unclear is \"uncertain\" and does not change the ranking.")
                    }
                    }
                }
                if let a = model.analyses[id] {
                    Section("Focus measures") {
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
                    Section("Subject and exposure") {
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
                        row("Analysed at", "\(a.workingLongEdge) px" + (a.lowConfidence ? " (small preview)" : ""))
                    }
                    if let scene = a.scene {
                        Section("Whole frame") {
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
                    Section("Not analysed") { Text(failure) }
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
                              value: frameKind.labels.prefix(3).map { "\($0.identifier.replacingOccurrences(of: "_", with: " ")) \(Int(($0.confidence * 100).rounded()))%" }.joined(separator: ", "))
            }
        } header: {
            Text("Subject")
        } footer: {
            Text("Decides the words and the measures used for this group: eyes and heads only for people and animals; the sharpest area and background blur for plants; horizon, sky and corners for landscapes; straight lines for buildings. Changing it re-ranks the group.")
        }
    }

    private func lookLabel(override: SubjectKind?) -> String {
        if let override { return "\(override.label) (your choice)" }
        guard let kind = burst.kind else { return "not analysed yet" }
        if kind.kind == .unknown { return "not sure" }
        let noun = kind.kind == .plant && kind.noun == "flower" ? "flower / macro" : kind.kind.label
        return "\(noun) (\(Int((kind.confidence * 100).rounded()))%, \(kind.source.label))"
    }
}
