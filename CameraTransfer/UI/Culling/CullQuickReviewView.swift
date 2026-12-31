import SwiftUI
import UIKit

/// One-handed burst review for iPhone (also used on iPad in the import flow): the photo fills the
/// screen, keep / reject are big buttons in the thumb zone, swipe up = keep, swipe down = reject,
/// left / right = next / previous frame, tap = Focus Check, 100% where focus matters (tap again to fit), double-tap =
/// 100% where tapped. Every decision gives a haptic and an Undo. Works from the narrowest iPhone in
/// portrait upwards; sizes follow the available width, not the device.
struct CullQuickReviewView: View {
    let model: CullSessionModel
    var onClose: (() -> Void)?
    /// Shown when every burst is reviewed (for example "Import 34 keepers").
    var finishTitle: String?
    var finishAction: (() -> Void)?

    @State private var current: CullContentID?
    /// The full-size photo loaded, with the frame it belongs to. It is shown only for that frame: switching
    /// burst never shows the previous burst's photo, even for the moment before the next load starts.
    @State private var loadedImage: (id: CullContentID, image: CullDisplayImage)?
    private var image: CullDisplayImage? {
        CullViewerRules.imageForShownFrame(loadedFor: loadedImage?.id, shown: shownID) ? loadedImage?.image : nil
    }
    @State private var imageFailure: String?
    /// A Keep / Reject / Favorite button asks the photo to play the same animation as a swipe.
    @State private var swipeRequest: CullSwipeRequest?
    /// Bumped when the neighbours' images are decoded (the image cache is not observable).
    @State private var neighboursReady = 0
    @State private var showList = false
    @State private var loadedBurst: CullContentID?
    /// The frame the burst opened on, and whether you have moved off it since (scrolled, tapped, swiped,
    /// decided): until you have, the review moves to the best pick once analysis finds it.
    @State private var openedOn: CullContentID?
    @State private var movedInBurst = false
    /// Went past the last burst: the end screen stays until you choose a burst (regrouping does not move you).
    @State private var reachedEnd = false
    @FocusState private var keyFocus: Bool
    @State private var captionExpanded = false
    @State private var fullScreenStart: CullFullScreenPanes?
    /// "100% on the eye" for a moment after a tap (Focus Check).
    @State private var focusNote: String?
    @AppStorage(SettingsKey.cullShowWhy) private var showWhy = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The filmstrip moving under a finger: its tick, and the full photo waits until it slows.
    @State private var scrubber = BurstScrubber()
    @State private var editing: CullEditRequest?
    @State private var nearby: NearbyPhotosTarget?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isCompactHeight) private var compactHeight

    private var burstID: CullContentID? { model.selectedBurstID }
    private var burst: CullBurstState? { burstID.flatMap { model.burst($0) } }
    /// The frame on screen. Keep, Reject, Favorite and the heart all use this one, never another frame.
    private var shownID: CullContentID? {
        burst.map { CullViewerRules.shownFrame(current: current, frames: $0.frameIDs, best: $0.bestID) }
    }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 400
            if let burst, CompactHeightLayout.usesSideRail(compactHeight: compactHeight, width: geometry.size.width,
                                                           height: geometry.size.height) {
                // Phone landscape: the photo takes the full height; the status, reason, frames and decisions
                // sit in the rail beside it.
                let railWidth = CGFloat(CompactHeightLayout.railWidth(containerWidth: Double(geometry.size.width),
                                                                      sizeIndex: typeSize.layoutIndex))
                SideRailLayout(width: geometry.size.width) {
                    imageArea(burst: burst)
                        .id(burst.id)
                        .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                                          removal: .move(edge: .leading).combined(with: .opacity)))
                        .clipped()
                        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.35, bounce: 0.1), value: burst.id)
                } rail: {
                    VStack(spacing: 0) {
                        statusLine(compact: true)
                        whyCaption
                        filmstrip(burst: burst, size: 44)
                        controls(burst: burst, width: railWidth)
                    }
                }
            } else {
            VStack(spacing: 0) {
                statusLine(compact: compact)
                if let burst {
                    imageArea(burst: burst)
                        .id(burst.id)
                        // A new burst comes in with a larger, distinct move (a cross-fade with Reduce Motion).
                        .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                                          removal: .move(edge: .leading).combined(with: .opacity)))
                        .frame(minHeight: geometry.size.height * ControlLayout.minimumImageShare(sizeIndex: typeSize.layoutIndex))
                        .clipped()
                        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.35, bounce: 0.1), value: burst.id)
                    whyCaption
                    filmstrip(burst: burst, size: compact ? 44 : 56)
                    controls(burst: burst, width: geometry.size.width)
                } else {
                    finishedView
                }
            }
            }
        }
        .cullWorkspace()
        .focusable()
        .focusEffectDisabled()
        .focused($keyFocus)
        .onKeyPress(phases: .down) { press in handleKey(press) }
        .shortcutScreen([.quickReview])
        .dsInlineTitle(burst.map(title) ?? "Review")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .onAppear {
            pickStartBurst()
            keyFocus = true
        }
        .onChange(of: model.selectedBurstID) { _, id in
            if id != nil { reachedEnd = false }
            swipeRequest = nil
            resetForBurst()
        }
        .onChange(of: model.bursts.count) { _, _ in
            // Analysis regrouped: choose again only if the burst shown has gone (or none was chosen yet),
            // never out of the "Every burst is reviewed" screen.
            if CullViewerRules.needsStartBurst(selected: model.selectedBurstID, selectedExists: burst != nil,
                                               reachedEnd: reachedEnd) {
                pickStartBurst()
            }
        }
        .task(id: shownID) { await loadImage() }
        .onChange(of: current) { _, id in
            if id != openedOn { movedInBurst = true }
            // Saved when the app leaves the screen, so a relaunch after iOS ended the app opens on this photo.
            model.rememberOpenFrame(CullViewerRules.frameToRemember(current: id, openedOn: openedOn, userMoved: movedInBurst))
        }
        .onChange(of: burst?.bestID) { _, _ in moveToPickIfUntouched() }
        // The burst kept its id but lost the frame on screen (Start a new burst here, a split): set up again.
        .onChange(of: burst?.frameIDs) { _, _ in resetForBurst() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            // The frames beside the one on screen go; the photo on screen stays.
            model.images.releaseNeighbours()
            neighboursReady += 1
        }
        // Leaving the app: the same, and the neighbours come back only when the app is in front again.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            model.images.releaseNeighbours()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            neighboursReady += 1
        }
        .fullScreenCover(isPresented: Binding(get: { fullScreenStart != nil }, set: { if !$0 { fullScreenStart = nil } })) {
            if let start = fullScreenStart, let burstID {
                CullFullScreenViewer(model: model, burstID: burstID, start: start) { panes in
                    current = panes.ids[0]
                    CullFullScreenPresentation.perform(reduceMotion: reduceMotion) { fullScreenStart = nil }
                    keyFocus = true
                }
            }
        }
        .cullPhotoEditor($editing)
        .cullNearbyPhotos($nearby)
        .sheet(isPresented: $showList) {
            NavigationStack {
                CullCompactBurstList(model: model) { id in
                    model.selectedBurstID = id
                    showList = false
                }
                .navigationTitle("Bursts")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { CloseButton { showList = false } }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func title(_ burst: CullBurstState) -> String {
        burst.label
    }

    // MARK: Status

    /// "Burst 12 of 80 · 34 kept · 3 of 9"
    private func statusLine(compact: Bool) -> some View {
        let list = model.visibleBursts
        let index = burstID.flatMap { id in list.firstIndex { $0.id == id } }
        let totals = model.visibleTotals
        let frameIndex = shownID.flatMap { id in burst?.frameIDs.firstIndex(of: id) }
        let position = index.map { "\($0 + 1) / \(list.count)" } ?? "\(list.count)"
        let frame = frameIndex.map { "\($0 + 1) / \(burst?.count ?? 0)" }
        // The full line when it fits; a short, timecode-like line ("12 / 80 · 34 kept") when it doesn't.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Text(index.map { "Burst \($0 + 1) of \(list.count)" } ?? CountText.of(list.count, "burst")).fontWeight(.semibold)
                Text("\u{00B7}")
                Text("\(totals.keep) kept").foregroundStyle(.secondary)
                Text("\u{00B7}")
                Text("\(totals.reject) rejected").foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if let frame { Text("Frame \(frame)").foregroundStyle(.secondary) }
                analysingIndicator
            }
            // "Frame" stays on the frame count and a dot separates the kept total, so "Burst 1 / 6 6 kept 1 / 5"
            // no longer reads as 6 kept in a burst of 5.
            HStack(spacing: 8) {
                Text("Burst \(position)").fontWeight(.semibold)
                Text("\u{00B7}")
                Text("\(totals.keep) kept").foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if let frame { Text("Frame \(frame)").foregroundStyle(.secondary) }
                analysingIndicator
            }
            HStack(spacing: 8) {
                Text("Burst \(position)").fontWeight(.semibold)
                Text("\u{00B7}")
                Text("\(totals.keep) kept").foregroundStyle(.secondary)
                Spacer(minLength: 4)
                analysingIndicator
            }
            HStack(spacing: 8) {
                Text(position).fontWeight(.semibold)
                Spacer(minLength: 4)
                analysingIndicator
            }
        }
        .font(.footnote)
        .monospaced()
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var analysingIndicator: some View {
        if model.phase == .analysing {
            ProgressView().controlSize(.small)
                .accessibilityLabel(CullProgressWording.headline(checkingSaved: model.checkingSavedAnalysis, done: model.progressDone, total: model.progressTotal))
        }
    }

    // MARK: Image

    private func imageArea(burst: CullBurstState) -> some View {
        let id = CullViewerRules.shownFrame(current: current, frames: burst.frameIDs, best: burst.bestID)
        let anchor = model.anchor(for: id)
        let zoom = model.zoom
        let rank = burst.ranks[id]
        let index = neighboursReady >= 0 ? burst.frameIDs.firstIndex(of: id) : nil
        let previousID = index.flatMap { $0 > 0 ? burst.frameIDs[$0 - 1] : nil }
        let nextID = index.flatMap { $0 + 1 < burst.frameIDs.count ? burst.frameIDs[$0 + 1] : nil }
        // Keep / Reject moves to the next undecided frame (`decide`): that frame flies in, not simply the next
        // one. Before, a decided next frame flew in and stayed on screen, labelled as the frame moved to.
        let afterID = CullViewerRules.frameAfterDecision(on: id, frames: burst.frameIDs) { model.decision($0) == .undecided } ?? nextID
        return ZStack(alignment: .top) {
            ZoomableImageView(image: image?.image,
                              scale: zoom.scale,
                              centre: zoom.centre,
                              revision: zoom.revision,
                              anchor: anchor,
                              onSwipe: { handleSwipe($0, id: id, burst: burst) },
                              onDoubleTap: { point in zoomTo(point) },
                              onSingleTap: { _ in toggleSubjectZoom(id) },
                              onUserZoom: { scale, centre in
                                  model.zoom.scale = scale
                                  model.zoom.centre = centre
                              },
                              previousImage: previousID.flatMap { model.images.slideImage($0) },
                              nextImage: nextID.flatMap { model.images.slideImage($0) },
                              neighboursAreReduced: true,
                              placeholder: image == nil ? model.images.slideImage(id) : nil,
                              canGoPrevious: previousID != nil,
                              canGoNext: nextID != nil,
                              imageAfterDecision: afterID.flatMap { model.images.slideImage($0) },
                              usesImageAfterDecision: true,
                              request: swipeRequest,
                              frameKey: id.rawValue)
                .accessibilityLabel(frameAccessibilityLabel(id))
                .accessibilityHint("Actions available: Keep, Reject, Favorite, next and previous frame.")
                .accessibilityAction(named: "Keep") { decideCurrent(.keep, burst: burst) }
                .accessibilityAction(named: "Reject") { decideCurrent(.reject, burst: burst) }
                .accessibilityAction(named: model.isFavorite(id) ? "Remove Favorite" : "Favorite") { toggleFavorite(id) }
                .accessibilityAction(named: "Next frame") { step(1, burst: burst) }
                .accessibilityAction(named: "Previous frame") { step(-1, burst: burst) }
                .accessibilityAction(named: "Undo") { undo() }
            if image == nil {
                if let imageFailure {
                    CullImageUnavailable(reason: imageFailure)
                } else if model.images.cachedReduced(id) == nil {
                    ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            HStack(alignment: .top, spacing: 6) {
                let mark = model.mark(id)
                if mark.isUserDecision, let symbol = mark.symbol {
                    Label(mark.label, systemImage: symbol)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(CullStyle.tint(mark).opacity(0.85), in: Capsule())
                        .foregroundStyle(.white)
                    // Your keep that is also the app's pick: the pick's mark too.
                    if let pick = model.pickAlsoShown(id), let symbol = pick.symbol {
                        Label(pick.label, systemImage: symbol)
                            .labelStyle(.iconOnly)
                            .font(.caption.weight(.semibold))
                            .padding(4)
                            .overPhotoBackground(Capsule())
                            .foregroundStyle(CullStyle.tint(pick))
                    }
                } else if let rank {
                    Label(rank.suggestionLabel, systemImage: CullStyle.symbol(rank.suggestion))
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .overPhotoBackground(Capsule())
                        .foregroundStyle(.white)
                }
                if let format = model.item(id)?.format {
                    CullFormatBadge(format: format, full: true)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            // Clear of the buttons at the top right: a long label is shortened rather than hidden under them.
            .padding(.trailing, CullViewerRules.editButtonsReserve(canEdit: model.editSource(for: id) != nil,
                                                                    hasNearby: model.item(id)?.assetIdentifier != nil))
            .allowsHitTesting(false)
            // Nearby, Crop and Edit at the top right, as in Burst Review, Full Screen and the Best Photos
            // viewer: clear of the Undo message at the bottom.
            CullEditButtons(source: model.editSource(for: id), nearby: model.item(id)?.assetIdentifier,
                            showNearby: { nearby = $0 }) { editing = $0 }
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            if let note = image?.note {
                CullImageNoteLabel(note: note)
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            // Cull is immersive (and a full-screen cover hides the tab's slot): the Undo message shows here.
            VStack {
                Spacer()
                UndoBanner(center: UndoCenter.shared, commandZ: false)
                    .padding(.bottom, 10)
            }
        }
        .overlay(CullDecisionBorder(decision: model.decision(id)))
        .overlay {
            if let focusNote {
                Text(focusNote)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .overPhotoBackground(Capsule())
                    .foregroundStyle(.white)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .clipped()
        .frame(maxHeight: .infinity)
    }

    /// The burst's frames in a strip that works like the scrubber in Photos (`PhotoStrip`): drag it and the
    /// frame under the centre shows at once (its small copy; the full photo once the strip slows).
    private func filmstrip(burst: CullBurstState, size: CGFloat) -> some View {
        let frames = burst.frameIDs
        return PhotoStrip(ids: frames, current: shownID, metrics: PhotoStripMetrics(height: size), animated: !reduceMotion,
                          onScrollSelect: { id in
                              guard id != shownID else { return }
                              current = id
                              scrubber.ticked(at: frames.firstIndex(of: id) ?? 0, frames: frames,
                                              marks: BurstScrubMarks(model: model, burst: burst))
                          },
                          onScrollingChanged: { scrubber.stripScrolling($0) },
                          accessibilityLabel: "Frames",
                          accessibilityValue: { id in
                              let label = CullDecision.frameLabel(decision: model.decision(id), favorite: model.isFavorite(id), suggestion: nil,
                                                                  eye: nil, name: model.item(id)?.name, format: nil)
                              guard let index = frames.firstIndex(of: id) else { return label }
                              return "Frame \(index + 1) of \(frames.count), \(label)"
                          },
                          onSelect: { id in current = id }) { id, cell in
            let decision = model.decision(id)
            CullThumbnail(model: model, id: id, size: size, width: cell.width)
                .overlay(alignment: cell.isNarrow ? .top : .topTrailing) {
                    let mark = CullFrameMark.of(suggestion: burst.ranks[id]?.suggestion, decision: decision)
                    if let symbol = mark.symbol {
                        Image(systemName: symbol).font(.system(size: cell.isNarrow ? 9 : 11, weight: .bold))
                            .foregroundStyle(CullStyle.tint(mark))
                            .padding(2)
                            .background(.black.opacity(0.5), in: Circle())
                            .padding(1)
                    }
                }
                .overlay(Rectangle().strokeBorder(CullStyle.color(decision), lineWidth: 2))
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                .opacity(decision == .reject ? 0.5 : 1)
                .burstScrubRing(scrubber.ring, id: id, cornerRadius: 3)
                .onTapGesture { current = id }
                .cullQuickLook(model: model, id: id) {
                    CullFavoriteMenuButton(model: model, id: id)
                    Button("Keep") { mark(.keep, id: id) }
                    Button("Reject") { mark(.reject, id: id) }
                    Button("Clear Mark") { mark(.undecided, id: id) }
                }
        }
        .padding(.vertical, 4)
        .background(CullWorkspace.panel)
        .overlay(alignment: .top) { CullWorkspace.hairline.frame(height: 0.5) }
    }

    /// The reason for this frame, under the photo (never over it): one line, tap to read all of it.
    @ViewBuilder
    private var whyCaption: some View {
        if showWhy, let id = shownID, let caption = model.caption(for: id) {
            Button {
                captionExpanded.toggle()
            } label: {
                Text(caption)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(captionExpanded ? nil : 1)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                    .padding(.horizontal, 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Why: \(caption)")
            .accessibilityHint(captionExpanded ? "Shows one line." : "Shows the whole reason.")
        }
    }

    // MARK: Thumb zone

    /// Keep, Reject, Undo and Favorite stay large in the thumb zone at every text size; the burst
    /// actions adapt (labelled, icons only, or one "Burst Actions" menu) instead of squeezing.
    private func controls(burst: CullBurstState, width: CGFloat) -> some View {
        VStack(spacing: 8) {
            // Stars for the photo on screen (keys 1 to 5, 0 clears).
            if let id = shownID {
                CullStarRatingView(stars: model.rating(id)) { stars in rate(stars, id: id) }
            }
            DecisionRow(width: width - 24,
                        canUndo: model.canUndo,
                        isFavorite: shownID.map { model.isFavorite($0) } ?? false,
                        decision: shownID.map { model.decision($0) } ?? .undecided,
                        onUndo: { undo() },
                        onReject: { requestDecision(.reject, burst: burst) },
                        onKeep: { requestDecision(.keep, burst: burst) },
                        onFavorite: { if let id = shownID { toggleFavorite(id) } })
            KeepBestButtons(model: model, burst: burst) { keepBestDone($0) }
            AdaptiveActionRow(actions: (model.showsAcceptSuggestions(burst) ? [
                RowAction(id: "accept", title: model.acceptSuggestionsTitle(burst),
                          symbol: "wand.and.stars", isDisabled: !burst.isReady || !model.hasSuggestionsToAccept(burst),
                          accessibilityLabel: "Accept suggestions for this burst") {
                    model.acceptSuggestions(burst)
                    CullHaptics.burstDone()
                    showToast("Suggestions accepted for this burst")
                    goToNextBurst()
                }
            ] : []) + [
                // Accept is left out when a keep button above does exactly the same.
                RowAction(id: "rejectBurst", title: "Reject Burst", symbol: "xmark.square", isDestructive: true,
                          isDisabled: !model.canRejectWholeBurst(burst),
                          accessibilityLabel: "Reject the whole burst") {
                    model.rejectWholeBurst(burst)
                    CullHaptics.decided(.reject)
                    showToast("Rejected this burst")
                    goToNextBurst()
                },
                RowAction(id: "next", title: "Next Burst", symbol: "forward.end") { goToNextBurst() }
            ], width: width - 24, menuTitle: "Burst Actions", menuSymbol: "rectangle.stack", allowsIconsOnly: false)
            .font(.subheadline)
            if !burst.isReady {
                Text("Still analyzing this burst. Suggestions may change.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private var finishedView: some View {
        VStack(spacing: 16) {
            Spacer()
            if model.visibleBursts.isEmpty {
                if model.isRunning {
                    ProgressView()
                    Text("Bursts appear here as soon as they are analyzed.").foregroundStyle(.secondary)
                } else {
                    Text("No bursts to review.").foregroundStyle(.secondary)
                }
            } else {
                // Counts every photo of the chosen cameras, including single photos the review hides, so
                // this never says "0 not reviewed" while photos without a decision exist.
                let plan = model.importPlan()
                Image(systemName: plan.notReviewed.isEmpty ? "checkmark.circle.fill" : "circle.dashed")
                    .font(.largeTitle)
                    .imageScale(.large)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(plan.notReviewed.isEmpty ? "Every burst is reviewed" : "End of the bursts")
                    .font(.title3.weight(.semibold))
                Text("\(plan.kept.count) kept \u{00B7} \(plan.rejected.count) rejected \u{00B7} \(plan.notReviewed.count) not reviewed")
                    .font(.headline)
                    .monospaced()
                if !plan.hiddenSingles.isEmpty {
                    Text("\(plan.hiddenSingles.count) single \(plan.hiddenSingles.count == 1 ? "photo isn't" : "photos aren't") shown in the review and \(plan.hiddenSingles.count == 1 ? "has" : "have") no decision.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Button("Review Again from the Start") {
                    model.selectedBurstID = model.visibleBursts.first?.id
                }
                .frame(minHeight: 44)
            }
            if let finishTitle, let finishAction {
                Button(action: finishAction) {
                    Text(finishTitle).font(.headline).frame(maxWidth: .infinity, minHeight: 54)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color.dsOnAccent)
                .padding(.horizontal)
            }
            Spacer()
        }
        .multilineTextAlignment(.center)
        .padding()
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let onClose {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", action: onClose)
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                if let id = shownID {
                    CullFullScreenPresentation.perform(reduceMotion: reduceMotion) { fullScreenStart = CullFullScreenPanes(single: id) }
                }
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }
            .accessibilityLabel("Full screen")
            .disabled(burst == nil)
            CullCameraMenu(model: model)
            Button {
                showList = true
            } label: {
                Image(systemName: "list.bullet")
            }
            .accessibilityLabel("All bursts")
        }
    }

    // MARK: Behaviour

    /// Hardware keyboard, mapped by `CullKeyMap` (same keys as the full review).
    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let key: CullKey
        switch press.key {
        case .leftArrow: key = .left
        case .rightArrow: key = .right
        case .upArrow: key = .up
        case .downArrow: key = .down
        case .space: key = .space
        case .return: key = .returnKey
        case .delete, .deleteForward: key = .delete
        default:
            guard let character = press.characters.first else { return .ignored }
            key = .character(character)
        }
        var modifiers: CullKeyModifiers = []
        if press.modifiers.contains(.command) { modifiers.insert(.command) }
        if press.modifiers.contains(.shift) { modifiers.insert(.shift) }
        guard let action = CullKeyMap.action(for: key, modifiers: modifiers), let burst else { return .ignored }
        switch action {
        case .keep: decideCurrent(.keep, burst: burst)
        case .reject: decideCurrent(.reject, burst: burst)
        case .clear: if let shownID { model.setDecision(.undecided, for: shownID) }
        case .previousFrame: step(-1, burst: burst)
        case .nextFrame: step(1, burst: burst)
        case .previousBurst: if let id = model.adjacentBurst(to: burst.id, offset: -1) { model.selectedBurstID = id }
        case .nextBurst: if let id = model.adjacentBurst(to: burst.id, offset: 1) { model.selectedBurstID = id }
        case .nextUndecidedBurst: goToNextBurst()
        case .toggleZoom: if let shownID { toggleSubjectZoom(shownID) }
        case .undo: undo()
        case .redo: model.redo()
        case .rejectBurst:
            guard model.canRejectWholeBurst(burst) else { break }
            model.rejectWholeBurst(burst)
            CullHaptics.decided(.reject)
            showToast("Rejected this burst")
            goToNextBurst()
        case .favorite:
            if let id = shownID {
                let on = !model.isFavorite(id)
                model.toggleFavorite(id)
                CullHeartFeedback.tapped(on: on)
                showToast(on ? "Favorite: \(model.item(id)?.name ?? "")" : "Removed Favorite")
            }
        case .keepChoice1, .keepChoice2, .keepChoice3:
            let position = action == .keepChoice1 ? 0 : (action == .keepChoice2 ? 1 : 2)
            if let message = model.applyKeepChoice(at: position, in: burst) { keepBestDone(message) }
        case .rate0, .rate1, .rate2, .rate3, .rate4, .rate5:
            if let id = shownID, let stars = CullStarRating.stars(for: action) { rate(stars, id: id) }
        case .compare, .peaking, .headLock, .singlePhoto, .edit, .crop, .nearby, .details, .clipping, .fullScreen,
             .addToAlbum, .acceptSuggestions, .rejectRest, .mergePrevious, .mergeNext, .split:
            // Burst Review's own tools (Quick Review has none of them).
            return .ignored
        }
        return .handled
    }

    /// After Keep Best 1 or 2 changed the burst: its Undo message, the burst-done haptic, the next burst.
    private func keepBestDone(_ message: String) {
        CullHaptics.burstDone()
        showToast(message)
        goToNextBurst()
    }

    private func pickStartBurst() {
        if let id = model.selectedBurstID, model.burst(id) != nil {
            resetForBurst()
            return
        }
        model.selectedBurstID = model.nextBurstNeedingReview(after: nil) ?? model.visibleBursts.first?.id
        resetForBurst()
    }

    private func resetForBurst() {
        guard let burst else {
            current = nil
            return
        }
        // Already set up for this burst, with a frame of it chosen. (A burst shown again after the end
        // screen, or a chosen frame that left it, is set up again.)
        guard loadedBurst != burst.id || !(current.map { burst.frameIDs.contains($0) } ?? false) else { return }
        let sameBurstRegrouped = loadedBurst.map { burst.frameIDs.contains($0) } ?? false
        loadedBurst = burst.id
        if sameBurstRegrouped, let current, burst.frameIDs.contains(current) { return }
        // The burst being restored after iOS ended the app opens on the frame that was on screen then (as in
        // Burst Review); any other opening is on the best pick (your first kept frame when you have kept any).
        let restored = model.takeRestoredFrame(in: burst)
        let start = restored ?? CullViewerRules.openingFrame(frames: burst.frameIDs, best: burst.bestID,
                                                             firstKept: burst.frameIDs.first { model.decision($0) == .keep })
        // Set before `current`, so moving to the opening frame does not count as you moving.
        openedOn = start
        movedInBurst = restored != nil
        current = start
        model.zoom = CullZoomState(revision: model.zoom.revision + 1)
    }

    /// Analysis found the best pick after the burst opened: show it, unless you have moved in this burst.
    private func moveToPickIfUntouched() {
        guard let burst, loadedBurst == burst.id,
              let target = CullViewerRules.frameWhenPickKnown(openedOn: openedOn, current: current, userMoved: movedInBurst,
                                                              frames: burst.frameIDs, best: burst.bestID,
                                                              firstKept: burst.frameIDs.first { model.decision($0) == .keep }) else { return }
        openedOn = target
        current = target
    }

    /// Keep / Reject buttons: the photo plays the swipe's fly-off, which then decides (as a swipe does).
    private func requestDecision(_ decision: CullDecision, burst: CullBurstState) {
        guard image != nil else {
            decideCurrent(decision, burst: burst)
            return
        }
        guard CullViewerRules.acceptsDecisionPress(pending: swipeRequest, shown: shownID) else { return }
        swipeRequest = CullSwipeRequest(kind: decision == .keep ? .keep : .reject, frameID: shownID)
    }

    private func decideCurrent(_ decision: CullDecision, burst: CullBurstState) {
        guard let id = shownID else { return }
        decide(decision, id: id, burst: burst, movesOn: true)
    }

    /// Records the decision for `id`; with `movesOn` (it is still the frame on screen), moves to the next
    /// undecided frame, and to the next burst once this one is fully decided.
    private func decide(_ decision: CullDecision, id: CullContentID, burst: CullBurstState, movesOn: Bool) {
        let hadUndecided = burst.frameIDs.contains { model.decision($0) == .undecided }
        let changed = model.setDecision(decision, for: id)
        CullHaptics.decided(decision)
        // No message when the frame already had this mark: its Undo would undo an earlier change.
        if changed { showToast("\(decision == .keep ? "Kept" : "Rejected") \(model.item(id)?.name ?? "")") }
        guard movesOn else { return }
        let undecided = burst.frameIDs.filter { model.decision($0) == .undecided }
        if undecided.isEmpty {
            if hadUndecided {
                CullHaptics.burstDone()
                goToNextBurst()
            } else {
                step(1, burst: burst)
            }
            return
        }
        if let index = burst.frameIDs.firstIndex(of: id) {
            current = burst.frameIDs[(index + 1)...].first { model.decision($0) == .undecided } ?? undecided.first
        }
    }

    /// The filmstrip's menu: marks that frame only (it stays where it is), with a haptic and Undo.
    private func mark(_ decision: CullDecision, id: CullContentID) {
        guard model.decision(id) != decision else { return }
        model.setDecision(decision, for: id)
        CullHaptics.decided(decision)
        let verb = decision == .keep ? "Kept" : (decision == .reject ? "Rejected" : "Cleared mark on")
        showToast("\(verb) \(model.item(id)?.name ?? "")")
    }

    private func frameAccessibilityLabel(_ id: CullContentID) -> String {
        var parts = [model.item(id)?.name ?? "Photo"]
        switch model.decision(id) {
        case .keep: parts.append("Kept")
        case .reject: parts.append("Rejected")
        case .undecided:
            if let rank = burst?.ranks[id] { parts.append("Suggested: \(rank.suggestionLabel)") }
        }
        if model.isFavorite(id) { parts.append("Favorite") }
        return parts.joined(separator: ", ")
    }

    private func toggleFavorite(_ id: CullContentID) {
        let on = !model.isFavorite(id)
        model.toggleFavorite(id)
        CullHeartFeedback.tapped(on: on)
        if on { swipeRequest = CullSwipeRequest(kind: .favorite) }
        showToast(on ? "Favorite: \(model.item(id)?.name ?? "")" : "Removed Favorite")
    }

    private func undo() {
        guard model.canUndo else { return }
        model.undo()
        CullHaptics.undo()
    }

    private func rate(_ stars: Int, id: CullContentID) {
        guard let message = model.setRating(stars, for: id) else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        showToast(message)
    }

    private func showToast(_ text: String) {
        // The shell's Undo message, bound to exactly this change (see CullSessionModel.postUndo).
        model.postUndo(text)
    }

    private func goToNextBurst() {
        swipeRequest = nil
        model.finishBurstIfStarted(burstID)
        let next = model.nextBurstNeedingReview(after: burstID) ?? model.adjacentBurst(to: burstID, offset: 1)
        model.selectedBurstID = next
        if next == nil {
            reachedEnd = true
            current = nil
            // The burst shown next (say "Review Again from the Start" with one burst) is set up afresh.
            loadedBurst = nil
        }
    }

    private func step(_ offset: Int, burst: CullBurstState) {
        let shown = CullViewerRules.shownFrame(current: current, frames: burst.frameIDs, best: burst.bestID)
        guard let index = burst.frameIDs.firstIndex(of: shown) else { return }
        let target = index + offset
        if burst.frameIDs.indices.contains(target) {
            // No haptic for changing frame (as in Full Screen): stepping an 80-frame burst would buzz 80 times.
            self.current = burst.frameIDs[target]
        }
    }

    /// `id` is the frame that was on screen when the swipe ended (or the button's fly-off started). The
    /// decision is for that frame, in its own burst; the review moves on only if it is still on screen,
    /// so a quick Next Burst or filmstrip tap during the fly-off is not overridden.
    private func handleSwipe(_ swipe: ZoomSwipe, id: CullContentID, burst: CullBurstState) {
        // A button's fly-off request is used once. Left set, a pane created later (another burst)
        // would play it again and decide a frame nobody chose.
        swipeRequest = nil
        let onScreen = burst.id == burstID && CullViewerRules.movesOn(after: id, current: shownID)
        switch swipe {
        case .up: decide(.keep, id: id, burst: burst, movesOn: onScreen)
        case .down: decide(.reject, id: id, burst: burst, movesOn: onScreen)
        case .left: if onScreen { step(1, burst: burst) }
        case .right: if onScreen { step(-1, burst: burst) }
        }
    }

    /// Tap: 100% on the frame's eye / head or subject; tap again: back to fit.
    private func toggleSubjectZoom(_ id: CullContentID) {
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
            showFocusNote(check.phrase)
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

    private func zoomTo(_ point: CGPoint) {
        var zoom = model.zoom
        zoom.revision += 1
        if zoom.isZoomed {
            zoom.scale = nil
        } else {
            zoom.scale = 1
            zoom.centre = point
        }
        model.zoom = zoom
    }

    private func loadImage() async {
        guard let id = shownID, let item = model.item(id), let source = model.source else {
            loadedImage = nil
            return
        }
        imageFailure = nil
        // Scrubbing the filmstrip: the small copy shows at once; the full photo (and its neighbours) only
        // once the strip rests on a frame.
        if model.images.cachedDisplay(id) == nil, let delay = scrubber.fullImageDelay(playing: false), delay > 0 {
            loadedImage = nil
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            if Task.isCancelled { return }
        }
        async let neighbours: Void = loadNeighbours(of: id, source: source)
        if let cached = model.images.cachedDisplay(id) {
            loadedImage = (id, cached)
        } else {
            loadedImage = nil
            let loaded = await model.images.display(for: item, source: source)
            // Cancelled (the frame changed, the screen closed): the task for the next frame owns the screen
            // now, and a load cut short is not a failure. Writing here could put this frame's result, or
            // an error, over another frame.
            // A result for a frame no longer shown (another burst) is dropped, never shown over it.
            if Task.isCancelled || !CullViewerRules.imageForShownFrame(loadedFor: id, shown: shownID) { return }
            loadedImage = loaded.map { (id, $0) }
            if loaded == nil { imageFailure = model.images.failure(id) ?? "\(item.name) could not be loaded." }
        }
        await neighbours
    }

    /// Reduced copies of both neighbours, so a swipe slides in a photo that is already decoded (never a
    /// second full-size image). Runs alongside the photo's own load, not after it.
    private func loadNeighbours(of id: CullContentID, source: CullSource) async {
        guard let burst, let index = burst.frameIDs.firstIndex(of: id) else { return }
        var targets = [1, -1].filter { burst.frameIDs.indices.contains(index + $0) }.map { burst.frameIDs[index + $0] }
        // The frame a Keep or Reject moves to, so it can fly in already decoded.
        if let after = CullViewerRules.frameAfterDecision(on: id, frames: burst.frameIDs, isUndecided: { model.decision($0) == .undecided }),
           !targets.contains(after) {
            targets.append(after)
        }
        for target in targets {
            if let neighbour = model.item(target), model.images.cachedReduced(neighbour.id) == nil {
                _ = await model.images.reducedImage(for: neighbour, source: source)
                if Task.isCancelled { return }
                neighboursReady += 1
            }
        }
        neighboursReady += 1
    }
}

/// A compact list of bursts for the review's list sheet and the wide import layout.
struct CullCompactBurstList: View {
    let model: CullSessionModel
    let select: (CullContentID) -> Void

    var body: some View {
        List {
            if model.cameraCounts.count > 1 {
                CullCameraChips(model: model)
            }
            ForEach(model.visibleBursts) { burst in
                Button {
                    select(burst.id)
                } label: {
                    CullBurstRow(model: model, burst: burst)
                }
                .buttonStyle(.plain)
                .listRowBackground(burst.id == model.selectedBurstID ? Color.accentColor.opacity(0.15) : nil)
            }
        }
        .listStyle(.plain)
    }
}
