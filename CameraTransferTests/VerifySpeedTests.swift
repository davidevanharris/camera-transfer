import XCTest
@testable import CameraTransfer

/// A Photos stand-in that counts reads: how many fetches, and for how many assets resources were
/// listed (the slow `PHAssetResource.assetResources` call in the app). Assets can appear late.
final class CountingPhotosReader: PhotosAssetReading {
    var canRead = true
    var assets: [String: Set<PhotosResourceKind>] = [:]
    /// Asset id -> number of reads before it becomes visible (a change Photos commits late).
    var visibleAfterReads: [String: Int] = [:]
    private(set) var fetches = 0
    private(set) var resourceListings = 0
    private(set) var identifiersRead = 0

    func read(_ identifiers: [String], listResourcesOf: Set<String>) -> [String: PhotosAssetSnapshot] {
        fetches += 1
        identifiersRead += identifiers.count
        var result: [String: PhotosAssetSnapshot] = [:]
        for id in identifiers {
            if let wait = visibleAfterReads[id], wait > 0 {
                visibleAfterReads[id] = wait - 1
                continue
            }
            guard let kinds = assets[id] else { continue }
            var snapshot = PhotosAssetSnapshot(kind: kinds.contains(.video) ? .video : .photo, resources: nil)
            if listResourcesOf.contains(id) {
                resourceListings += 1
                snapshot.resources = kinds
            }
            result[id] = snapshot
        }
        return result
    }

    func members(ofAlbum albumID: String, among identifiers: [String]) -> Set<String> {
        fetches += 1
        return Set(identifiers)
    }
}

/// Records the pauses the verifier asks for instead of sleeping.
final class RecordedPauses: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [TimeInterval] = []
    var all: [TimeInterval] { lock.lock(); defer { lock.unlock() }; return values }
    func add(_ value: TimeInterval) { lock.lock(); values.append(value); lock.unlock() }
}

final class VerifySpeedTests: XCTestCase {

    private typealias Items = [String: (asset: String?, expect: PhotosExpectation)]

    /// A card like the owner's: RAW+JPEG pairs, a few single JPEGs and videos.
    private func card(_ count: Int, reader: CountingPhotosReader) -> [Items] {
        var batches: [Items] = []
        var batch: Items = [:]
        for index in 0..<count {
            let id = "unit-\(index)"
            let asset = "asset-\(index)"
            let expect: PhotosExpectation
            if index % 50 == 7 {
                expect = PhotosExpectation(kind: .video)
                reader.assets[asset] = [.video]
            } else if index % 25 == 3 {
                expect = PhotosExpectation(kind: .photo)
                reader.assets[asset] = [.photo]
            } else {
                expect = PhotosExpectation(kind: .photo, hasAlternateRAW: true, rawName: "IMG_\(index).DNG")
                reader.assets[asset] = [.photo, .alternatePhoto]
            }
            batch[id] = (asset: asset, expect: expect)
            if batch.count == 20 {
                batches.append(batch)
                batch = [:]
            }
        }
        if !batch.isEmpty { batches.append(batch) }
        return batches
    }

    func testReadBackIsOneFetchPerBlockNotPerItem() async {
        let reader = CountingPhotosReader()
        let batches = card(2_600, reader: reader)
        let pauses = RecordedPauses()
        var confirmed = 0
        var pairs = 0
        for batch in batches {
            pairs += batch.values.filter { $0.expect.hasAlternateRAW }.count
            let checks = await PhotosVerifier.confirm(batch, reader: reader, sleep: { pauses.add($0) })
            confirmed += checks.values.filter { $0 == .confirmed }.count
        }
        XCTAssertEqual(confirmed, 2_600)
        XCTAssertEqual(reader.fetches, batches.count, "one fetch per Photos change block (O(blocks), not O(items))")
        XCTAssertEqual(reader.identifiersRead, 2_600, "every item is read back once")
        XCTAssertEqual(reader.resourceListings, pairs, "resources are listed only for RAW+JPEG pairs")
        XCTAssertTrue(pauses.all.isEmpty, "nothing waits when every item is visible at once")
    }

