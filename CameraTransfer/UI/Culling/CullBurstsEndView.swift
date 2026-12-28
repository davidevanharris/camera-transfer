import SwiftUI

extension CullSessionModel {
    /// The counts of the "All bursts reviewed" screen (`CullBurstsEnd`).
    var burstsEndSummary: CullBurstsEnd.Summary {
        let list = visibleBursts
        let totals = self.totals
        return CullBurstsEnd.Summary(bursts: list.count,
                                     notReviewed: list.filter { needsReview($0) }.count,
                                     kept: totals.keep,
                                     setAside: totals.reject)
    }

    /// The latest undoable change (the end screen closes when an undo takes it away).
    var burstsEndUndoTop: Int? { history.topID }
}

extension View {
    /// Burst Review: "All bursts reviewed" over the review once Next on the last burst found nowhere to go.
    func cullBurstsEnd(model: CullSessionModel, isPresented: Binding<Bool>) -> some View {
        modifier(CullBurstsEndModifier(model: model, isPresented: isPresented))
    }
}

/// Shows the end screen over the review, with its Finish and Rejected Photos sheets, and closes it when the last
/// burst comes back (an undo, or another burst picked in the list).
private struct CullBurstsEndModifier: ViewModifier {
    let model: CullSessionModel
    @Binding var isPresented: Bool

    @State private var showFinish = false
    @State private var showSetAside = false
    /// Files waiting in the card's set-aside folder (Finish stays usable so they can be moved back).
    @State private var setAsideOnCard = 0

    private var sheetOpen: Bool { showFinish || showSetAside }

    func body(content: Content) -> some View {
        content
            .overlay {
                if isPresented {
                    CullBurstsEndView(model: model, setAsideOnCard: setAsideOnCard,
                                      onFinish: { showFinish = true },
                                      onSetAside: { showSetAside = true },
                                      onReviewRemaining: reviewRemaining,
                                      onUndo: undo,
                                      onBack: { isPresented = false })
                        .transition(.opacity)
                }
            }
            .onChange(of: isPresented) { _, shown in
                guard shown else { return }
                setAsideOnCard = (model.source as? FileCullSource)?.rejectedFileCount() ?? 0
            }
            .onChange(of: model.burstsEndUndoTop) { old, new in
                guard isPresented else { return }
                if CullBurstsEnd.closesOnHistoryChange(from: old, to: new, sheetOpen: sheetOpen) {
                    isPresented = false
                }
            }
            .onChange(of: model.selectedBurstID) { _, _ in
                isPresented = false
            }
            .sheet(isPresented: $showFinish, onDismiss: {
                setAsideOnCard = (model.source as? FileCullSource)?.rejectedFileCount() ?? 0
            }) {
                CullActionsView(model: model)
            }
            .sheet(isPresented: $showSetAside) {
                CullSetAsidePhotosView(model: model) { burstID in
                    showSetAside = false
                    isPresented = false
                    model.selectedBurstID = burstID
                }
            }
    }

    private func undo() {
        guard model.canUndo else { return }
        model.undo()
        CullHaptics.undo()
        isPresented = false
    }

    private func reviewRemaining() {
        let next = model.nextBurstNeedingReview(after: nil)
        isPresented = false
        if let next { model.selectedBurstID = next }
    }
}

/// "All 23 bursts reviewed · 31 kept · 290 rejected", with Finish… as the main action.
struct CullBurstsEndView: View {
    let model: CullSessionModel
    var setAsideOnCard = 0
    let onFinish: () -> Void
    let onSetAside: () -> Void
    let onReviewRemaining: () -> Void
    let onUndo: () -> Void
    let onBack: () -> Void

