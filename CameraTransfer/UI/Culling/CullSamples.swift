import SwiftUI

/// Screenshot mode (`-SampleScreen cull-…`): the Cull sheets, over the burst list of the generated
/// sample card. Sample data only (generated images, invented names).
@MainActor
enum CullSamples {
    @ViewBuilder
    static func view(_ screen: SampleScreen, app: AppModel) -> some View {
        if screen == .cullShortcuts {
            SampleSheetHost(base: RootView(app: app)) {
                CullShortcutsSheet()
            }
        } else {
            SampleCullSheetHost(app: app, screen: screen)
        }
    }
}

/// The Cull tab with one of its sheets open on the first sample burst, once the card is grouped.
@MainActor
struct SampleCullSheetHost: View {
    let app: AppModel
    let screen: SampleScreen
    @State private var ready: (session: CullSessionModel, burstID: CullContentID)?

    var body: some View {
        RootView(app: app)
            .sheet(isPresented: Binding(get: { ready != nil }, set: { _ in })) {
                if let ready {
                    sheetContent(session: ready.session, burstID: ready.burstID)
                }
            }
            .task {
                for _ in 0..<80 {
                    if let session = app.sampleCullSession,
                       let burst = session.visibleBursts.first(where: { $0.count > 2 }) {
                        // A moment for the rest of the card to be grouped.
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        if screen == .cullLastLook { rejectAllButFirst(session) }
                        if screen == .cullFinish || screen == .cullFinishDone { rejectAllButFirst(session, keepFirst: true) }
                        ready = (session, burst.id)
                        return
                    }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
            }
    }

    /// Last Look needs rejected photos: every frame but the first of each burst (its own sample card).
    /// Finish also needs kept ones (`keepFirst`), or it shows only "Nothing to finish yet".
    private func rejectAllButFirst(_ session: CullSessionModel, keepFirst: Bool = false) {
        var changes: [CullContentID: CullDecision] = [:]
        for burst in session.visibleBursts {
            if keepFirst, let first = burst.frameIDs.first { changes[first] = .keep }
            for id in burst.frameIDs.dropFirst() { changes[id] = .reject }
        }
        session.setDecisions(changes)
    }

    @ViewBuilder
    private func sheetContent(session: CullSessionModel, burstID: CullContentID) -> some View {
        switch screen {
        case .cullFinish:
            CullActionsView(model: session)
        case .cullFinishDone:
            CullActionsView(model: session, sampleSummary: "Imported 6 shots (7 files) into Photos.")
        case .cullLastLook:
            CullRejectsLastLookView(model: session,
                                    action: CullLastLookAction(title: { "Move \($0) to \u{201C}\(CullRejectMover.folderName)\u{201D}\u{2026}" },
                                                               consequence: "Moves their files into the folder \u{201C}\(CullRejectMover.folderName)\u{201D} on the card. Nothing is deleted. Move them back from the Cull tab.",
                                                               place: "on the card", deletes: false),
                                    onContinue: {}, onCancel: {})
        case .cullBurstVideo:
            BurstVideoSheet(model: session, burstID: burstID)
        case .cullLivePhoto:
            BurstLivePhotoSheet(model: session, burstID: burstID)
        case .cullFamilyPicks:
            CullWeeklyPicksView(model: session)
        case .cullSharedAlbum:
            CullSharedAlbumSheet(model: session, ids: Array((session.burst(burstID)?.frameIDs ?? []).prefix(3)))
        case .cullTuning:
            CullTuningView(model: session)
        default:
            EmptyView()
        }
    }
}
