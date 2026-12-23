import SwiftUI
import CoreGraphics

// Screenshot mode only (inert unless the app is launched with `-SampleScreen <name>`): Cull's "Group by species".
// The generated sample card is analysed as usual; then invented species results are put on some of its bursts in
// memory (nothing is saved), with a stand-in identifier that never runs a model.

@MainActor
enum SpeciesOrderSamples {
    static func prepare(_ app: AppModel, screen: SampleScreen) {
        app.selectedTab = .cull
        guard let folder = try? SampleData.writeSampleBursts(name: "SPECIES_CARD", firstNumber: 8000) else { return }
        let session = CullSessionModel()
        session.skipCameraChooser = true
        session.speciesEnabled = { true }
        session.speciesIdentifier = StandIn()
        app.sampleCullSession = session
        session.start(FileCullSource(folder: folder))
        Task { @MainActor in
            // The analysis normally ends in seconds; a simulator that is slow to analyse is stopped after a minute
            // and the frames left get blank results, so the scene never waits on it.
            for _ in 0..<240 {
                if session.phase == .finished, !session.visibleBursts.isEmpty, session.visibleBursts.allSatisfy(\.isReady) { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            if session.isRunning {
                session.cancelAnalysis()
                for burst in session.bursts {
                    for id in burst.frameIDs where session.analyses[id] == nil { session.analyses[id] = FrameAnalysis() }
                }
            }
            await session.untilWorkEnds()
            name(session)
            if screen == .cullSpeciesGroups { session.groupBySpecies = true }
        }
    }

    /// Invented results: a heron, a raven, the heron again, a gull named only to its genus, then no name.
    private static func name(_ session: CullSessionModel) {
        let names: [(rank: SpeciesRank, latin: String, common: String, noun: String?, text: String)?] = [
            (.species, "Ardea herodias", "great blue heron", nil, "Probably a great blue heron (Ardea herodias)"),
            (.species, "Corvus corax", "common raven", nil, "Probably a common raven (Corvus corax)"),
            (.species, "Ardea herodias", "great blue heron", nil, "Probably a great blue heron (Ardea herodias)"),
            (.genus, "Larus", "", "gull", "Probably a kind of gull (genus Larus)"),
            nil
        ]
        for (index, burst) in session.visibleBursts.enumerated() {
            guard index < names.count, let name = names[index] else { continue }
            for id in burst.frameIDs {
                session.analyses[id]?.kind = SubjectKindEvidence(kind: .animal, confidence: 0.9, source: .classifier, noun: "bird",
                                                                 labels: [SubjectLabel(identifier: "bird", confidence: 0.9)])
            }
            guard let first = burst.frameIDs.first else { continue }
            session.analyses[first]?.species = SpeciesEvidence(embedding: Data(), rank: name.rank, name: name.latin, probability: 0.9,
                                                               speciesProbability: 0.9, model: SpeciesEvidence.currentModelTag,
                                                               text: name.text, matrix: .animals,
                                                               common: name.rank == .species ? name.common : nil,
                                                               groupNoun: name.noun)
        }
        session.regroup()
    }

    /// Says a model is there (so stored results count) and never names anything itself.
    private struct StandIn: SpeciesIdentifying {
        var isAvailable: Bool { true }
        func evidenceInBackground(_ image: CGImage, subject: NormRect?, kind: SubjectKind?) async -> SpeciesEvidence? { nil }
    }
}
