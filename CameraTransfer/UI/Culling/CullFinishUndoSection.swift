import SwiftUI

/// "Undo Apply in Photos", a section of the Finish sheet for 10 minutes after an Apply (also when the sheet
/// is opened again). Reverses only what that Apply changed (CullFinishApplyRecord); deleting is never
/// undone here. Not shown when there is nothing to undo.
struct CullFinishUndoSection: View {
    let session: AnyObject
    /// The Finish sheet is running something else: the button waits.
    var disabled = false
    /// The outcome line and any details, for the sheet's Result.
    var report: (String, [String]) -> Void

    @State private var undoing = false
    private var store: CullFinishUndoStore { CullFinishUndoStore.shared }

    var body: some View {
        if let record = store.record(for: session), record.canUndo(now: Date()) {
            Section {
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    row(record, minutes: max(1, record.minutesLeft(now: context.date)))
                }
            } header: {
                Text("Undo")
            }
            .task(id: record.appliedAt) {
                // Gone when the time is up.
                let left = CullFinishApplyRecord.undoWindow - Date().timeIntervalSince(record.appliedAt)
                if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
                guard !Task.isCancelled, store.record(for: session)?.appliedAt == record.appliedAt else { return }
                store.set(nil, for: session)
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

    private func undo(_ record: CullFinishApplyRecord) {
        guard !undoing else { return }
        undoing = true
        Task { @MainActor in
            defer { undoing = false }
            guard let result = await CullFinishUndoRunner.undo(record) else {
                store.set(nil, for: session)
                report(record.isExpired(now: Date()) ? CullFinishUndoWording.expired : CullFinishUndoWording.nothingLeft, [])
                return
            }
            store.set(result.outcome.remaining(of: record), for: session)
            report(CullFinishUndoWording.summary(result.outcome, albumsMade: result.plan.albumsMade),
                   Array(Set(result.outcome.errors)).sorted())
        }
    }
}
