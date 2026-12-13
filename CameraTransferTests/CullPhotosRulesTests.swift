import XCTest
@testable import CameraTransfer

/// Photos pairing (separate RAW and JPEG assets), ratings when applying picks, singles and analysis order.
final class CullPhotosRulesTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_765_000_000.25)

    private func asset(_ id: String, _ name: String, _ offset: TimeInterval = 0, alternate: Bool = false) -> CullPhotosAssetInfo {
        CullPhotosAssetInfo(identifier: id, filename: name, creationDate: t0.addingTimeInterval(offset), hasAlternateRAW: alternate)
    }

    // MARK: RAW + JPEG as two assets

    func testSeparateRAWAndJPEGAssetsBecomeOneFrame() {
        let assets = [asset("raw1", "P1010001.ORF"),
                      asset("jpg1", "P1010001.JPG"),
                      asset("jpg2", "P1010002.JPG", 0.1),
                      asset("pair3", "P1010003.JPG", 0.2, alternate: true),
                      asset("raw4", "P1010004.ORF", 0.3)]
        let groups = CullPhotosPairing.groups(assets).map { $0.map { assets[$0].identifier } }
        XCTAssertEqual(groups, [["jpg1", "raw1"], ["jpg2"], ["pair3"], ["raw4"]])
    }

    func testPairingNeedsTheSameMoment() {
        // Same file name from another day (counter wrapped): not the same shot.
        let assets = [asset("raw", "P1010001.ORF"), asset("jpg", "P1010001.JPG", 86_400)]
        XCTAssertEqual(CullPhotosPairing.groups(assets), [[0], [1]])
        // Two JPEGs with one RAW: the closer one pairs.
        let three = [asset("a", "P5.JPG", 0.8), asset("raw", "P5.ORF"), asset("b", "P5.JPG", 0.1)]
        XCTAssertEqual(CullPhotosPairing.groups(three), [[0], [2, 1]])
    }

    func testPairedItemDecidesAndDeletesBoth() {
        let item = CullItem(id: .photosAsset("jpg1"), name: "P1010001 (RAW + JPEG)", assetIdentifier: "jpg1", captureDate: t0,
                            pairedAssetIdentifiers: ["raw1"], photosHasRAWAndJPEG: true)
        XCTAssertEqual(item.allAssetIdentifiers, ["jpg1", "raw1"])
        XCTAssertEqual(item.memberIDs, [.photosAsset("jpg1"), .photosAsset("raw1")])
        XCTAssertTrue(item.isRAWPlusJPEG)
    }

    func testSubsecondDetection() {
        XCTAssertTrue(CullPhotosPairing.hasSubsecond(Date(timeIntervalSince1970: 100.25)))
        XCTAssertFalse(CullPhotosPairing.hasSubsecond(Date(timeIntervalSince1970: 100)))
        XCTAssertFalse(CullPhotosPairing.hasSubsecond(nil))
    }

    // MARK: Ratings

    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "r\(n)") }

    func testBestKeeperGetsFiveStarsAndFavoriteOthersFour() {
        let decisions: [CullContentID: CullDecision] = [id(0): .keep, id(1): .keep, id(2): .reject, id(4): .keep]
        let scores: [CullContentID: Double] = [id(0): 0.8, id(1): 1.0, id(2): 1.2, id(3): 0.5, id(4): 0.1]
        let marks = CullRatingPlanner.marks(bursts: [[id(0), id(1), id(2), id(3)], [id(4)]], scores: scores, decisions: decisions)
        XCTAssertEqual(marks[id(1)], CullPhotoMark(stars: 5, favorite: true), "highest-scoring keeper")
        XCTAssertEqual(marks[id(0)], CullPhotoMark(stars: 4, favorite: false))
        XCTAssertNil(marks[id(2)], "rejects: no change")
        XCTAssertNil(marks[id(3)], "undecided: no change")
        XCTAssertEqual(marks[id(4)], CullPhotoMark(stars: 5, favorite: true))
    }

    func testNeverLowersOrClears() {
        let best = CullPhotoMark(stars: 5, favorite: true)
        let other = CullPhotoMark(stars: 4, favorite: false)
        XCTAssertEqual(CullRatingPlanner.change(existingStars: 0, existingFavorite: false, target: best, canRate: true),
                       CullRatingPlanner.Change(stars: 5, favorite: true))
        XCTAssertEqual(CullRatingPlanner.change(existingStars: 5, existingFavorite: false, target: other, canRate: true), nil)
        XCTAssertEqual(CullRatingPlanner.change(existingStars: 2, existingFavorite: true, target: other, canRate: true),
                       CullRatingPlanner.Change(stars: 4, favorite: false), "favorite stays (never cleared)")
        XCTAssertNil(CullRatingPlanner.change(existingStars: 5, existingFavorite: true, target: best, canRate: true))
        // Before iOS 27: only the Favorite.
        XCTAssertEqual(CullRatingPlanner.change(existingStars: 0, existingFavorite: false, target: best, canRate: false),
                       CullRatingPlanner.Change(stars: nil, favorite: true))
        XCTAssertNil(CullRatingPlanner.change(existingStars: 0, existingFavorite: false, target: other, canRate: false))
    }

    // MARK: Singles

    private func frame(_ n: Int, _ time: Double, camera: String = "c") -> BurstFrame {
        BurstFrame(id: CullContentID(rawValue: "f\(n)"), cameraKey: camera, time: time)
    }

    func testSinglesAreAnalysedLastOrNotAtAll() {
        let frames = [frame(0, 0), frame(1, 0.1), frame(2, 0.2),   // burst
                      frame(3, 2.5),                               // single 2.3 s after the burst: could merge
                      frame(4, 100),                               // lone single
                      frame(5, 200), frame(6, 200.1)]              // burst
        let config = CullConfig()
        let names = { (ids: [CullContentID]) in ids.map(\.rawValue) }
        XCTAssertEqual(names(BurstGrouper.analysisOrder(frames, config: config, includeSingles: false)),
                       ["f0", "f1", "f2", "f5", "f6", "f3"])
        XCTAssertEqual(names(BurstGrouper.analysisOrder(frames, config: config, includeSingles: true)),
                       ["f0", "f1", "f2", "f5", "f6", "f3", "f4"])
        var noMerge = config
        noMerge.mergeSimilarBursts = false
        XCTAssertEqual(names(BurstGrouper.analysisOrder(frames, config: noMerge, includeSingles: false)),
                       ["f0", "f1", "f2", "f5", "f6"])
    }
}
