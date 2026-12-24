import SwiftUI

// "Keep Best 1 per Burst" on the session: the rule's inputs from the bursts shown, and the one undoable step.

extension CullSessionModel {
    /// What Keep Best 1 per Burst would do now, over the bursts shown.
    func keepOnePerBurstPlan() -> CullKeepOnePerBurst.Plan {
        let inputs = visibleBursts.map { burst in
            CullKeepOnePerBurst.Burst(
                id: burst.id,
                frameIDs: burst.frameIDs,
                suggestions: burst.ranks.mapValues(\.suggestion),
                scores: burst.ranks.mapValues(\.score),
                bestID: burst.picks.first,
                // Frames shown with an older analysis are not final yet (as for Accept Suggestions).
                isReady: burst.isReady && !burst.frameIDs.contains { staleFrames.contains($0) },
                needsReview: needsReview(burst),
                isStack: burst.stack != nil,
                isLoneSpecies: loneSpeciesBursts.contains(burst.id))
        }
        return CullKeepOnePerBurst.plan(inputs, decisions: decisions, favorites: favorites)
    }

    /// Applies the plan as one undoable step, offers Undo, and shows what is left to review. Frames decided since
    /// the plan was made (or hearted) are left as they are. Returns whether anything changed.
    @discardableResult
    func applyKeepOnePerBurst(_ plan: CullKeepOnePerBurst.Plan, center: UndoCenter = .shared) -> Bool {
        let changes = plan.changes.filter { decision($0.key) == .undecided && !(favorites.contains($0.key) && $0.value == .reject) }
        guard !changes.isEmpty else { return false }
        let top = history.topID
        // One `setDecisions` call: one history entry, so one Undo puts back every burst at once.
        setDecisions(changes)
        guard history.topID != top else { return false }
        let kept = changes.values.filter { $0 == .keep }.count
        appendLog("Kept the best 1 in \(plan.burstCount) bursts (\(kept) kept, \(changes.count - kept) rejected)")
        postUndo(CullKeepOnePerBurstWording.undoTitle(plan), center: center)
        // The list then shows what is left: the bursts that still need review, when there are any.
        if visibleBursts.contains(where: { needsReview($0) }) {
            filter = .needsReview
            wildlifeNarrow = nil
        }
        return true
    }
}

/// The More menu item and its confirmation. The plan is worked out when the menu item is chosen, so the counts
/// are those of that moment (the menu itself is not rebuilt for every analysis update).
struct CullKeepOnePerBurstButton: View {
    let model: CullSessionModel
    @Binding var plan: CullKeepOnePerBurst.Plan?

    var body: some View {
        Button {
            presentAfterMenu { plan = model.keepOnePerBurstPlan() }
        } label: {
            Label(CullKeepOnePerBurstWording.menuTitle, systemImage: "1.square")
        }
        .disabled(model.visibleBursts.isEmpty)
    }
}

extension View {
    /// The confirmation for Keep Best 1 per Burst: says what it changes and what it skips, with counts.
    func cullKeepOnePerBurstConfirmation(model: CullSessionModel, plan: Binding<CullKeepOnePerBurst.Plan?>) -> some View {
        let current = plan.wrappedValue ?? CullKeepOnePerBurst.Plan()
        return confirmationDialog(
            current.isEmpty ? "Nothing to keep" : CullKeepOnePerBurstWording.actionTitle(current) + "?",
            isPresented: Binding(get: { plan.wrappedValue != nil }, set: { if !$0 { plan.wrappedValue = nil } }),
            titleVisibility: .visible
        ) {
            if !current.isEmpty {
                Button(CullKeepOnePerBurstWording.actionTitle(current)) {
                    model.applyKeepOnePerBurst(current)
                    CullHaptics.burstDone()
                }
            }
            Button(current.isEmpty ? "OK" : "Cancel", role: .cancel) {}
        } message: {
            Text(CullKeepOnePerBurstWording.message(current))
        }
    }
}
