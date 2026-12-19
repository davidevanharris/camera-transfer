import Foundation

// Session side of `AnimalGate`: which bursts count as animals, and which species words a burst may show.
// Applied when read, so photos analysed before the person guard existed are covered as far as their saved
// fields allow (faces, human rectangles, classifier labels); hand and body pose need `HumanRefresh`.

extension CullSessionModel {
    /// The best stored species result of a burst (current model).
    private func bestSpecies(of burst: CullBurstState) -> SpeciesEvidence? {
        SpeciesPass.best(of: burst.frameIDs.map { analyses[$0]?.species })
    }

    /// Whether an animal burst has real evidence and is not a person (see `AnimalGate.isAnimal`). "Treat as" animal wins.
    func countsAsAnimal(_ burst: CullBurstState) -> Bool {
        if burst.kind?.source == .you { return burst.kind?.kind == .animal }
        return AnimalGate.isAnimal(frames: burst.frameIDs.compactMap { analyses[$0] }, species: bestSpecies(of: burst))
    }

    /// Whether the species pass may run on a burst (never on a person; "Treat as" animal wins).
    func speciesPassAllowed(_ burst: CullBurstState) -> Bool {
        if burst.kind?.source == .you { return true }
        return AnimalGate.allowsSpeciesPass(kind: burst.kind?.kind, frames: burst.frameIDs.compactMap { analyses[$0] })
    }

    /// Whether one frame of a burst shows a person (a burst the person marked as animal has none).
    func frameIsPerson(_ analysis: FrameAnalysis, in burst: CullBurstState) -> Bool {
        burst.kind?.kind == .animal && burst.kind?.source != .you && PersonGuard.isLikelyPerson(analysis)
    }

    /// The species words of a burst, nil for a person or for a bare class-level answer.
    func guardedSpeciesText(for burst: CullBurstState) -> String? {
        if burst.kind?.source == .you { return bestSpecies(of: burst)?.text }
        return AnimalGate.speciesText(bestSpecies(of: burst), kind: burst.kind?.kind, frames: burst.frameIDs.compactMap { analyses[$0] })
    }

    /// Animal frames saved before hand / body pose existed: the photos `HumanRefresh` would look at.
    func humanRefreshTargets() -> [CullContentID] {
        HumanRefresh.select(items.compactMap { item -> (id: CullContentID, analysis: FrameAnalysis)? in
            guard let analysis = analyses[item.id] else { return nil }
            return (id: item.id, analysis: analysis)
        })
    }
}
