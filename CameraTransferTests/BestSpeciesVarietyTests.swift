import XCTest
@testable import CameraTransfer

/// Best of the day / Best Photos, species variety (BestSpeciesVariety.swift): each species seen on a day gets a
/// photo before a second photo of the same one, within one bounded bonus; no evidence = exactly as before.
/// Synthetic ids, names and feature prints only.
final class BestSpeciesVarietyTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_750_000_000)
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func id(_ name: String) -> CullContentID { CullContentID(rawValue: name) }

    private func settings(length: Int) -> BestOfDaySettings {
        var settings = BestOfDaySettings()
        settings.listLength = length
        settings.spreadPenalty = 0
        return settings
    }

    private func entry(_ name: String, score: Double, species: String? = nil, rank: SpeciesRank = .species,
                       hours: Double = 0, people: Bool = false, pinned: Bool = false) -> BestScored {
        var user = BestUserState()
        user.favorite = pinned
        var candidate = BestCandidate(id: id(name), time: t0.addingTimeInterval(hours * 3600), featurePrint: nil,
                                      assessment: BestAssessment(), user: user, isPeople: people)
        candidate.species = species.map { BestSpeciesKey(rank: rank, name: $0) }
        return BestScored(candidate: candidate, normalised: [:], score: score)
    }

    private func picks(_ list: [BestScored], length: Int) -> [String] {
        BestSelector.select(list, settings: settings(length: length), calendar: utc).picks.map(\.id.rawValue)
    }

    // MARK: The trade-off constant, both sides

    func testNewSpeciesWinsACloseCall() {
        let list = [entry("heron1", score: 0.80, species: "Ardea herodias"),
                    entry("heron2", score: 0.78, species: "Ardea herodias"),
                    entry("egret", score: 0.75, species: "Ardea alba")]
        XCTAssertEqual(picks(list, length: 2), ["heron1", "egret"], "the egret is only 0.03 behind: variety wins")
    }

    func testClearlyBetterRepeatKeepsItsPlace() {
        let list = [entry("heron1", score: 0.90, species: "Ardea herodias"),
                    entry("heron2", score: 0.85, species: "Ardea herodias"),
                    entry("egret", score: 0.70, species: "Ardea alba")]
        XCTAssertEqual(picks(list, length: 2), ["heron1", "heron2"], "0.15 better is clearly better: quality wins")
    }

    func testTheBoundaryIsTheNamedConstant() {
        let bonus = BestSpeciesVariety.newSpeciesBonus
        XCTAssertEqual(bonus, 0.08)
        let repeatScore = 0.80
        let justInside = [entry("a1", score: 0.90, species: "A a"), entry("a2", score: repeatScore, species: "A a"),
                          entry("b", score: repeatScore - bonus + 0.01, species: "B b")]
        XCTAssertEqual(picks(justInside, length: 2), ["a1", "b"], "a gap just under the bonus: the new species")
        let justOutside = [entry("a1", score: 0.90, species: "A a"), entry("a2", score: repeatScore, species: "A a"),
                           entry("b", score: repeatScore - bonus - 0.01, species: "B b")]
        XCTAssertEqual(picks(justOutside, length: 2), ["a1", "a2"], "a gap just over the bonus: the better repeat")
    }

    func testBelowTheQualityBarEarnsNoSlot() {
        // Both below the quality bar (0.35): no bonus, so plain score order.
        let list = [entry("a1", score: 0.90, species: "A a"), entry("a2", score: 0.33, species: "A a"),
                    entry("b", score: 0.30, species: "B b")]
        XCTAssertEqual(picks(list, length: 2), ["a1", "a2"])
        XCTAssertEqual(BestSpeciesVariety.bonus(list[2], covered: [], settings: settings(length: 2), calendar: utc), 0)
    }

    func testEachDayIsCoveredOnItsOwn() {
        let list = [entry("day1a", score: 0.80, species: "A a", hours: 10),
                    entry("day1b", score: 0.79, species: "A a", hours: 11),
                    entry("day2", score: 0.75, species: "A a", hours: 34)]
        XCTAssertEqual(picks(list, length: 2), ["day1a", "day2"], "the same species on another day is new that day")
    }

    func testAFavoriteAlreadyCoversItsSpecies() {
        let list = [entry("fav", score: 0.50, species: "B b", pinned: true),
                    entry("a", score: 0.80, species: "A a"),
                    entry("b", score: 0.79, species: "B b"),
                    entry("c", score: 0.74, species: "C c")]
        XCTAssertEqual(picks(list, length: 2), ["fav", "a", "c"], "B has a photo already; C is new")
    }

    func testPeopleAndVideosNeverCount() {
        var video = entry("v", score: 0.7, species: "A a")
        video.candidate.kind = .video
        XCTAssertNil(BestSpeciesVariety.dayKey(video.candidate))
        XCTAssertNil(BestSpeciesVariety.dayKey(entry("p", score: 0.7, species: "A a", people: true).candidate))
    }

    // MARK: The same animal named at two ranks

    private func keyed(_ name: String, score: Double, _ key: BestSpeciesKey, hours: Double = 0) -> BestScored {
        var made = entry(name, score: score, hours: hours)
        made.candidate.species = key
        return made
    }

    private let heronLineage = ["Animalia", "Chordata", "Aves", "Pelecaniformes", "Ardeidae", "Ardea", "Ardea herodias"]
    private let genusLineage = ["Animalia", "Chordata", "Aves", "Pelecaniformes", "Ardeidae", "Ardea", ""]

    func testAGenusAnswerIsCoveredByItsSpeciesAlreadyListed() {
        let species = BestSpeciesKey(rank: .species, name: "Ardea herodias", lineage: heronLineage)
        let genus = BestSpeciesKey(rank: .genus, name: "Ardea", lineage: genusLineage)
        let swapped = [keyed("heron", score: 0.80, species),
                       keyed("sameBirdGenus", score: 0.79, genus),
                       keyed("other", score: 0.74, BestSpeciesKey(rank: .species, name: "Corvus corax"))]
        XCTAssertEqual(picks(swapped, length: 2), ["heron", "other"],
                       "the genus answer gets no new-species bonus: the raven is new and only 0.05 behind")
        let day = BestSpeciesVariety.DayKey(day: utc.startOfDay(for: t0), species: species)
        XCTAssertEqual(BestSpeciesVariety.bonus(swapped[1], covered: [day], settings: settings(length: 2), calendar: utc), 0)
    }

    func testASpeciesAnswerIsCoveredByItsGenusAlreadyListed() {
        let genus = BestSpeciesKey(rank: .genus, name: "Ardea", lineage: genusLineage)
        let species = BestSpeciesKey(rank: .species, name: "Ardea herodias", lineage: heronLineage)
        let list = [keyed("genus", score: 0.80, genus),
                    keyed("sameBirdSpecies", score: 0.79, species),
                    keyed("other", score: 0.74, BestSpeciesKey(rank: .species, name: "Corvus corax"))]
        XCTAssertEqual(picks(list, length: 2), ["genus", "other"])
        let day = BestSpeciesVariety.DayKey(day: utc.startOfDay(for: t0), species: genus)
        XCTAssertEqual(BestSpeciesVariety.bonus(list[1], covered: [day], settings: settings(length: 2), calendar: utc), 0)
        XCTAssertEqual(BestSpeciesVariety.bonus(list[2], covered: [day], settings: settings(length: 2), calendar: utc),
                       BestSpeciesVariety.newSpeciesBonus, "the bonus itself is unchanged")
    }

    func testSameAnimalReadsTheLineageAndFallsBackToTheLatinName() {
        let species = BestSpeciesKey(rank: .species, name: "Ardea herodias", lineage: heronLineage)
        XCTAssertTrue(species.sameAnimal(BestSpeciesKey(rank: .genus, name: "Ardea")))
        XCTAssertTrue(BestSpeciesKey(rank: .family, name: "Ardeidae").sameAnimal(species))
        XCTAssertFalse(species.sameAnimal(BestSpeciesKey(rank: .genus, name: "Egretta")))
        XCTAssertFalse(species.sameAnimal(BestSpeciesKey(rank: .species, name: "Ardea alba")), "two species of one genus differ")
        XCTAssertTrue(BestSpeciesKey(rank: .species, name: "Ardea alba").sameAnimal(BestSpeciesKey(rank: .genus, name: "Ardea")),
                      "no lineage saved: the genus is the first word of the species name")
        XCTAssertFalse(BestSpeciesKey(rank: .species, name: "Ardea alba").sameAnimal(BestSpeciesKey(rank: .family, name: "Ardeidae")),
                       "no lineage: a family cannot be told")
        XCTAssertEqual(species, BestSpeciesKey(rank: .species, name: "Ardea herodias"), "the lineage is not part of equality")
    }

    func testOtherDaysAreNotCoveredByAnotherRank() {
        let genus = BestSpeciesKey(rank: .genus, name: "Ardea", lineage: genusLineage)
        let species = BestSpeciesKey(rank: .species, name: "Ardea herodias", lineage: heronLineage)
        let day1 = BestSpeciesVariety.DayKey(day: utc.startOfDay(for: t0), species: genus)
        let tomorrow = keyed("tomorrow", score: 0.8, species, hours: 30)
        XCTAssertEqual(BestSpeciesVariety.bonus(tomorrow, covered: [day1], settings: settings(length: 2), calendar: utc),
                       BestSpeciesVariety.newSpeciesBonus)
    }

    // MARK: Which name counts

    private func evidence(_ rank: SpeciesRank?, _ name: String?, model: String = SpeciesEvidence.currentModelTag) -> SpeciesEvidence {
        SpeciesEvidence(embedding: Data(), rank: rank, name: name, probability: 0.8, speciesProbability: 0.5, model: model)
    }

    func testUsesTheRankTheEvidenceSupports() {
        XCTAssertEqual(BestSpeciesVariety.key(evidence(.species, "Ardea herodias")), BestSpeciesKey(rank: .species, name: "Ardea herodias"))
        XCTAssertEqual(BestSpeciesVariety.key(evidence(.genus, "Ardea")), BestSpeciesKey(rank: .genus, name: "Ardea"))
        XCTAssertEqual(BestSpeciesVariety.key(evidence(.family, "Ardeidae")), BestSpeciesKey(rank: .family, name: "Ardeidae"))
        XCTAssertNil(BestSpeciesVariety.key(evidence(.order, "Pelecaniformes")), "an order says too little")
        XCTAssertNil(BestSpeciesVariety.key(evidence(nil, nil)))
        XCTAssertNil(BestSpeciesVariety.key(evidence(.species, " ")))
        XCTAssertNotEqual(BestSpeciesKey(rank: .genus, name: "Ardea"), BestSpeciesKey(rank: .species, name: "Ardea"))
    }

    func testCandidatesTakeTheBurstsClearestStoredResult() {
        var plain = FrameAnalysis()
        plain.subjectMethod = .foregroundMask
        var identified = plain
        identified.species = evidence(.genus, "Ardea")
        var older = plain
        older.species = evidence(.species, "Ardea alba", model: "an-older-model")
        let rank = FrameRank(score: 1, relativeSharpness: 1, sharpnessRank: 1, suggestion: .best)
        let groups = [BestGroup(frameIDs: [id("a"), id("b")], bestID: id("a"), isSimilarShots: false, ranks: [id("a"): rank, id("b"): rank]),
                      BestGroup(frameIDs: [id("c")], bestID: id("c"), isSimilarShots: false, ranks: [id("c"): rank])]
        let analyses = [id("a"): plain, id("b"): identified, id("c"): older]
        let on = BestOfDay.candidates(groups: groups, analyses: analyses, users: [:], dates: [:],
                                      assessors: [OnDeviceSignalsAssessor()], config: CullConfig())
        XCTAssertEqual(on.candidates.first { $0.id == id("a") }?.species, BestSpeciesKey(rank: .genus, name: "Ardea"),
                       "the result stored on another frame of the burst counts")
        XCTAssertNil(on.candidates.first { $0.id == id("c") }?.species, "a result of another model is ignored")
        let off = BestOfDay.candidates(groups: groups, analyses: analyses, users: [:], dates: [:],
                                       assessors: [OnDeviceSignalsAssessor()], config: CullConfig(), species: false)
        XCTAssertTrue(off.candidates.allSatisfy { $0.species == nil }, "species identification off: no species")
    }

    // MARK: Reason

    func testReasonSaysOnlyGoodPhotoOfThisSpecies() {
        func candidate(_ name: String, _ key: BestSpeciesKey?, hours: Double) -> BestCandidate {
            var candidate = BestCandidate(id: id(name), time: t0.addingTimeInterval(hours * 3600), featurePrint: nil,
                                          assessment: BestAssessment(), user: BestUserState())
            candidate.species = key
            return candidate
        }
        let heron = BestSpeciesKey(rank: .species, name: "Ardea herodias")
        let list = [candidate("lone", heron, hours: 0),
                    candidate("genus", BestSpeciesKey(rank: .genus, name: "Egretta"), hours: 0.1),
                    candidate("twin1", BestSpeciesKey(rank: .species, name: "Ardea alba"), hours: 0.2),
                    candidate("twin2", BestSpeciesKey(rank: .species, name: "Ardea alba"), hours: 0.3),
                    candidate("plain", nil, hours: 0.4)]
        let reasons = Dictionary(uniqueKeysWithValues: BestOfDay.run(list, settings: settings(length: 10)).suggestions.map { ($0.id.rawValue, $0.reason) })
        XCTAssertTrue(reasons["lone"]?.contains("Only good photo of this species that day.") == true, reasons["lone"] ?? "")
        XCTAssertTrue(reasons["genus"]?.contains("Only good photo of this genus that day.") == true, reasons["genus"] ?? "")
        XCTAssertFalse(reasons["twin1"]?.contains("Only good photo") ?? true)
        XCTAssertFalse(reasons["plain"]?.contains("Only good photo") ?? true)
    }

    // MARK: No species evidence: exactly as before

    /// Golden output of the selector before species variety existed (origin/main b08072d), for seeded random
    /// days with people, look-alikes, cameras, videos, favorites, blinks and undated photos. The same generator
    /// was run against the old and the new selector over 900 such days with identical output.
    func testNoSpeciesEvidenceSelectionIsUnchanged() {
        let golden = [
            "1 20 p030,p015,p008,p022,p004,p026,p027,p009,p010,p016,p005,p020,p023,p029,p011,p028,p019,p025,p002,p012,p014,p021 Only 7 people photos scored well enough; the rest are scenery and wildlife. p008:p000;p015:p007;p022:p017;p023:p006,p003;p030:p001,p013 10 7 13 0",
            "1 40 p030,p015,p008,p022,p004,p026,p027,p009,p010,p016,p005,p020,p023,p029,p011,p028,p019,p002,p025,p012,p014,p018,p024,p017,p021 Only 16 photos without people scored well enough; the rest show people.|23 of 40 places filled: 6 more look too much like photos already in the list. p008:p000;p015:p007;p023:p006,p003;p030:p001,p013 20 7 16 0",
            "2 20 p015,p022,p016,p012,p017,p002,p013,p011,p000,p028,p031,p029,p004,p007,p025,p005,p027,p021,p030,p008,p024,p003 Only 5 people photos scored well enough; the rest are scenery and wildlife. p000:p009;p005:p006;p012:p014,p019;p015:p023,p001;p027:p026;p029:p010;p031:p018,p020 10 5 15 2",
            "2 40 p015,p022,p016,p012,p017,p002,p013,p011,p000,p028,p031,p029,p004,p025,p007,p005,p026,p030,p024,p008,p021,p003 Only 5 people photos scored well enough; the rest are scenery and wildlife.|20 of 40 places filled: 10 more look too much like photos already in the list. p000:p009;p005:p006;p012:p014,p019;p015:p023,p001;p026:p027;p029:p010;p031:p018,p020 20 5 15 2",
            "3 20 p015,p000,p029,p001,p013,p014,p032,p030,p026,p020,p022,p031,p003,p023,p010,p017,p002,p025,p012,p006,p009 Only 6 people photos scored well enough; the rest are scenery and wildlife. p000:p027;p010:p021;p013:p018,p008,p024;p015:p016;p017:p004;p023:p028;p025:p005,p007;p026:p011;p030:p019 10 6 14 1",
            "3 40 p015,p000,p029,p001,p013,p014,p032,p030,p026,p020,p022,p031,p003,p023,p010,p017,p002,p012,p025,p006,p009 Only 6 people photos scored well enough; the rest are scenery and wildlife.|20 of 40 places filled: 12 more look too much like photos already in the list. p000:p027;p010:p021;p013:p018,p008,p024;p015:p016;p017:p004;p023:p028;p025:p005,p007;p026:p011;p030:p019 20 6 14 1",
            "4 20 p006,p030,p032,p022,p005,p008,p015,p001,p024,p013,p009,p021,p003,p033,p029,p023,p016,p012,p031,p002,p014 Only 6 people photos scored well enough; the rest are scenery and wildlife. p003:p025,p000;p006:p026,p019;p012:p011;p013:p027,p007;p015:p017;p016:p020;p022:p010 10 6 14 2",
            "4 40 p006,p030,p032,p022,p005,p008,p015,p001,p024,p013,p021,p009,p023,p003,p033,p029,p031,p012,p016,p028,p018,p014,p002,p011,p004,p020 Only 7 people photos scored well enough; the rest are scenery and wildlife.|25 of 40 places filled: 8 more look too much like photos already in the list. p003:p025,p000;p006:p026,p019;p013:p027,p007;p015:p017;p022:p010 20 7 18 3"
        ]
        var lines: [String] = []
        for seed in UInt64(1)...UInt64(4) {
            for length in [20, 40] {
                var settings = BestOfDaySettings()
                settings.listLength = length
                settings.peopleShareFloor = seed % 3 == 0 ? 0.3 : 0
                settings.spreadPenalty = seed % 2 == 0 ? 0.05 : 0
                let day = Self.seededDay(seed: seed, count: 30 + Int(seed % 50), t0: t0)
                XCTAssertTrue(day.allSatisfy { $0.candidate.species == nil })
                let selection = BestSelector.select(day, settings: settings, calendar: utc)
                let held = selection.heldBack.keys.sorted().map { key in
                    "\(key.rawValue):\(selection.heldBack[key]!.map(\.rawValue).joined(separator: ","))"
                }.joined(separator: ";")
                let parts: [String] = ["\(seed)", "\(length)", selection.picks.map(\.id.rawValue).joined(separator: ","),
                                       selection.notes.joined(separator: "|"), held, "\(selection.peopleTarget)",
                                       "\(selection.peoplePicked)", "\(selection.othersPicked)", "\(selection.videosPicked)"]
                lines.append(parts.joined(separator: " "))
            }
        }
        XCTAssertEqual(lines.count, golden.count)
        for (line, expected) in zip(lines, golden) { XCTAssertEqual(line, expected) }
        // And the reasons: no species sentence anywhere without evidence.
        let day = Self.seededDay(seed: 7, count: 40, t0: t0).map(\.candidate)
        XCTAssertFalse(BestOfDay.run(day, settings: settings(length: 20)).suggestions.contains { $0.reason.contains("Only good photo") })
    }

    /// A seeded random day (a fixed linear congruential generator; the draw order must not change, the golden
    /// lines depend on it).
    private static func seededDay(seed: UInt64, count: Int, t0: Date) -> [BestScored] {
        var state = seed
        func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(UInt64(1) << 53)
        }
        func print(_ axis: Int, _ mix: Float) -> Data {
            var values = [Float](repeating: 0, count: 16)
            values[axis % 16] = 1
            values[(axis + 1) % 16] = mix
            return FeaturePrintMath.quantize(values)
        }
        var result: [BestScored] = []
        for index in 0..<count {
            let time: Date? = next() < 0.1 ? nil : t0.addingTimeInterval(next() * 3 * 86400)
            let featurePrint: Data? = next() < 0.2 ? nil : print(Int(next() * 12), Float(next() * 0.5))
            var candidate = BestCandidate(id: CullContentID(rawValue: String(format: "p%03d", index)), time: time,
                                          featurePrint: featurePrint, assessment: BestAssessment(), user: BestUserState())
            candidate.isPeople = next() < 0.35
            candidate.kind = next() < 0.08 ? .video : .photo
            candidate.camera = next() < 0.3 ? nil : (next() < 0.5 ? "A" : "B")
            candidate.user.favorite = next() < 0.05
            candidate.assessment.facts.blink = candidate.isPeople && next() < 0.2
            candidate.assessment.facts.eyesOpen = candidate.isPeople ? next() < 0.7 : nil
            let score = (next() * 1000).rounded() / 1000
            let bonus = next() < 0.1 ? 0.05 : 0
            result.append(BestScored(candidate: candidate, normalised: [:], score: score, peopleBonus: bonus))
        }
        return result
    }
}
