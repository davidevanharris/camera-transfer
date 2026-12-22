import XCTest
import Photos
@testable import CameraTransfer

// Library Tools: synthetic records and feature prints only (no real library, names or places).

private let t2024: Int64 = 1_717_243_200          // 2024-06-01 12:00:00 UTC
private let newYear2025: Int64 = 1_735_689_600    // 2025-01-01 00:00:00 UTC

private func photo(_ id: String, at created: Int64?, w: Int = 4000, h: Int = 3000, bytes: Int64 = 5_000_000,
                   name: String? = nil, raw: String? = nil, mainIsRAW: Bool = false, favorite: Bool = false,
                   edited: Bool = false, hidden: Bool = false, shared: Bool = false, location: Bool = false) -> LTAsset {
    LTAsset(id: id, kind: .photo, created: created, width: w, height: h, favorite: favorite, hidden: hidden, edited: edited,
            shared: shared, hasLocation: location, name: name, rawName: raw, mainIsRAW: mainIsRAW, bytes: bytes)
}

private func video(_ id: String, at created: Int64?, location: Bool = false) -> LTAsset {
    LTAsset(id: id, kind: .video, created: created, width: 1920, height: 1080, duration: 12, hasLocation: location,
            name: "\(id).MOV", bytes: 40_000_000)
}

/// Deterministic pseudo-random unit-ish vector; `noise` adds a second vector of that relative size.
private func makePrint(_ seed: UInt64, noise: Float = 0, noiseSeed: UInt64 = 99) -> Data {
    func values(_ seed: UInt64) -> [Float] {
        var state = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return (0..<768).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(Int64(bitPattern: state >> 11) % 2001) / 1000 - 1
        }
    }
    let base = values(seed)
    let extra = values(noiseSeed &+ seed &* 31)
    return FeaturePrintMath.quantize(zip(base, extra).map { $0 + noise * $1 })
}

final class LibraryToolsDuplicateTests: XCTestCase {
    var settings = LTDuplicateSettings()

    override func setUp() {
        super.setUp()
        settings = LTDuplicateSettings()
        settings.timeZone = TimeZone(identifier: "UTC")!
    }

    func testSyntheticPrintsBehave() throws {
        let a = makePrint(1)
        XCTAssertEqual(try XCTUnwrap(FeaturePrintMath.distance(a, makePrint(1))), 0, accuracy: 1e-3)
        XCTAssertLessThan(try XCTUnwrap(FeaturePrintMath.distance(a, makePrint(1, noise: 0.1))), 0.25)
        XCTAssertGreaterThan(try XCTUnwrap(FeaturePrintMath.distance(a, makePrint(2))), 1.0)
    }

    func testExactDuplicatesNeedSamePixelsSecondAndSize() {
        let items = [photo("a", at: t2024), photo("b", at: t2024), photo("c", at: t2024, bytes: 4_000_000),
                     photo("d", at: t2024 + 1), photo("e", at: t2024, w: 3000, h: 2000)]
        let groups = LTDuplicateFinder.exactGroups(items, prints: [:], settings: settings)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(Set(groups[0].members), ["a", "b"])
        XCTAssertEqual(groups[0].kind, .exact)
        XCTAssertEqual(groups[0].suggested.count, 1)
        XCTAssertEqual(groups[0].bytesFreed, 5_000_000)
    }

    func testExactWithoutSizesUsesPrints() {
        let items = [photo("a", at: t2024, bytes: 0), photo("b", at: t2024, bytes: 0), photo("c", at: t2024, bytes: 0)]
        let prints = ["a": makePrint(5), "b": makePrint(5), "c": makePrint(6)]
        let groups = LTDuplicateFinder.exactGroups(items, prints: prints, settings: settings)
        XCTAssertEqual(groups.map { Set($0.members) }, [["a", "b"]])
        // Without prints and sizes nothing can be confirmed.
        XCTAssertTrue(LTDuplicateFinder.exactGroups(items, prints: [:], settings: settings).isEmpty)
    }

    func testKeeperOrderResolutionThenRawThenEditedThenFavorite() {
        let small = photo("small", at: t2024, w: 2000, h: 1500, raw: "X.ARW", edited: true)
        let big = photo("big", at: t2024, w: 6000, h: 4000)
        XCTAssertEqual(LTDuplicateFinder.keeper([small, big])?.id, "big")
        let plain = photo("plain", at: t2024)
        let withRAW = photo("raw", at: t2024, raw: "IMG_1.ARW")
        let edited = photo("edited", at: t2024, edited: true)
        let favorite = photo("fav", at: t2024, favorite: true)
        XCTAssertEqual(LTDuplicateFinder.keeper([plain, edited, withRAW, favorite])?.id, "raw")
        XCTAssertEqual(LTDuplicateFinder.keeper([plain, favorite, edited])?.id, "edited")
        XCTAssertEqual(LTDuplicateFinder.keeper([plain, favorite])?.id, "fav")
        XCTAssertEqual(LTDuplicateFinder.keeperReason(big, others: [small]), "largest in group (6000 \u{00D7} 4000)")
        XCTAssertEqual(LTDuplicateFinder.keeperReason(withRAW, others: [plain]), "has the RAW")
    }

