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
        var shots: [CullContentID: CullShotInfo] = [:]
        var byID: [CullContentID: CullItem] = [:]
        for item in input.items {
            if let shot = item.shot { shots[item.id] = shot }
            if byID[item.id] == nil { byID[item.id] = item }
        }
        // Exposure brackets get their own group before the manual edits apply (so a split or join still wins).
        // Focus stacks the camera recorded come first: one group however long the pauses between their frames.
        let startTimes = byID.compactMapValues { $0.captureDate?.timeIntervalSince1970 }
        let byTime = BurstGrouper.group(frames, config: config, distance: distance)
        let bracketFrames = input.items.map(ExposureBracketFrame.init(item:))
        let recorded = OMCameraStack.groups(bracketFrames)
        let automatic = ExposureBracketGrouper.carve(byTime, sets: recorded, startTimes: startTimes).bursts
        let inRecorded = Set(recorded.flatMap(\.frameIDs))
        let brackets = ExposureBracketGrouper.sets(bracketFrames).filter { !$0.frameIDs.contains(where: inRecorded.contains) }
        let carved = ExposureBracketGrouper.carve(automatic, sets: brackets, startTimes: startTimes)
        let grouped = BurstEditor.apply(carved.bursts, edits: edits)
        let intentional = edits.intentionalBlur
        return grouped.map { burst in
            let ready = burst.frameIDs.allSatisfy { analyses[$0] != nil || failed.contains($0) }
            let override = edits.subjectKind(for: burst.frameIDs)
            let stackChoice = edits.stackChoice(for: burst.frameIDs)
            let species = input.useSpecies ? SpeciesPass.best(of: burst.frameIDs.map { analyses[$0]?.species }) : nil
            var ranks = CullRanker.rank(frameIDs: burst.frameIDs, analyses: analyses, failed: failed,
                                        shots: shots, intentionalBlur: intentional, kindOverride: override,
                                        species: species, taste: input.taste, config: config)
            let kind = CullRanker.effectiveKind(burst.frameIDs.compactMap { analyses[$0] }, override: override, species: species)
            var stack: FocusStackSet?
            if burst.count >= 2, stackChoice != false {
                let stackFrames = burst.frameIDs.map { id -> FocusStackFrame in
                    let analysis = analyses[id]
                    return FocusStackFrame(id: id,
                                           time: byID[id]?.captureDate?.timeIntervalSince1970,
                                           shot: byID[id]?.shot,
                                           focusGrid: analysis?.focusGrid,
                                           subjectCentre: analysis.map { NormPoint(x: $0.subjectBox.midX, y: $0.subjectBox.midY) },
                                           featurePrint: analysis?.featurePrint)
                }
                if stackChoice == true {
                    stack = FocusStackDetector.manual(stackFrames)
                } else if let bracket = carved.bracketIDs[burst.id], bracket.frameIDs == burst.frameIDs {
                    stack = ExposureBracketGrouper.stackSet(bracket)
                } else {
                    stack = FocusStackDetector.detect(stackFrames)
                }
            }
            if let stack {
                let option = edits.stackOption(for: burst.frameIDs) ?? FocusStackOption.automatic(for: stack, preference: input.defaultStackOption)
                ranks = FocusStackRanking.apply(stack, option: option, ranks: ranks, analyses: analyses, failed: failed, config: config)
            }
            return CullBurstState(burst: burst, ranks: ranks, isReady: ready, stack: stack, kind: kind)
        }
    }
}
