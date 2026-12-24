import SwiftUI

/// "Undo Apply in Photos", a section of the Finish sheet for 10 minutes after an Apply (also when the sheet
/// is opened again, or after iOS ended the app). Reverses only what that Apply changed
/// (CullFinishApplyRecord); deleting is never undone here, and a Favorite whose shot has a heart in the
/// app always stays on. Not shown when there is nothing to undo.
struct CullFinishUndoSection: View {
    let model: CullSessionModel
    /// The Finish sheet is running something else: the button waits.
    var disabled = false
    /// The outcome line and any details, for the sheet's Result.
    var report: (String, [String]) -> Void

    init(model: CullSessionModel, disabled: Bool = false, undoing: Binding<Bool>,
         report: @escaping (String, [String]) -> Void) {
        self.model = model
        self.disabled = disabled
        self._undoing = undoing
        self.report = report
    }

    /// Undo is running (the sheet disables its other actions until it ends).
    @Binding var undoing: Bool
    private var store: CullFinishUndoStore { CullFinishUndoStore.shared }
    private var sessionKey: String { model.filterSourceKey }

    var body: some View {
        if let record = store.record(for: sessionKey) {
            Section {
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    row(record, minutes: max(1, record.minutesLeft(now: context.date)))
                }
            } header: {
                Text("Undo").sectionLabel()
            }
            .task(id: record.appliedAt) {
                // Gone when the time is up.
                let left = CullFinishApplyRecord.undoWindow - Date().timeIntervalSince(record.appliedAt)
                if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
                guard !Task.isCancelled, !undoing,
                      let current = store.record(for: sessionKey, now: record.appliedAt),
                      current.appliedAt == record.appliedAt else { return }
                store.set(nil, for: sessionKey)
            }
        }
    }

    private func row(_ record: CullFinishApplyRecord, minutes: Int) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Button {
                undo(record)
            } label: {
                HStack {
                    Label(CullFinishUndoWording.buttonTitle, systemImage: "arrow.uturn.backward")
                    if undoing {
                        Spacer()
                        ProgressView()
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .disabled(disabled || undoing)
            .accessibilityHint(CullFinishUndoWording.accessibilityHint(minutesLeft: minutes))
            .accessibilityIdentifier("cull.finish.undo")
            Text(CullFinishUndoWording.explanation(minutesLeft: minutes))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    /// Assets of shots with a heart in the app: the owner's Favorites, never turned off by Undo. Hearts read
    /// from Photos after the Apply (after a relaunch) only count when given since (`heartsToKeep`).
    private func heartedAssets(for record: CullFinishApplyRecord) -> Set<String> {
        let hearts = Set(model.items.filter { model.isFavorite($0.id) }.flatMap(\.allAssetIdentifiers))
        let since = Set(model.items.filter { model.heartedSinceLoad.contains($0.id) }.flatMap(\.allAssetIdentifiers))
        return CullFinishUndoPlan.heartsToKeep(record: record, hearts: hearts, heartsLoadedAt: model.favoritesLoadedAt,
                                               heartedSinceLoad: since)
    }

    private func undo(_ record: CullFinishApplyRecord) {
        guard !undoing else { return }
        undoing = true
        let key = sessionKey
        let keep = heartedAssets(for: record)
        Task { @MainActor in
            defer { undoing = false }
            guard let result = await CullFinishUndoRunner.undo(record, keepFavorites: keep) else {
                store.set(nil, for: key)
                report(record.isExpired(now: Date()) ? CullFinishUndoWording.expired : CullFinishUndoWording.nothingLeft, [])
                return
            }
            store.set(result.outcome.remaining(of: record), for: key)
            report(CullFinishUndoWording.summary(result.outcome, albumsMade: result.plan.albumsMade,
                                                 favoritesKept: result.plan.favoritesKept),
                   Array(Set(result.outcome.errors)).sorted())
        }
    }
}
