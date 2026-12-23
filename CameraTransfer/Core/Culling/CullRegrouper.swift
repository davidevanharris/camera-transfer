import Foundation

/// Everything a regroup reads, copied on the main actor so the computation can run anywhere.
struct CullRegroupInput: Sendable {
    var items: [CullItem]
    var analyses: [CullContentID: FrameAnalysis]
    var failed: Set<CullContentID>
    var burstEdits: BurstEdits
    var config: CullConfig
    var taste: TasteModel?
    /// The "stack option" setting, read once when the input is made.
    var defaultStackOption: FocusStackOption
    /// Identification is on and its model is in the build: stored species results count as kind evidence
    /// (`SpeciesKindRule`). Off: the kind is Vision's alone.
    var useSpecies = false
}

/// Grouping, ranking and focus-stack detection for the review list: a pure function of `CullRegroupInput`
/// (no files read, no shared state), so the session model can run it off the main actor or on it with the
/// same result.
enum CullRegrouper {
    static func compute(_ input: CullRegroupInput) -> [CullBurstState] {
        let analyses = input.analyses
        let config = input.config
        let edits = input.burstEdits
        let failed = input.failed
        let frames = input.items.map(BurstFrame.init(item:))
        let distance: BurstGrouper.Distance = { a, b in
            guard let pa = analyses[a]?.featurePrint, let pb = analyses[b]?.featurePrint else { return nil }
            return FeaturePrintMath.distance(pa, pb)
        }
        let grouped = BurstEditor.apply(BurstGrouper.group(frames, config: config, distance: distance), edits: edits)
        var shots: [CullContentID: CullShotInfo] = [:]
        var byID: [CullContentID: CullItem] = [:]
        for item in input.items {
            if let shot = item.shot { shots[item.id] = shot }
            if byID[item.id] == nil { byID[item.id] = item }
        }
        let intentional = edits.intentionalBlur
        return grouped.map { burst in
            let ready = burst.frameIDs.allSatisfy { analyses[$0] != nil || failed.contains($0) }
            let override = edits.subjectKinds[burst.id]
            let species = input.useSpecies ? SpeciesPass.best(of: burst.frameIDs.map { analyses[$0]?.species }) : nil
            var ranks = CullRanker.rank(frameIDs: burst.frameIDs, analyses: analyses, failed: failed,
                                        shots: shots, intentionalBlur: intentional, kindOverride: override,
                                        species: species, taste: input.taste, config: config)
            let kind = CullRanker.effectiveKind(burst.frameIDs.compactMap { analyses[$0] }, override: override, species: species)
            var stack: FocusStackSet?
            if burst.count >= 2, !edits.forceNormal.contains(burst.id) {
                let stackFrames = burst.frameIDs.map { id -> FocusStackFrame in
                    let analysis = analyses[id]
                    return FocusStackFrame(id: id,
                                           time: byID[id]?.captureDate?.timeIntervalSince1970,
                                           shot: byID[id]?.shot,
                                           focusGrid: analysis?.focusGrid,
                                           subjectCentre: analysis.map { NormPoint(x: $0.subjectBox.midX, y: $0.subjectBox.midY) },
                                           featurePrint: analysis?.featurePrint)
                }
                stack = edits.forceStack.contains(burst.id) ? FocusStackDetector.manual(stackFrames) : FocusStackDetector.detect(stackFrames)
            }
            if let stack {
                let option = edits.stackOptions[burst.id] ?? input.defaultStackOption
                ranks = FocusStackRanking.apply(stack, option: option, ranks: ranks, analyses: analyses, failed: failed, config: config)
            }
            return CullBurstState(burst: burst, ranks: ranks, isReady: ready, stack: stack, kind: kind)
        }
    }
}