    func testProtectedItemsAreNeverSuggested() throws {
        let members = [photo("keep", at: t2024, w: 6000, h: 4000), photo("fav", at: t2024, favorite: true),
                       photo("edit", at: t2024, edited: true), photo("hid", at: t2024, hidden: true),
                       photo("shr", at: t2024, shared: true), photo("plain", at: t2024)]
        let group = try XCTUnwrap(LTDuplicateFinder.makeGroup(.lookAlike, members: members))
        XCTAssertEqual(group.keeper, "keep")
        XCTAssertEqual(group.suggested, ["plain"])
        XCTAssertEqual(Set(group.protected.keys), ["fav", "edit", "hid", "shr"])
        XCTAssertEqual(group.protected["edit"], [.edited])
        XCTAssertNil(LTDuplicateFinder.makeGroup(.exact, members: [members[0]]))
    }

    func testLookAlikesWithinTheWindowOnly() {
        settings.window = 300
        let items = [photo("a", at: t2024), photo("b", at: t2024 + 60), photo("c", at: t2024 + 200),
                     photo("far", at: t2024 + 4000), photo("other", at: t2024 + 30)]
        let prints = ["a": makePrint(1), "b": makePrint(1, noise: 0.08), "c": makePrint(1, noise: 0.08, noiseSeed: 7),
                      "far": makePrint(1, noise: 0.05), "other": makePrint(2)]
        let groups = LTDuplicateFinder.find(items, prints: prints, settings: settings)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(Set(groups[0].members), ["a", "b", "c"])
        XCTAssertEqual(groups[0].kind, .lookAlike)
    }

    func testNeverAcrossYearsByDefault() {
        settings.window = 600
        let items = [photo("old", at: newYear2025 - 60), photo("new", at: newYear2025 + 60)]
        let prints = ["old": makePrint(3), "new": makePrint(3, noise: 0.05)]
        XCTAssertTrue(LTDuplicateFinder.find(items, prints: prints, settings: settings).isEmpty)
        settings.acrossYears = true
        XCTAssertEqual(LTDuplicateFinder.find(items, prints: prints, settings: settings).count, 1)
    }

    func testExactCopiesAreNotAlsoLookAlikes() {
        let items = [photo("a", at: t2024), photo("b", at: t2024), photo("c", at: t2024 + 20)]
        let prints = ["a": makePrint(4), "b": makePrint(4), "c": makePrint(4, noise: 0.05)]
        let groups = LTDuplicateFinder.find(items, prints: prints, settings: settings)
        XCTAssertEqual(groups.filter { $0.kind == .exact }.count, 1)
        let alike = groups.filter { $0.kind == .lookAlike }
        XCTAssertEqual(alike.count, 1)
        // The exact group's keeper stands in for both copies.
        XCTAssertEqual(alike.first?.members.count, 2)
    }

    func testChoosingADifferentKeeper() throws {
        let members = [photo("big", at: t2024, w: 6000, h: 4000), photo("mid", at: t2024 + 5), photo("fav", at: t2024 + 9, favorite: true)]
        let suggested = try XCTUnwrap(LTDuplicateFinder.makeGroup(.lookAlike, members: members))
        XCTAssertEqual(suggested.members.first, "big", "keeper first")
        XCTAssertTrue(LTDuplicateFinder.keeperLine(suggested).hasPrefix("Suggested: largest in group (6000 \u{00D7} 4000). Judged from file details"))
        let chosen = try XCTUnwrap(LTDuplicateFinder.makeGroup(.lookAlike, members: members, keeperID: "mid"))
        XCTAssertEqual(chosen.keeper, "mid")
        XCTAssertEqual(chosen.members.first, "mid")
        XCTAssertTrue(chosen.keeperChosen)
        XCTAssertEqual(chosen.suggested, ["big"], "the favorite is still never suggested")
        XCTAssertEqual(LTDuplicateFinder.keeperLine(chosen), "You chose a different photo to suggest.")
        XCTAssertEqual(LTDuplicateFinder.otherWord(members[1], keeper: members[0], kind: .lookAlike), "Lower resolution")
        XCTAssertEqual(LTDuplicateFinder.otherWord(members[2], keeper: members[0], kind: .lookAlike), "Kept: Favorite")
        XCTAssertEqual(suggested.countLine, "3 similar \u{00B7} \(LTFormat.bytes(15_000_000))")
    }

