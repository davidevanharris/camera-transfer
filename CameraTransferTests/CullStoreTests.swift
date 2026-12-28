import XCTest
@testable import CameraTransfer

final class CullStoreTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = CullTestSupport.temporaryDirectory()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    // MARK: Content identity

    func testContentIdentityKeys() {
        let date = Date(timeIntervalSince1970: 1_765_000_000.25)
        let a = CullContentID.file(filename: "p1010001.jpg", captureDate: date, size: 1000)
        let b = CullContentID.file(filename: "/Volumes/CARD/DCIM/100OMSYS/P1010001.JPG", captureDate: date, size: 1000)
        XCTAssertEqual(a, b, "case and folder do not matter")
        XCTAssertNotEqual(a, CullContentID.file(filename: "P1010001.JPG", captureDate: date, size: 1001))
        XCTAssertNotEqual(a, CullContentID.file(filename: "P1010001.JPG", captureDate: date.addingTimeInterval(0.01), size: 1000))
        XCTAssertNotEqual(a, CullContentID.file(filename: "P1010001.ORF", captureDate: date, size: 1000))
        XCTAssertEqual(CullContentID.file(filename: "X.JPG", captureDate: nil, size: 5).rawValue, "F|X.JPG|-|5")
        XCTAssertTrue(CullContentID.photosAsset("ABC/L0/001").isPhotosAsset)
        XCTAssertFalse(a.isPhotosAsset)
    }

    // MARK: Decisions

    func testDecisionsPersistAcrossInstances() {
        let store = CullDecisionStore(directory: directory)
        let date = Date(timeIntervalSince1970: 1_765_000_000)
        let jpeg = CullContentID.file(filename: "P1.JPG", captureDate: date, size: 10)
        let raw = CullContentID.file(filename: "P1.ORF", captureDate: date, size: 20)
        let other = CullContentID.file(filename: "P2.JPG", captureDate: date, size: 10)
        store.set(.keep, for: [jpeg, raw])
        store.set(.reject, for: [other])
        store.flush()

        let reopened = CullDecisionStore(directory: directory)
        XCTAssertEqual(reopened.decision(for: jpeg), .keep)
        XCTAssertEqual(reopened.decision(for: raw), .keep)
        XCTAssertEqual(reopened.decision(filename: "P1.ORF", captureDate: date, size: 20), .keep)
        XCTAssertEqual(reopened.decision(for: other), .reject)
        XCTAssertEqual(reopened.decision(for: CullContentID(rawValue: "unknown")), .undecided)
        XCTAssertEqual(reopened.count, 3)

        reopened.set(.undecided, for: [other])
        reopened.flush()
        XCTAssertEqual(CullDecisionStore(directory: directory).decision(for: other), .undecided)
        XCTAssertEqual(CullDecisionStore(directory: directory).decisions(for: [jpeg, other]), [jpeg: .keep])

        reopened.clearAll()
        reopened.waitForWrites()
        XCTAssertEqual(CullDecisionStore(directory: directory).count, 0)
    }

    func testManyQuickChangesEndInTheLastState() {
        let store = CullDecisionStore(directory: directory)
        let id = CullContentID(rawValue: "F|A.JPG|-|1")
        for index in 0..<50 {
            store.set(index % 2 == 0 ? .keep : .reject, for: [id])
        }
        store.flush()
        XCTAssertEqual(CullDecisionStore(directory: directory).decision(for: id), .reject)
    }

    // MARK: Analysis cache

    func testAnalysisCacheRoundTripAndTornLine() throws {
        let cache = CullAnalysisCache(directory: directory)
        cache.batchSize = 2
        var analysis = FrameAnalysis()
        analysis.subjectSharpness = 3.5
        analysis.featurePrint = FeaturePrintMath.quantize([1, 2, 3])
        cache.store(analysis, forKey: "a")
        var other = analysis
        other.subjectSharpness = 1
        cache.store(other, forKey: "b")
        cache.store(analysis, forKey: "c")  // buffered
        cache.flush()

        // Simulate the app being killed mid-write: a torn last line.
        let handle = try FileHandle(forWritingTo: cache.fileURL)
        _ = try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"k\":\"d\",\"a\":{\"vers".utf8))
        try handle.close()

        let reopened = CullAnalysisCache(directory: directory)
        XCTAssertEqual(reopened.count, 3)
        XCTAssertEqual(reopened.analysis(forKey: "a")?.subjectSharpness, 3.5)
        XCTAssertEqual(reopened.analysis(forKey: "b")?.subjectSharpness, 1)
        XCTAssertEqual(reopened.analysis(forKey: "a")?.featurePrint, analysis.featurePrint)
        XCTAssertNil(reopened.analysis(forKey: "d"))
        XCTAssertEqual(reopened.analyses(forKeys: ["a", "zzz"]).count, 1)

        reopened.clear()
        XCTAssertEqual(CullAnalysisCache(directory: directory).count, 0)
    }

    func testOlderAnalysisVersionsAreIgnored() {
        let cache = CullAnalysisCache(directory: directory)
        var old = FrameAnalysis()
        old.version = FrameAnalysis.currentVersion - 1
        cache.store(old, forKey: "old")
        cache.flush()
        XCTAssertNil(CullAnalysisCache(directory: directory).analysis(forKey: "old"))
    }

    func testMetadataCache() {
        let cache = CullMetadataCache(directory: directory)
        let key = CullMetadataCache.key(path: "/a/b.jpg", size: 5, modified: Date(timeIntervalSince1970: 100.7))
        XCTAssertEqual(key, "/a/b.jpg|5|100")
        cache.store(CullCaptureMetadata(date: Date(timeIntervalSince1970: 9), hasSubsecond: true, cameraModel: "OM-3"), forKey: key)
        cache.flush()
        let reopened = CullMetadataCache(directory: directory)
        XCTAssertEqual(reopened.metadata(forKey: key)?.cameraModel, "OM-3")
        XCTAssertNil(reopened.metadata(forKey: "other"))
    }
}
