import SwiftUI
import Photos
import CoreLocation

/// On a History entry: the capture-time and location changes made to that import's photos, each with
/// "Undo This Change". Undo asks first and names the count, restores only what that change did, skips
/// photos that are gone or changed since (and says how many), and writes only the previous dates or clears
/// only the locations that change added, in Photos. Nothing is deleted.
struct HistoryMetadataChangesSection: View {
    let entry: ImportHistoryEntry
    var store: MetadataChangeStore = .shared

    @State private var records: [MetadataChangeRecord]
    @State private var asking: Asking?
    @State private var working = false
    @State private var message: String?

    init(entry: ImportHistoryEntry, store: MetadataChangeStore = .shared) {
        self.entry = entry
        self.store = store
        // Read in the task below, off the main thread: this initializer runs on every redraw of the
        // detail screen, and the file can hold every photo's old and new date for 60 changes.
        _records = State(initialValue: [])
    }

    private struct Asking: Identifiable {
        var record: MetadataChangeRecord
        var plan: MetadataUndoPlanner.Plan
        var id: String { record.id }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Always on screen (an empty section may never run its task), so the read always happens.
            Color.clear.frame(height: 0)
            if !records.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("Changes to These Photos")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(records) { record in
                        row(record)
                    }
                    if let message {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !PhotoAccess.hasFullLibrary() {
                        Footnote("Undoing a change needs \u{201C}\(PhotoAccessMode.fullLibrary.label)\u{201D}, in Settings \u{203A} Photos Access & Saving.")
                    }
                }
                .padding(.horizontal, Spacing.screen)
            }
        }
        .task {
            let store = store, id = entry.id
            records = await Task.detached(priority: .userInitiated) { store.records(forSession: id) }.value
        }
        .confirmationDialog(asking.map { MetadataUndoPlanner.confirmationTitle(kind: $0.record.kind, count: $0.plan.restoreCount) } ?? "",
                            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                            titleVisibility: .visible, presenting: asking) { item in
            Button(MetadataUndoPlanner.confirmButton(kind: item.record.kind, count: item.plan.restoreCount)) {
                undo(item.record)
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(MetadataUndoPlanner.confirmationMessage(kind: item.record.kind, plan: item.plan))
        }
    }

    private func row(_ record: MetadataChangeRecord) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(record.title).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Text(record.appliedAt.formatted(date: .abbreviated, time: .shortened))
                .font(.footnote).foregroundStyle(.secondary)
            if let undoneAt = record.undoneAt {
                Text("Undone \(undoneAt.formatted(date: .abbreviated, time: .shortened))" + (record.undoSummary.map { ". \($0)" } ?? ""))
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if record.canUndo {
                Button("Undo This Change") { prepare(record) }
                    .buttonStyle(.ds(.secondary))
                    .disabled(working || !PhotoAccess.hasFullLibrary())
            }
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .contain)
    }

    private func currentPlan(_ record: MetadataChangeRecord) -> MetadataUndoPlanner.Plan {
        let ids = record.kind == .captureTime ? record.dateChanges.map(\.assetID) : record.locationChanges.map(\.assetID)
        return MetadataUndoPlanner.plan(for: record, current: ImportPhotosMetadata.states(ids))
    }

    /// Reads Photos, then asks with the count that would really be restored.
    private func prepare(_ record: MetadataChangeRecord) {
        message = nil
        let plan = currentPlan(record)
        guard plan.restoreCount > 0 else {
            message = MetadataUndoPlanner.outcomeText(kind: record.kind, restored: 0, plan: plan) + " Nothing was changed."
            return
        }
        asking = Asking(record: record, plan: plan)
    }

    private func undo(_ record: MetadataChangeRecord) {
        working = true
        message = nil
        // Read again: the answer to the question is what Photos holds now.
        let plan = currentPlan(record)
        Task {
            do {
                switch record.kind {
                case .captureTime:
                    _ = try await ImportPhotosMetadata.setDates(plan.restoreDates)
                case .location:
                    var cleared: [String: CLLocation?] = [:]
                    for id in plan.clearLocations { cleared[id] = .some(nil) }
                    try await ImportPhotosMetadata.setLocations(cleared)
                }
                let text = MetadataUndoPlanner.outcomeText(kind: record.kind, restored: plan.restoreCount, plan: plan)
                store.markUndone(id: record.id, summary: text)
                // A Fix Times change: its run keeps only what is still applied.
                TravelChangeStore.shared.historyUndid(record)
                ImportLog.shared.append("Undid a \(record.kind == .captureTime ? "capture time" : "location") change from History: \(plan.restoreCount) photos restored, \(plan.missing) gone, \(plan.changedSince) changed since")
                records = store.records(forSession: entry.id)
                message = text
            } catch {
                message = PlainError.line("Photos did not accept the change, so nothing was changed. Try again.", detail: error.localizedDescription)
            }
            working = false
        }
    }
}