    func testReviewCountsOnlyYourDecisions() throws {
        let a = try XCTUnwrap(LTDuplicateFinder.makeGroup(.lookAlike, members: [photo("a1", at: t2024, w: 6000, h: 4000),
                                                                              photo("a2", at: t2024 + 3), photo("a3", at: t2024 + 6, favorite: true)]))
        let b = try XCTUnwrap(LTDuplicateFinder.makeGroup(.lookAlike, members: [photo("b1", at: t2024 + 900, w: 6000, h: 4000),
                                                                              photo("b2", at: t2024 + 905)]))
        var review = LTSimilarReview()
        XCTAssertEqual(review.mainButton([a, b], albumTitle: LTAlbums.review), "Review 2 Groups", "no accept-all on the main button")
        XCTAssertEqual(review.header(a), "3 photos \u{00B7} \(LTFormat.bytes(15_000_000))")
        XCTAssertTrue(review.line(a).hasPrefix("Suggested: "))
        review.set(.keep, for: "a1")
        review.set(.reject, for: "a2")
        XCTAssertEqual(review.header(a), "1 kept \u{00B7} 1 rejected \u{00B7} 1 undecided")
        XCTAssertEqual(review.mainButton([a, b], albumTitle: LTAlbums.review), "Add 1 to Review Album")
        review.set(.keep, for: "a3")
        XCTAssertTrue(review.isReviewed(a))
        XCTAssertEqual(review.line(a), "Your choice matches the suggestion.", "the protected favorite does not count against it")
        XCTAssertEqual(review.progress([a, b]), "Reviewed 1 of 2 groups \u{00B7} 1 rejected")
        XCTAssertEqual(review.nextGroup([a, b])?.id, b.id)
        review.set(.keep, for: "a2")
        XCTAssertEqual(review.line(a), "You kept 3.")
        XCTAssertEqual(review.mainButton([a, b], albumTitle: LTAlbums.review), "Review 1 Group")
        // Accept Suggestions (from More) fills only undecided groups and never rejects a protected photo.
        review.acceptSuggestions([a, b])
        XCTAssertEqual(review.decision("a2"), .keep, "your decision stays")
        XCTAssertEqual(review.decision("b1"), .keep)
        XCTAssertEqual(review.decision("b2"), .reject)
        XCTAssertEqual(review.rejected([a, b]), ["b2"])
        review.set(.undecided, for: "b2")
        XCTAssertNil(review.decisions["b2"])
    }

    func testSummaryHonoursLeftOutItems() throws {
        let group = try XCTUnwrap(LTDuplicateFinder.makeGroup(.exact, members: [photo("k", at: t2024, w: 5000, h: 4000),
                                                                                 photo("x", at: t2024), photo("y", at: t2024)]))
        XCTAssertEqual(LTDuplicateSummary([group]).bytes, 10_000_000)
        let summary = LTDuplicateSummary([group], excluded: ["x"])
        XCTAssertEqual(summary.suggested, 1)
        XCTAssertEqual(summary.bytes, 5_000_000)
    }

    func testScanOverTheStoreStreamsMonthByMonth() throws {
        let store = LTIndexStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("lt-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        var manifest = LTIndexStore.Manifest()
        // Two look-alikes either side of a month boundary (same year), and a pair across New Year.
        let endOfMay: Int64 = 1_717_199_970  // 2024-05-31 23:59:30 UTC
        let items = [photo("m1", at: endOfMay), photo("m2", at: endOfMay + 60),
                     photo("y1", at: newYear2025 - 30), photo("y2", at: newYear2025 + 30)]
        store.insert(items, manifest: &manifest)
        manifest.complete = true
        store.saveManifest(manifest)
        XCTAssertEqual(store.manifest().months, ["2024-05", "2024-06", "2024-12", "2025-01"])
        store.savePrints(["m1": makePrint(8)], month: "2024-05")
        store.savePrints(["m2": makePrint(8, noise: 0.05)], month: "2024-06")
        store.savePrints(["y1": makePrint(9)], month: "2024-12")
        store.savePrints(["y2": makePrint(9, noise: 0.05)], month: "2025-01")
        let outcome = try LTDuplicateScan.run(scope: .whole, settings: settings, store: store)
        XCTAssertEqual(outcome.groups.map { Set($0.members) }, [["m1", "m2"]])
        XCTAssertEqual(outcome.compared, 4)
        XCTAssertNotNil(outcome.assets["m1"])
        // A date range leaves the rest out.
        let june = LTScope.range(1_717_200_000...1_719_791_999)
        XCTAssertTrue(try LTDuplicateScan.run(scope: june, settings: settings, store: store).groups.isEmpty)
    }
}

final class LibraryToolsHealthTests: XCTestCase {
    func testSplitPairNeedsNameTimeAndCamera() {
        let raw = photo("r", at: t2024, name: "P1010001.ORF", raw: "P1010001.ORF", mainIsRAW: true)
        let jpeg = photo("j", at: t2024 + 1, name: "P1010001.JPG")
        XCTAssertTrue(LTHealthRules.isSplitPair(raw: raw, other: jpeg))
        XCTAssertTrue(LTHealthRules.isSplitPair(raw: raw, other: jpeg, rawCamera: "OM-3", otherCamera: "OM-3 "))
        XCTAssertFalse(LTHealthRules.isSplitPair(raw: raw, other: jpeg, rawCamera: "OM-3", otherCamera: "GR IV"))
        XCTAssertFalse(LTHealthRules.isSplitPair(raw: raw, other: photo("j2", at: t2024 + 30, name: "P1010001.JPG")))
        XCTAssertFalse(LTHealthRules.isSplitPair(raw: raw, other: photo("j3", at: t2024, name: "P1010002.JPG")))
        // A JPEG that already carries a RAW is a proper pair, not a split one.
        XCTAssertFalse(LTHealthRules.isSplitPair(raw: raw, other: photo("j4", at: t2024, name: "P1010001.JPG", raw: "P1010001.ORF")))
    }

