import XCTest
@testable import CameraTransfer

/// Two simulated devices exchanging results documents: what arrives, what wins, what waits for photos, and
/// that nothing is ever deleted. Synthetic data; no Photos library (a fake one), no network.
final class ResultsSyncEngineTests: XCTestCase {
    private var devices: [SimulatedDevice] = []

    override func tearDown() {
        devices.forEach { $0.remove() }
        devices = []
        super.tearDown()
    }

    private func device(_ name: String, clock: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> SimulatedDevice {
        let made = SimulatedDevice(name, clock: clock)
        devices.append(made)
        return made
    }

    private let shot1 = ResultsSamples.file(1)
    private let shot2 = ResultsSamples.file(2)
    private let shot3 = ResultsSamples.file(3)

    func testMarksArriveOnTheOtherDeviceForPhotosItHas() {
        let phone = device("phone")
        let pad = device("pad")
        phone.mark(.keep, [shot1])
        phone.mark(.reject, [shot2])
        // The iPad has seen both files (analysed, not decided).
        pad.cache.store(ResultsSamples.analysis(), forKey: shot1.rawValue)
        pad.cache.store(ResultsSamples.analysis(), forKey: shot2.rawValue)

        let summary = pad.receive(phone.export())
        XCTAssertEqual(pad.decisions.decision(for: shot1), .keep)
        XCTAssertEqual(pad.decisions.decision(for: shot2), .reject)
        XCTAssertEqual(summary.decisions, 2)
        XCTAssertEqual(summary.waitingForPhotos, 0)
        XCTAssertTrue(summary.includesRejects)
        XCTAssertEqual(ResultsSyncWording.added(summary, locale: Locale(identifier: "en_US")),
                       "2 decisions added from your other device.")
    }

    func testOpeningTheSameFileTwiceAddsNothing() {
        let phone = device("phone")
        let pad = device("pad")
        phone.mark(.keep, [shot1])
        pad.cache.store(ResultsSamples.analysis(), forKey: shot1.rawValue)
        let document = phone.export()
        pad.receive(document)
        let again = pad.receive(document)
        XCTAssertTrue(again.addedNothing)
        XCTAssertEqual(ResultsSyncWording.importMessage(again), ResultsSyncWording.nothingNew)
    }

    func testANewerMarkWinsAndAnOlderOneDoesNot() {
        let phone = device("phone")
        let pad = device("pad")
        phone.mark(.keep, [shot1])
        pad.advance(60)
        pad.mark(.reject, [shot1])  // later
        pad.receive(phone.export())
        XCTAssertEqual(pad.decisions.decision(for: shot1), .reject, "the iPad's later mark stays")
        phone.receive(pad.export())
        XCTAssertEqual(phone.decisions.decision(for: shot1), .reject, "and wins on the iPhone too")
        XCTAssertEqual(phone.export().decisions, pad.export().decisions, "both devices end the same")
    }

    func testClockSkewAMarkMadeAfterSeeingAnotherIsNewerEvenWithASlowClock() {
        let phone = device("phone", clock: Date(timeIntervalSince1970: 1_800_000_000))
        // The iPad's clock is a day behind.
        let pad = device("pad", clock: Date(timeIntervalSince1970: 1_800_000_000 - 86_400))
        pad.cache.store(ResultsSamples.analysis(), forKey: shot1.rawValue)
        phone.mark(.keep, [shot1])
        pad.receive(phone.export())
        XCTAssertEqual(pad.decisions.decision(for: shot1), .keep)
        pad.mark(.reject, [shot1])  // changed on the iPad after seeing the iPhone's mark
        phone.receive(pad.export())
        XCTAssertEqual(phone.decisions.decision(for: shot1), .reject, "the change made later wins despite the slow clock")
    }

    func testUndecidedOnOneDeviceNeverClearsAMarkOnTheOther() {
        let phone = device("phone")
        let pad = device("pad")
        pad.cache.store(ResultsSamples.analysis(), forKey: shot1.rawValue)
        phone.mark(.keep, [shot1])
        pad.receive(phone.export())
        phone.advance(30)
        phone.mark(.undecided, [shot1])
        pad.receive(phone.export())
        XCTAssertEqual(pad.decisions.decision(for: shot1), .keep)
    }

    func testResultsForMissingPhotosWaitAndApplyWhenTheyArrive() {
        let phone = device("phone")
        let pad = device("pad")
        phone.mark(.reject, [shot3])
        phone.cache.store(ResultsSamples.analysis(sharpness: 0.77), forKey: shot3.rawValue)
        let summary = pad.receive(phone.export())
        XCTAssertEqual(summary.decisions, 1)
        XCTAssertEqual(summary.analyses, 1)
        XCTAssertEqual(summary.waitingForPhotos, 2)
        XCTAssertEqual(pad.decisions.count, 0, "nothing applied: the iPad does not have the photo")
        XCTAssertFalse(pad.inbox.isEmpty, "kept, silently")
        // The iPad's own document carries them on (another device may need them).
        XCTAssertEqual(pad.export().decisions.count, 1)

        // The card is opened on the iPad: the waiting results apply, without analysing again.
        let item = CullItem(id: shot3, name: "SAMPLE_0003", captureDate: ResultsSamples.captured, detectorForCacheKey: .builtIn)
        pad.engine.applyPending(to: [item])
        XCTAssertEqual(pad.decisions.decision(for: shot3), .reject)
        XCTAssertEqual(pad.cache.analysis(forKey: shot3.rawValue)?.subjectSharpness, 0.77)
        let partition = CullPipeline.partitionAll([item], cache: pad.cache)
        XCTAssertEqual(partition.cached.count, 1, "shown from the saved result")
        XCTAssertTrue(partition.remaining.isEmpty, "nothing to analyse again")
        XCTAssertTrue(pad.inbox.isEmpty)
    }

    func testAnAnalysisNeverReplacesOneThisDeviceHas() {
        let phone = device("phone")
        let pad = device("pad")
        phone.cache.store(ResultsSamples.analysis(sharpness: 0.1), forKey: shot1.rawValue)
        pad.cache.store(ResultsSamples.analysis(sharpness: 0.9), forKey: shot1.rawValue)
        pad.receive(phone.export())
        XCTAssertEqual(pad.cache.analysis(forKey: shot1.rawValue)?.subjectSharpness, 0.9)
    }

    func testAnAnalysisFromANewerAlgorithmWaitsInsteadOfFailing() {
        let pad = device("pad")
        let key = ResultsPhotoKey.file(shot1)!
        var future = ResultsDocument(device: "future-device")
        future.analyses[key] = ResultsAnalysisEntry(version: FrameAnalysis.currentVersion + 1, detector: "", by: "future-device",
                                                    json: #"{"somethingNew":true}"#)
        pad.mark(.keep, [shot1])
        pad.receive(future)
        XCTAssertNil(pad.cache.analysis(forKey: shot1.rawValue))
        XCTAssertEqual(pad.decisions.decision(for: shot1), .keep, "local data untouched")
        XCTAssertEqual(pad.export().analyses[key]?.version, FrameAnalysis.currentVersion + 1, "kept and carried on")
    }

    func testImportingNeverDeletesAMarkOrAResult() {
        let phone = device("phone")
        let pad = device("pad")
        let shots = (10..<40).map(ResultsSamples.file)
        pad.mark(.keep, Array(shots.prefix(15)))
        for shot in shots { pad.cache.store(ResultsSamples.analysis(), forKey: shot.rawValue) }
        let marksBefore = pad.decisions.snapshot()
        let resultsBefore = pad.cache.count
        phone.mark(.reject, Array(shots.suffix(20)))  // overlaps 5 of the iPad's keeps (older: they stay)
        pad.advance(10)
        pad.mark(.keep, Array(shots.prefix(15)))  // the iPad's marks are newer
        pad.receive(phone.export())
        let after = pad.decisions.snapshot()
        for (key, _) in marksBefore { XCTAssertNotNil(after[key], "no mark is removed") }
        XCTAssertGreaterThanOrEqual(pad.cache.count, resultsBefore)
        XCTAssertEqual(after.count, 30)
    }

    func testBestPhotosDayArrivesWithPicksMatchedByTheSharedIdentifier() {
        let phone = device("phone")
        let pad = device("pad")
        let day = BestDayKey(text: "2026-12-20")!
        phone.photos.shared = ["PHONE-1": "SHARED-1", "PHONE-2": "SHARED-2"]
        pad.photos.shared = ["PAD-1": "SHARED-1", "PAD-2": "SHARED-2"]
        pad.photos.byDay[day.text] = [("PAD-1", false), ("PAD-2", true)]
        phone.bestDays.saveRecord(BestDayRecord(day: day, ranAt: Date(timeIntervalSince1970: 1_800_000_000), analysisVersion: 7,
                                                photoCount: 80, picks: [CullContentID(rawValue: "P|PHONE-1"),
                                                                        CullContentID(rawValue: "V|PHONE-2")]),
                                  queue: BestDayQueue())
        let summary = pad.receive(phone.export())
        XCTAssertEqual(summary.bestDays, 1)
        let record = pad.bestDays.load().records.first
        XCTAssertEqual(record?.day, day)
        XCTAssertEqual(record?.picks.map(\.rawValue), ["P|PAD-1", "V|PAD-2"], "the iPad's own identifiers, best first")
        XCTAssertEqual(record?.photoCount, 80)
        // Sent back, it is the same day (no change on the iPhone).
        XCTAssertEqual(phone.receive(pad.export()).bestDays, 0)
    }

    func testPastCullAppearsOnlyWhereItsPhotosAre() {
        let phone = device("phone")
        let pad = device("pad")
        let day = BestDayKey(text: "2026-12-18")!
        phone.sessions.upsert(CullSessionRecord(id: CullSessionIdentity.photos(.day(day.date()), excludeFavorites: false),
                                                kind: .photos, photosScope: .day(day.date()), title: "Dec 18, 2026",
                                                firstDate: day.date(), lastDate: day.date(), photoCount: 120, burstsToReview: 9,
                                                analysisComplete: true, analysisVersion: 7, lastOpened: Date(timeIntervalSince1970: 1_800_000_000)))
        let document = phone.export()
        pad.receive(document)
        XCTAssertTrue(pad.sessions.records().isEmpty, "no photos of that day on the iPad yet: waits")
        pad.photos.counts[day.text] = 118
        pad.receive(document)
        let record = pad.sessions.records().first
        XCTAssertEqual(record?.photosScope, .day(day.date()))
        XCTAssertEqual(record?.photoCount, 118, "counted on this device")
        XCTAssertNil(record?.burstsToReview, "shown as ready to review")
    }

    func testPhotosMarksUseTheSharedIdentifierNotTheLocalOne() {
        let phone = device("phone")
        let pad = device("pad")
        phone.photos.shared = ["PHONE-LOCAL": "SHARED-9"]
        pad.photos.shared = ["PAD-LOCAL": "SHARED-9"]
        phone.mark(.keep, [.photosAsset("PHONE-LOCAL")])
        pad.receive(phone.export())
        let item = CullItem(id: .photosAsset("PAD-LOCAL"), analysisKey: "P2|PAD-LOCAL", name: "IMG", assetIdentifier: "PAD-LOCAL",
                            captureDate: nil, detectorForCacheKey: .builtIn)
        pad.engine.applyPending(to: [item])
        XCTAssertEqual(pad.decisions.decision(for: .photosAsset("PAD-LOCAL")), .keep)
    }

    func testThreeDevicesConvergeWhateverTheOrder() {
        let a = device("a")
        let b = device("b")
        let c = device("c")
        let shots = (50..<56).map(ResultsSamples.file)
        for d in [a, b, c] { for shot in shots { d.cache.store(ResultsSamples.analysis(), forKey: shot.rawValue) } }
        a.mark(.keep, [shots[0], shots[1]])
        b.advance(5); b.mark(.reject, [shots[1], shots[2]])
        c.advance(9); c.mark(.keep, [shots[2]]); c.mark(.reject, [shots[3]])
        b.receive(a.export())
        c.receive(b.export())
        a.receive(c.export())
        b.receive(c.export())
        let marks = [a, b, c].map { $0.decisions.snapshot() }
        XCTAssertEqual(marks[0], marks[1])
        XCTAssertEqual(marks[1], marks[2])
        XCTAssertEqual(marks[0][shots[1].rawValue], .reject)
        XCTAssertEqual(marks[0][shots[2].rawValue], .keep)
    }
}