    var body: some View {
        let summary = model.burstsEndSummary
        let finishState = CullFinishWording.buttonState(kept: summary.kept, rejected: summary.setAside,
                                                        setAside: setAsideOnCard,
                                                        pendingFavorites: model.pendingFavorites.count)
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: Spacing.l) {
                    Image(systemName: summary.notReviewed == 0 ? "checkmark.circle.fill" : "circle.dashed")
                        .font(.largeTitle)
                        .imageScale(.large)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(spacing: Spacing.xs) {
                        Text(headline: CullBurstsEnd.headline(summary))
                            .font(.title2.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        Text(CullBurstsEnd.countsLine(summary))
                            .font(.headline)
                            .monospaced()
                        if let detail = CullBurstsEnd.detail(summary) {
                            Text(detail)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Text(CullBurstsEnd.footer(summary))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.top, Spacing.xs)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)

                    VStack(spacing: Spacing.s) {
                        Button(action: onFinish) {
                            Text(CullBurstsEnd.finishTitle)
                        }
                        .buttonStyle(DSButtonStyle(kind: .primary))
                        .disabled(finishState == .disabled)
                        .accessibilityHint(CullFinishWording.accessibilityHint(finishState))
                        if CullBurstsEnd.showsSetAside(summary) {
                            Button(action: onSetAside) {
                                Text(CullBurstsEnd.setAsideTitle)
                            }
                            .buttonStyle(DSButtonStyle(kind: .secondary))
                            .accessibilityHint("Shows the photos you rejected. Nothing is moved or deleted.")
                        }
                        if let title = CullBurstsEnd.reviewRemainingTitle(summary) {
                            Button(title, action: onReviewRemaining)
                                .frame(minHeight: HitTarget.minimum)
                        }
                        if model.canUndo {
                            Button(action: onUndo) {
                                Label(CullBurstsEnd.undoTitle, systemImage: "arrow.uturn.backward")
                            }
                            .frame(minHeight: HitTarget.minimum)
                            .accessibilityHint("Undoes your last change and brings the last burst back.")
                        } else {
                            Button(CullBurstsEnd.backTitle, action: onBack)
                                .frame(minHeight: HitTarget.minimum)
                        }
                    }
                    .frame(maxWidth: CGFloat(BottomActionPairLayout.maxWidth))
                }
                .multilineTextAlignment(.center)
                .padding(Spacing.xl)
                // Centred on the screen when it fits; it scrolls at the largest text sizes.
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(CullWorkspace.surface.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        // It covers the review: VoiceOver stays on this screen, not on the burst underneath.
        .accessibilityAddTraits(.isModal)
    }
}

/// "Look at Rejected Photos": every photo marked Reject, the ones most likely rejected by mistake first.
/// Tapping one opens its burst in the review. Nothing is moved or deleted here.
struct CullSetAsidePhotosView: View {
    let model: CullSessionModel
    let onOpenBurst: (CullContentID) -> Void

    @State private var entries: [CullRejectsReview.Entry] = []
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    ContentUnavailableView("No Rejected Photos", systemImage: "checkmark.circle",
                                           description: Text("You haven't rejected any photos."))
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Spacing.m) {
                            Text("\(entries.count.formatted()) \(entries.count == 1 ? "photo" : "photos") marked Reject. Tap one to open its burst. Nothing is moved or deleted until you finish.")
                                .font(.body)
                                .fixedSize(horizontal: false, vertical: true)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6),
                                                     count: typeSize.isAccessibilitySize ? 2 : 4), spacing: 6) {
                                ForEach(entries, id: \.id) { entry in tile(entry) }
                            }
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("Rejected Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    CloseButton { dismiss() }
                }
            }
            .task { entries = model.rejectsForLastLook() }
        }
    }

    private func tile(_ entry: CullRejectsReview.Entry) -> some View {
        let name = model.item(entry.id)?.name ?? "Photo"
        return Button {
            if let burst = model.burst(entry.id) { onOpenBurst(burst.id) }
        } label: {
            GeometryReader { geometry in
                CullThumbnail(model: model, id: entry.id, size: geometry.size.width, showsFormat: false)
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .cullQuickLook(model: model, id: entry.id)
        .accessibilityLabel("\(name), rejected")
        .accessibilityHint("Opens its burst.")
    }
}