    func testRawWithoutJPEGAndSplitPairsAreSeparateLists() {
        var accumulator = LTHealthAccumulator(now: t2024 + 86_400 * 30)
        accumulator.add(month: [
            photo("lonely", at: t2024, name: "R0000001.DNG", raw: "R0000001.DNG", mainIsRAW: true),
            photo("splitRAW", at: t2024 + 100, name: "DSC00002.ARW", raw: "DSC00002.ARW", mainIsRAW: true),
            photo("splitJPG", at: t2024 + 100, name: "DSC00002.JPG"),
            photo("pair", at: t2024 + 200, name: "DSC00003.JPG", raw: "DSC00003.ARW"),
            photo("proraw", at: t2024 + 300, name: "IMG_0004.DNG", raw: "IMG_0004.DNG", mainIsRAW: true)
        ])
        var report = accumulator.report()
        XCTAssertEqual(report.items(.rawWithoutJPEG).map(\.id), ["lonely"])
        XCTAssertEqual(report.items(.splitPairs).map(\.assetIDs), [["splitRAW", "splitJPG"]])
        // Different cameras: not a split pair after all, and the RAW stands alone.
        report = accumulator.report(cameras: ["splitRAW": "ILCE-7CR", "splitJPG": "RICOH GR IV"])
        XCTAssertTrue(report.items(.splitPairs).isEmpty)
        XCTAssertEqual(Set(report.items(.rawWithoutJPEG).map(\.id)), ["lonely", "splitRAW"])
    }

    func testDateChecks() {
        let now: Int64 = t2024
        XCTAssertEqual(LTHealthRules.dateProblem(nil, now: now), .missing)
        XCTAssertEqual(LTHealthRules.dateProblem(0, now: now), .epoch)
        XCTAssertEqual(LTHealthRules.dateProblem(3_600 * 5, now: now), .epoch)
        XCTAssertEqual(LTHealthRules.dateProblem(946_684_800 + 3_600, now: now), .cameraDefault)
        XCTAssertEqual(LTHealthRules.dateProblem(315_532_800 - 7_200, now: now), .cameraDefault)
        XCTAssertEqual(LTHealthRules.dateProblem(now + 86_400 * 3, now: now), .future)
        XCTAssertEqual(LTHealthRules.dateProblem(-6_000_000_000, now: now), .beforePhotography)
        XCTAssertNil(LTHealthRules.dateProblem(now - 86_400, now: now))
        XCTAssertNil(LTHealthRules.dateProblem(-500_000_000, now: now), "an old scan from 1954 is plausible")
        XCTAssertNil(LTHealthRules.dateProblem(now + 3_600, now: now), "clock drift of an hour is fine")
    }

    func testVideosWithoutLocationOnlyWhenNeighboursHaveOne() {
        let items = [photo("p1", at: t2024, location: true), video("v1", at: t2024 + 600),
                     video("v2", at: t2024 + 20_000), photo("p2", at: t2024 + 40_000),
                     video("v3", at: t2024 + 41_000, location: true)]
        XCTAssertEqual(LTHealthRules.videosMissingLocation(items, window: 1800), ["v1"])
        // Across a month boundary the previous month's last items count as neighbours.
        var accumulator = LTHealthAccumulator(now: t2024 + 86_400 * 60)
        accumulator.add(month: [photo("before", at: t2024 - 100, location: true)])
        accumulator.add(month: [video("after", at: t2024 + 100)])
        XCTAssertEqual(accumulator.report().items(.videosWithoutLocation).map(\.id), ["after"])
    }

