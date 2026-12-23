import Foundation

/// "Set Up for…": a situation's settings as one card per step, ticked off on the camera, ending with
/// saving them to a custom mode. Value type; `CameraGuideSetupStore` keeps the ticks between visits.
struct CameraGuideSetupFlow: Equatable {
    struct Step: Equatable, Identifiable {
        enum Kind: Equatable {
            case setting(CameraGuideSetting)
            /// The last step: save everything to this slot.
            case save(slot: String)
        }

        /// Stable across launches: the setting name, or "save".
        var id: String
        var kind: Kind

        var title: String {
            switch kind {
            case .setting(let setting): return setting.name
            case .save(let slot): return "Save to \(slot)"
            }
        }
    }

    let guideID: String
    let situationID: String
    let steps: [Step]
    /// Ids of the ticked steps.
    private(set) var done: Set<String>
    private(set) var current: Int

    /// Settings in the guide's required order first, then the extras in their own order; the save step
    /// last when the situation names a slot. Settings marked "Not used" are left out: nothing to do.
    init(guide: CameraGuide, situation: CameraGuideSituation, done: Set<String> = []) {
        guideID = guide.id
        situationID = situation.id
        var ordered: [CameraGuideSetting] = []
        for name in guide.requiredSettings {
            if let setting = situation.settings.first(where: { $0.name == name }) { ordered.append(setting) }
        }
        ordered += situation.settings.filter { !guide.requiredSettings.contains($0.name) }
        var steps = ordered.filter { !Self.isNothingToDo($0.value) }.map { Step(id: $0.name, kind: .setting($0)) }
        let slot = situation.slot.trimmingCharacters(in: .whitespaces)
        if !slot.isEmpty { steps.append(Step(id: "save", kind: .save(slot: slot))) }
        self.steps = steps
        let ticked = done.intersection(Set(steps.map(\.id)))
        self.done = ticked
        current = steps.firstIndex { !ticked.contains($0.id) } ?? max(steps.count - 1, 0)
    }

    static func isNothingToDo(_ value: String) -> Bool {
        let folded = value.trimmingCharacters(in: .whitespaces).lowercased()
        return folded == "not used" || folded == "n/a" || folded == "-"
    }

    var count: Int { steps.count }
    var doneCount: Int { done.count }
    var isComplete: Bool { !steps.isEmpty && done.count == steps.count }
    var currentStep: Step? { steps.indices.contains(current) ? steps[current] : nil }
    var progress: Double { steps.isEmpty ? 0 : Double(done.count) / Double(steps.count) }

    func isDone(_ step: Step) -> Bool { done.contains(step.id) }

    /// "3 of 14 set".
    var progressText: String { "\(done.count) of \(steps.count) set" }

    /// Tick or untick a step (the card's checkmark).
    mutating func toggle(_ id: String) {
        guard steps.contains(where: { $0.id == id }) else { return }
        if done.contains(id) { done.remove(id) } else { done.insert(id) }
    }

    /// "Done, Next": tick the current step and move to the next unticked one after it (wrapping to an
    /// earlier unticked one), or stay on the last step when everything is ticked.
    mutating func completeCurrent() {
        guard let step = currentStep else { return }
        done.insert(step.id)
        if let next = steps.indices.first(where: { $0 > current && !done.contains(steps[$0].id) })
            ?? steps.indices.first(where: { !done.contains(steps[$0].id) }) {
            current = next
        } else {
            current = steps.count - 1
        }
    }

    mutating func go(to index: Int) {
        guard steps.indices.contains(index) else { return }
        current = index
    }

    mutating func back() { go(to: current - 1) }
    mutating func skip() { go(to: current + 1) }

    mutating func reset() {
        done = []
        current = 0
    }
}

/// Remembers which steps were ticked, per guide and situation (UserDefaults; a few names each).
struct CameraGuideSetupStore {
    var defaults: UserDefaults = .standard

    static func key(guide: String, situation: String) -> String { "cameraGuideSetup.\(guide).\(situation)" }

    func done(guide: String, situation: String) -> Set<String> {
        Set(defaults.stringArray(forKey: Self.key(guide: guide, situation: situation)) ?? [])
    }

    func save(_ flow: CameraGuideSetupFlow) {
        let key = Self.key(guide: flow.guideID, situation: flow.situationID)
        let ids = flow.steps.map(\.id).filter { flow.done.contains($0) }
        if ids.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(ids, forKey: key) }
    }

    func flow(guide: CameraGuide, situation: CameraGuideSituation) -> CameraGuideSetupFlow {
        CameraGuideSetupFlow(guide: guide, situation: situation, done: done(guide: guide.id, situation: situation.id))
    }
}