    func testLateItemsAreRecheckedTogetherWithBoundedPauses() async {
        let reader = CountingPhotosReader()
        var batch: Items = [:]
        for index in 0..<20 {
            reader.assets["a\(index)"] = [.photo, .alternatePhoto]
            batch["u\(index)"] = (asset: "a\(index)", expect: PhotosExpectation(kind: .photo, hasAlternateRAW: true))
        }
        // Ten items become visible only on the second read, one never does.
        for index in 0..<10 { reader.visibleAfterReads["a\(index)"] = 1 }
        reader.assets["a19"] = nil
        let pauses = RecordedPauses()
        let checks = await PhotosVerifier.confirm(batch, reader: reader, sleep: { pauses.add($0) })
        XCTAssertEqual(checks.values.filter { $0 == .confirmed }.count, 19)
        XCTAssertEqual(checks["u19"], .notKept(PhotosVerifier.notKeptReason), "still missing after the last re-check: not kept")
        XCTAssertEqual(pauses.all, PhotosVerifier.recheckDelays, "one pause per re-check for the whole block, never one per item")
        XCTAssertLessThanOrEqual(pauses.all.reduce(0, +), 5, "the re-checks are bounded to a few seconds")
        XCTAssertEqual(reader.fetches, 1 + PhotosVerifier.recheckDelays.count)
    }

    func testVerifiedFactsPerKind() {
        let reader = CountingPhotosReader()
        reader.assets = ["pair": [.photo, .alternatePhoto], "pairNoRAW": [.photo], "jpeg": [.photo], "video": [.video]]
        let checks = PhotosVerifier.check([
            "pair": (asset: "pair", expect: PhotosExpectation(kind: .photo, hasAlternateRAW: true)),
            "pairNoRAW": (asset: "pairNoRAW", expect: PhotosExpectation(kind: .photo, hasAlternateRAW: true, rawName: "X.DNG")),
            "jpeg": (asset: "jpeg", expect: PhotosExpectation(kind: .photo)),
            "video": (asset: "video", expect: PhotosExpectation(kind: .video)),
            "videoExpectedPhoto": (asset: "video", expect: PhotosExpectation(kind: .photo)),
            "photoExpectedVideo": (asset: "jpeg", expect: PhotosExpectation(kind: .video))
        ], reader: reader)
        XCTAssertEqual(checks["pair"], .confirmed)
        XCTAssertEqual(checks["pairNoRAW"]?.failureReason?.contains("X.DNG"), true, "a pair's RAW is still checked")
        XCTAssertEqual(checks["jpeg"], .confirmed)
        XCTAssertEqual(checks["video"], .confirmed)
        XCTAssertEqual(checks["videoExpectedPhoto"], .notKept(PhotosVerifier.photoMissingReason), "media type is checked")
        XCTAssertEqual(checks["photoExpectedVideo"], .notKept(PhotosVerifier.videoMissingReason))
        XCTAssertEqual(reader.fetches, 1)
        XCTAssertEqual(reader.resourceListings, 2, "only the two pairs had their resources listed")
    }

    func testAddOnlyAccessReadsNothing() async {
        let reader = CountingPhotosReader()
        reader.canRead = false
        let pauses = RecordedPauses()
        let checks = await PhotosVerifier.confirm(["x": (asset: "a", expect: PhotosExpectation(kind: .photo))],
                                                  reader: reader, sleep: { pauses.add($0) })
        XCTAssertEqual(checks["x"], .unconfirmed, "add-only access: sent, never \u{201C}in Photos\u{201D}")
        XCTAssertEqual(reader.fetches, 0)
        XCTAssertTrue(pauses.all.isEmpty)
    }

    func testReadBackTimingInTheLine() throws {
        var timings = ImportTimings()
        timings.addPhotosBlock(items: 20, seconds: 2)
        timings.addReadBack(items: 20, seconds: 0.2)
        XCTAssertEqual(timings.line, "Photos 0.10 s per item \u{00B7} verify 0.01 s per item")
        XCTAssertTrue(timings.logLine.contains("read back from Photos 20 items"))
        var other = ImportTimings()
        other.addReadBack(items: 20, seconds: 0.4)
        timings.merge(other)
        XCTAssertEqual(timings.readBackItems, 40)
        XCTAssertEqual(timings.readBackSecondsPerItem ?? 0, 0.015, accuracy: 0.0001)

        // History written before the read-back timing existed still decodes.
        let old = #"{"cardBytes":0,"cardSeconds":0,"cardFiles":0,"photosItems":3,"photosBlocks":1,"photosSeconds":1,"duplicateCheckSeconds":0,"verifySeconds":0,"verifyBytes":0,"photosWaitingSeconds":0,"cardWaitingSeconds":0,"wallSeconds":2}"#
        let decoded = try JSONDecoder().decode(ImportTimings.self, from: Data(old.utf8))
        XCTAssertNil(decoded.readBackItems)
        XCTAssertEqual(decoded.photosItems, 3)
    }
}
