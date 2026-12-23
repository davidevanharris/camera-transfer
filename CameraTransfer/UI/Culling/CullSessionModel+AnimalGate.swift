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

    /// The species result behind `guardedSpeciesText` (the same guard), for the Wildlife Log's kind and names.
    func guardedSpeciesEvidence(for burst: CullBurstState) -> SpeciesEvidence? {
        guard guardedSpeciesText(for: burst) != nil else { return nil }
        return bestSpecies(of: burst)
    }

    /// The species or genus key of a burst (identification on, a result finer than a family), for `RareSighting`
    /// and the species filter.
    func speciesKey(of burst: CullBurstState) -> String? {
        guard speciesKindEvidenceInUse else { return nil }
        return RareSighting.key(guardedSpeciesEvidence(for: burst))
    }

    /// The general kind of an animal burst: the species model's taxonomy when it has a result, else Vision's words.
    /// nil for plants and anything that is not an animal.
    func wildlifeKind(of burst: CullBurstState) -> WildlifeKind? {
        guard let evidence = burst.kind, evidence.kind == .animal else { return nil }
        let taxon = speciesKindEvidenceInUse ? WildlifeTaxon(evidence: guardedSpeciesEvidence(for: burst)) : nil
        var labelKind = WildlifeKind.from(labels: evidence.labels.map { (identifier: $0.identifier, confidence: $0.confidence) }).kind
        if labelKind == .unclear, evidence.source == .animalDetector { labelKind = .mammal }
        return WildlifeLog.kind(taxon: taxon, labels: labelKind)
    }

    /// "Only photos of this species in this cull" for the only burst of its species (identification on).
    func rareSightingNote(for burst: CullBurstState) -> String? {
        loneSpeciesBursts.contains(burst.id) ? RareSighting.note : nil
    }

    /// The kinds and species the wildlife filter can narrow to, with burst counts.
    var wildlifeNarrowChoices: [(choice: CullWildlifeNarrow, count: Int)] {
        let wildlife = visibleBursts.filter { isWildlifeOrPlant($0) }
        return CullWildlifeNarrow.choices(wildlife.map { burst in
            let key = speciesKey(of: burst)
            let name = key.flatMap { _ in WildlifeTaxon(evidence: guardedSpeciesEvidence(for: burst))?.summaryName }
            return (kind: wildlifeKind(of: burst), species: key.flatMap { k in name.map { (key: k, name: $0) } })
        })
    }

    /// Bursts you rejected whole that were the only ones of their species (the Finish sheet says so).
    var rejectedLoneSpeciesBursts: Int {
        bursts.filter { loneSpeciesBursts.contains($0.id) && $0.frameIDs.allSatisfy { decisions[$0] == .reject } }.count
    }

    /// Animal frames saved before hand / body pose existed: the photos `HumanRefresh` would look at.
    func humanRefreshTargets() -> [CullContentID] {
        HumanRefresh.select(items.compactMap { item -> (id: CullContentID, analysis: FrameAnalysis)? in
            guard let analysis = analyses[item.id] else { return nil }
            return (id: item.id, analysis: analysis)
        })
    }
}