    func testWordingFromTheData() {
        XCTAssertEqual(LTHealthCategory.badDates.title(9), "9 photos with a possible date error")
        XCTAssertEqual(LTHealthCategory.onlyInApp.title(1), "1 item not yet in Photos")
        let items = [LTHealthItem(id: "a", assetIDs: ["a"], detail: LTDateProblem.missing.label, created: nil),
                     LTHealthItem(id: "b", assetIDs: ["b"], detail: LTDateProblem.future.label, created: t2024),
                     LTHealthItem(id: "c", assetIDs: ["c"], detail: LTDateProblem.future.label, created: t2024)]
        XCTAssertEqual(LTHealthCategory.badDates.explanation(items),
                       "3 photos have a date that may be wrong: 2 dated in the future; 1 with no date. Judged from the date Photos shows.")
        for category in LTHealthCategory.allCases {
            XCTAssertLessThan(category.screenTitle.count, 15, category.screenTitle)
            XCTAssertFalse(category.fixInPhotos.contains("never"), "no absolute promises: \(category.rawValue)")
        }
        XCTAssertNil(LTHealthCategory.onlyInApp.albumTitle)
        XCTAssertEqual(LTHealthCategory.badDates.group, .actionNeeded)
        XCTAssertEqual(LTHealthCategory.splitPairs.group, .suggestions)
    }

    func testSharedAlbumItemsAreNotListed() {
        var accumulator = LTHealthAccumulator(now: t2024)
        accumulator.add(month: [photo("s", at: nil, shared: true), photo("mine", at: nil)])
        XCTAssertEqual(accumulator.report().items(.badDates).map(\.id), ["mine"])
    }
}

final class LibraryToolsSubjectTests: XCTestCase {
    private func evidence(_ kind: SubjectKind, _ confidence: Double, _ labels: [(String, Double)] = []) -> SubjectKindEvidence {
        SubjectKindEvidence(kind: kind, confidence: confidence, source: .classifier,
                            labels: labels.map { SubjectLabel(identifier: $0.0, confidence: $0.1) })
    }

    func testMapping() {
        XCTAssertEqual(LTSubjectClassifier.decide(evidence(.animal, 0.8, [("bird", 0.8), ("animal", 0.9)])).subject, .birds)
        XCTAssertEqual(LTSubjectClassifier.decide(evidence(.animal, 0.8, [("mammal", 0.8), ("deer", 0.7)])).subject, .otherAnimals)
        XCTAssertEqual(LTSubjectClassifier.decide(evidence(.animal, 0.7, [("insect", 0.7), ("butterfly", 0.6)])).subject, .macro)
        XCTAssertEqual(LTSubjectClassifier.decide(evidence(.plant, 0.6, [("flower", 0.6)])).subject, .plantsFungi)
        XCTAssertEqual(LTSubjectClassifier.decide(evidence(.plant, 0.6, [("flower", 0.6), ("macro_photography", 0.5)])).subject, .macro)
        XCTAssertEqual(LTSubjectClassifier.decide(evidence(.unknown, 0.2, [("mushroom", 0.6)])).subject, .plantsFungi)
        XCTAssertEqual(LTSubjectClassifier.decide(evidence(.person, 0.9)).subject, .people)
        XCTAssertEqual(LTSubjectClassifier.decide(evidence(.landscape, 0.7)).subject, .landscapes)
        XCTAssertEqual(LTSubjectClassifier.decide(evidence(.architecture, 0.7)).subject, .buildings)
        XCTAssertNil(LTSubjectClassifier.decide(evidence(.object, 0.9, [("food", 0.9)])).subject)
        for subject in LTSubject.allCases {
            XCTAssertTrue(subject.albumTitle.hasPrefix("Subjects \u{2013} "), subject.albumTitle)
        }
    }

    func testPlanUsesCertaintyAndCorrections() {
        let results: [String: LTSubjectResult] = [
            "sure": LTSubjectResult(subject: .birds, confidence: 0.9),
            "maybe": LTSubjectResult(subject: .birds, confidence: 0.55),
            "guess": LTSubjectResult(subject: .landscapes, confidence: 0.35),
            "none": LTSubjectResult(subject: nil, confidence: 0.2),
            "cloud": .unavailable,
            "moved": LTSubjectResult(subject: .people, confidence: 0.95)
        ]
        let corrections = ["moved": LTSubjectCorrection(subject: .otherAnimals, detected: .people),
                           "guess": LTSubjectCorrection(subject: nil, detected: .landscapes)]
        let confident = LTSubjectPlanner.plan(results: results, corrections: corrections, certainty: .confident)
        XCTAssertEqual(confident.entries[.birds]?.map(\.id), ["sure"])
        XCTAssertEqual(confident.entries[.otherAnimals]?.map(\.id), ["moved"])
        XCTAssertEqual(confident.entries[.otherAnimals]?.first?.corrected, true)
        XCTAssertEqual(confident.count(.people), 0)
        XCTAssertEqual(confident.count(.landscapes), 0)
        XCTAssertEqual(confident.unreadable, 1)
        XCTAssertEqual(confident.classified, 5)
        let likely = LTSubjectPlanner.plan(results: results, corrections: corrections, certainty: .likely)
        XCTAssertEqual(Set(likely.entries[.birds]?.map(\.id) ?? []), ["sure", "maybe"])
        let all = LTSubjectPlanner.plan(results: results, corrections: [:], certainty: .allGuesses)
        XCTAssertEqual(all.count(.landscapes), 1)
        XCTAssertEqual(all.averageConfidence(.birds) ?? 0, (0.9 + 0.55) / 2, accuracy: 1e-9)
    }
}

/// An in-memory Photos stand-in for album writes.
private final class FakeAlbumLibrary: LTAlbumWriting, @unchecked Sendable {
    struct Album {
        var title: String
        var folder: String?
        var members: [String] = []
    }
    var albums: [String: Album] = [:]
    var addCalls = 0

