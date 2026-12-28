import Foundation

// Video editor: unlimited undo and redo by whole-project snapshots. A project is a small value (a recipe of
// references and numbers), so a snapshot per edit costs kilobytes, and undo can never get out of step with
// the edit that made it. A drag (trim, move, slip) records one snapshot when it starts, so one gesture is
// one undo step.

struct EditorHistory: Sendable {
    struct Step: Sendable, Equatable {
        var project: EditorProject
        /// "Trim", "Split", "Delete 2 Clips" — shown as "Undo Trim".
        var name: String
    }

    private(set) var undoSteps: [Step] = []
    private(set) var redoSteps: [Step] = []

    var canUndo: Bool { !undoSteps.isEmpty }
    var canRedo: Bool { !redoSteps.isEmpty }
    var undoName: String? { undoSteps.last?.name }
    var redoName: String? { redoSteps.last?.name }

    /// Call before changing the project: keeps `before` for Undo and clears Redo.
    mutating func record(_ before: EditorProject, name: String) {
        undoSteps.append(Step(project: before, name: name))
        redoSteps.removeAll()
    }

    /// Returns the project to show after Undo (nil when there is nothing to undo).
    mutating func undo(current: EditorProject) -> Step? {
        guard let step = undoSteps.popLast() else { return nil }
        redoSteps.append(Step(project: current, name: step.name))
        return step
    }

    mutating func redo(current: EditorProject) -> Step? {
        guard let step = redoSteps.popLast() else { return nil }
        undoSteps.append(Step(project: current, name: step.name))
        return step
    }

    /// Applies something measured, not edited (media sizes, speech analysis, the size matched to the first
    /// clip) to every step too, so Undo and Redo never take it back out.
    mutating func applyToAll(_ change: (inout EditorProject) -> Void) {
        for index in undoSteps.indices { change(&undoSteps[index].project) }
        for index in redoSteps.indices { change(&redoSteps[index].project) }
    }

    /// Drops the last recorded step when the change turned out to do nothing.
    mutating func discardLastIfUnchanged(_ current: EditorProject) {
        guard let last = undoSteps.last, last.project.isSameContent(as: current) else { return }
        undoSteps.removeLast()
    }

    mutating func clear() {
        undoSteps.removeAll()
        redoSteps.removeAll()
    }
}

extension EditorProject {
    /// Equal apart from the modification date.
    func isSameContent(as other: EditorProject) -> Bool {
        var a = self, b = other
        a.modified = .distantPast
        b.modified = .distantPast
        return a == b
    }
}