    func findAlbum(title: String, inFolder folder: String?) async -> String? {
        albums.first(where: { $0.value.title == title && $0.value.folder == folder })?.key
    }

    func createAlbum(title: String, inFolder folder: String?) async throws -> String {
        let id = "album-\(albums.count + 1)"
        albums[id] = Album(title: title, folder: folder)
        return id
    }

    func remove(_ identifiers: [String], fromAlbum albumID: String) async throws {
        let gone = Set(identifiers)
        albums[albumID]?.members.removeAll { gone.contains($0) }
    }

    var removedAlbums: [String] = []

    func removeAlbumIfEmpty(_ albumID: String) async throws -> Bool {
        guard let album = albums[albumID], album.members.isEmpty else { return false }
        albums[albumID] = nil
        removedAlbums.append(albumID)
        return true
    }

    func members(ofAlbum albumID: String, among identifiers: [String]) async -> Set<String> {
        Set(albums[albumID]?.members ?? []).intersection(identifiers)
    }

    func add(_ identifiers: [String], toAlbum albumID: String) async throws -> [String] {
        addCalls += 1
        albums[albumID]?.members.append(contentsOf: identifiers)
        return identifiers
    }
}

final class LibraryToolsAlbumTests: XCTestCase {
    func testAddingTwiceNeverDuplicates() async throws {
        let library = FakeAlbumLibrary()
        let ids = (0..<1000).map { "asset-\($0)" }
        let first = try await LTAlbumAdder.add(ids + ["asset-1"], toAlbumTitled: LTSubject.birds.albumTitle,
                                               inFolder: LTSubject.folderTitle, writer: library, chunkSize: 300)
        XCTAssertEqual(first.added, 1000)
        XCTAssertEqual(first.alreadyThere, 0)
        let second = try await LTAlbumAdder.add(ids, toAlbumTitled: LTSubject.birds.albumTitle,
                                                inFolder: LTSubject.folderTitle, writer: library, chunkSize: 300)
        XCTAssertEqual(second.added, 0)
        XCTAssertEqual(second.alreadyThere, 1000)
        XCTAssertEqual(library.albums.count, 1)
        let album = try XCTUnwrap(library.albums.values.first)
        XCTAssertEqual(album.members.count, 1000)
        XCTAssertEqual(Set(album.members).count, 1000)
        XCTAssertEqual(album.folder, "Subjects")
        // A third run with a few new ones adds only those.
        let third = try await LTAlbumAdder.add(ids + ["new-1", "new-2"], toAlbumTitled: LTSubject.birds.albumTitle,
                                               inFolder: LTSubject.folderTitle, writer: library)
        XCTAssertEqual(third.added, 2)
        XCTAssertEqual(library.albums.values.first?.members.count, 1002)
    }

    func testUndoTakesOutOnlyWhatThisRunAdded() async throws {
        let library = FakeAlbumLibrary()
        _ = try await LTAlbumAdder.add(["old-1", "old-2"], toAlbumTitled: LTAlbums.review, writer: library)
        let run = try await LTAlbumAdder.add(["old-1", "new-1", "new-2"], toAlbumTitled: LTAlbums.review, writer: library)
        XCTAssertFalse(run.createdAlbum)
        XCTAssertEqual(run.addedIDs, ["new-1", "new-2"])
        XCTAssertEqual(LTUndoWording.message([run], subjects: false), "2 photos added to Review Album.")
        let removed = try await LTAlbumAdder.undo([run], writer: library)
        XCTAssertEqual(removed, 2)
        XCTAssertEqual(Set(library.albums.values.first?.members ?? []), ["old-1", "old-2"], "photos already in the album stay")
        let again = try await LTAlbumAdder.add(["old-1"], toAlbumTitled: LTAlbums.review, writer: library)
        XCTAssertEqual(LTUndoWording.message([again], subjects: false), "All 1 photo were in Review Album already.")
    }

    func testUndoRemovesTheAlbumItCreatedOnlyWhenEmpty() async throws {
        let library = FakeAlbumLibrary()
        let created = try await LTAlbumAdder.add(["a", "b"], toAlbumTitled: "New Album", writer: library)
        XCTAssertTrue(created.createdAlbum)
        _ = try await LTAlbumAdder.undo([created], writer: library)
        XCTAssertTrue(library.albums.isEmpty, "the empty album the add created is removed")

        // Someone put another item in the album after the add: it stays.
        let shared = try await LTAlbumAdder.add(["a"], toAlbumTitled: "Shared Album", writer: library)
        library.albums[try XCTUnwrap(shared.albumID)]?.members.append("other")
        _ = try await LTAlbumAdder.undo([shared], writer: library)
        XCTAssertEqual(library.albums[try XCTUnwrap(shared.albumID)]?.members, ["other"])

        // An album that existed before is never removed, also when the undo empties it.
        library.albums["existing"] = FakeAlbumLibrary.Album(title: "Existing", folder: nil)
        let into = try await LTAlbumAdder.add(["x"], toAlbumTitled: "Existing", writer: library)
        XCTAssertFalse(into.createdAlbum)
        _ = try await LTAlbumAdder.undo([into], writer: library)
        XCTAssertNotNil(library.albums["existing"])
        XCTAssertFalse(library.removedAlbums.contains("existing"))
    }

    func testUndoOfTwoRunsOnOneNewAlbumRemovesItAfterBoth() async throws {
        let library = FakeAlbumLibrary()
        let first = try await LTAlbumAdder.add(["a"], toAlbumTitled: "Two Runs", writer: library)
        let second = try await LTAlbumAdder.add(["b"], toAlbumTitled: "Two Runs", writer: library)
        XCTAssertFalse(second.createdAlbum)
        _ = try await LTAlbumAdder.undo([first, second], writer: library)
        XCTAssertTrue(library.albums.isEmpty)
    }

    func testSubjectAlbumWording() async throws {
        let library = FakeAlbumLibrary()
        let birds = try await LTAlbumAdder.add(["a", "b"], toAlbumTitled: LTSubject.birds.albumTitle, inFolder: LTSubject.folderTitle, writer: library)
        let plants = try await LTAlbumAdder.add(["c"], toAlbumTitled: LTSubject.plantsFungi.albumTitle, inFolder: LTSubject.folderTitle, writer: library)
        XCTAssertTrue(birds.createdAlbum)
        XCTAssertEqual(LTUndoWording.message([birds, plants], subjects: true), "3 photos added to 2 albums.")
        XCTAssertEqual(LTSubjectWording.destination(selected: false, title: "Animals", count: 5, destination: nil), "Not selected")
        XCTAssertEqual(LTSubjectWording.destination(selected: true, title: "Animals", count: 5, destination: nil), "New album")
        XCTAssertEqual(LTSubjectWording.destination(selected: true, title: "Animals", count: 124,
                                                    destination: LTSubjectDestination(exists: true, alreadyIn: 112)),
                       "Adds 12 to your album \u{201C}Animals\u{201D}; 112 are already in it")
        XCTAssertEqual(LTSubjectWording.confirmTitle(photos: 450, albums: 4), "Add 450 photos to 4 albums?")
        XCTAssertEqual(LTSubjectWording.confirmMessage(photos: 450, entries: 462),
                       "This changes album membership only: 462 album entries for 450 photos. No photo is moved, edited or deleted. You can undo it.")
    }

    func testNothingToAddCreatesNoAlbum() async throws {
        let library = FakeAlbumLibrary()
        let result = try await LTAlbumAdder.add([], toAlbumTitled: LTAlbums.review, writer: library)
        XCTAssertEqual(result.added, 0)
        XCTAssertTrue(library.albums.isEmpty)
    }

    func testCancelStopsBetweenChunks() async {
        let library = FakeAlbumLibrary()
        var calls = 0
        do {
            _ = try await LTAlbumAdder.add((0..<10).map { "a\($0)" }, toAlbumTitled: "T", writer: library, chunkSize: 2,
                                           isCancelled: { calls += 1; return calls > 2 })
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(library.albums.values.first?.members.count, 4)
    }
}

final class LibraryToolsStoreTests: XCTestCase {
    private func makeStore() -> LTIndexStore {
        LTIndexStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("lt-\(UUID().uuidString)"))
    }

    func testCompactRecordRoundTrip() throws {
        let record = photo("x", at: t2024, raw: "A.ARW", favorite: true, location: true)
        let data = try JSONEncoder().encode(record)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("\"x\":"), "hidden flag left out when false: \(text)")
        XCTAssertEqual(try JSONDecoder().decode(LTAsset.self, from: data), record)
    }

    func testInsertRemoveAndAnalysis() {
        let store = makeStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        var manifest = LTIndexStore.Manifest()
        store.insert([photo("a", at: t2024), photo("b", at: t2024 + 10), photo("c", at: nil)], manifest: &manifest)
        XCTAssertEqual(manifest.counts, ["2024-06": 2, "undated": 1])
        store.savePrints(["a": makePrint(1), "b": makePrint(2)], month: "2024-06")
        store.saveSubjects(["a": LTSubjectResult(subject: .birds, confidence: 0.8)], month: "2024-06")
        let removed = store.remove(["a"], dropAnalysisOf: ["a"], manifest: &manifest)
        XCTAssertEqual(removed.keys.sorted(), ["a"])
        XCTAssertEqual(store.assets("2024-06").map(\.id), ["b"])
        XCTAssertEqual(store.prints("2024-06").keys.sorted(), ["b"])
        XCTAssertTrue(store.subjects("2024-06").isEmpty)
        // Re-inserting an updated record replaces it.
        store.insert([photo("b", at: t2024 + 10, favorite: true)], manifest: &manifest)
        XCTAssertEqual(store.assets("2024-06").count, 1)
        XCTAssertEqual(store.assets("2024-06").first?.favorite, true)
        store.saveManifest(manifest)
        XCTAssertEqual(store.manifest().total, 2)
        store.saveCorrections(["b": LTSubjectCorrection(subject: .people, detected: nil)])
        store.reset()
        XCTAssertEqual(store.manifest().total, 0)
        XCTAssertEqual(store.corrections()["b"]?.subject, .people, "your corrections survive a rebuild")
    }

    func testMonthKeys() {
        XCTAssertEqual(LTShardKey.key(for: t2024), "2024-06")
        XCTAssertEqual(LTShardKey.key(for: nil), LTShardKey.undated)
        XCTAssertEqual(LTShardKey.key(for: newYear2025 - 1), "2024-12")
        XCTAssertEqual(LTShardKey.startOfNextMonth(after: "2024-12"), newYear2025)
        XCTAssertEqual(LTShardKey.sortedDated(["2025-01", "undated", "2023-11", "junk"]), ["2023-11", "2025-01"])
        XCTAssertTrue(LTShardKey.overlaps("2024-06", range: t2024...t2024))
        XCTAssertFalse(LTShardKey.overlaps("2024-07", range: t2024...t2024))
        XCTAssertTrue(LTShardKey.overlaps("2024-07", range: nil))
    }
}

final class LibraryToolsPacingTests: XCTestCase {
    func testTimeRemaining() {
        var estimator = LTETAEstimator()
        let start = Date(timeIntervalSince1970: 0)
        XCTAssertNil(estimator.update(done: 0, total: 1000, now: start))
        XCTAssertNil(estimator.update(done: 2, total: 1000, now: start.addingTimeInterval(1)), "too early")
        var seconds: TimeInterval?
        for step in 1...20 { seconds = estimator.update(done: step * 10, total: 1000, now: start.addingTimeInterval(Double(step))) }
        // 10 items a second, 800 left.
        XCTAssertEqual(seconds ?? 0, 80, accuracy: 5)
        XCTAssertEqual(LTETAEstimator.text(80), "About 1 min left")
        XCTAssertEqual(LTETAEstimator.text(20), "Less than a minute left")
        XCTAssertEqual(LTETAEstimator.text(7_800), "About 2 h 10 min left")
        XCTAssertNil(LTETAEstimator.text(nil))
    }

    func testPacerSlowsDownAndWaits() {
        XCTAssertEqual(LTPacer.decide(thermal: .nominal, lowPower: false), .proceed(pause: 0))
        if case .proceed(let pause) = LTPacer.decide(thermal: .nominal, lowPower: true) { XCTAssertGreaterThan(pause, 0) } else { XCTFail() }
        if case .wait = LTPacer.decide(thermal: .critical, lowPower: false) {} else { XCTFail("must wait when hot") }
        XCTAssertEqual(LTPacer.chunkSize(base: 16, thermal: .nominal, lowPower: false), 16)
        XCTAssertEqual(LTPacer.chunkSize(base: 16, thermal: .serious, lowPower: true), 4)
        XCTAssertEqual(LTPacer.chunkSize(base: 1, thermal: .serious, lowPower: true), 1)
        XCTAssertNil(LTPacer.note(thermal: .nominal, lowPower: false))
    }

    func testRunControlCancelAndPace() throws {
        let control = LTRunControl(report: { _ in })
        control.thermal = { .nominal }
        control.lowPower = { false }
        XCTAssertEqual(try control.pace(base: 16, title: "T", done: 0, total: 1), 16)
        control.cancel()
        XCTAssertThrowsError(try control.pace(base: 16, title: "T", done: 0, total: 1)) { XCTAssertTrue($0 is CancellationError) }
    }

    func testAccessWording() {
        XCTAssertNil(LTAccessWording.action(mode: .fullLibrary, status: .authorized))
        XCTAssertEqual(LTAccessWording.action(mode: .addOnly, status: .authorized), .enable("Turn On Full Library"))
        XCTAssertEqual(LTAccessWording.action(mode: .addOnly, status: .notDetermined), .enable("Allow Full Access"))
        XCTAssertEqual(LTAccessWording.action(mode: .fullLibrary, status: .limited), .openSettings("Open iOS Settings"))
        XCTAssertEqual(LTAccessWording.action(mode: .fullLibrary, status: .denied), .openSettings("Open iOS Settings"))
        let limited = LTAccessWording.message(mode: .fullLibrary, status: .limited, appName: "App")
        XCTAssertTrue(limited.contains("Limited Access"))
        XCTAssertTrue(LTAccessWording.message(mode: .addOnly, status: .authorized, appName: "App").contains("nothing is sent"))
    }
}
