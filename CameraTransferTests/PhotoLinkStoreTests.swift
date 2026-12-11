import XCTest
@testable import CameraTransfer

final class PhotoLinkStoreTests: XCTestCase {

    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("links-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private var fileURL: URL { directory.appendingPathComponent("links.json") }

    func testEncodeDecodeRoundTrip() throws {
        let link = PhotoLink(localIdentifier: "ABC/L0/001",
                             camera: .olympus,
                             originalFilename: "p1010001.jpg",
                             captureTime: CaptureTime(date: Date(timeIntervalSince1970: 1_700_000_000), isApproximate: false),
                             addedAt: Date(timeIntervalSince1970: 1_700_000_100),
                             state: .paired,
                             createdWithReadWrite: true,
                             rawFilename: "P1010001.ORF",
                             replacedIdentifiers: ["OLD/L0/001"],
                             storedRAWPath: nil)
        XCTAssertEqual(link.stem, "P1010001")
        let data = try PhotoLinkStore.encode([link])
        XCTAssertEqual(PhotoLinkStore.decode(data), [link])
    }

    func testTolerantDecodingOfOlderPartialFile() {
        // A bare array (older format) with missing fields, an unknown state, an unknown camera,
        // an extra key and one entry without an identifier (skipped).
        let json = """
        [
          {"localIdentifier": "A/L0/001", "originalFilename": "R0000001.JPG", "camera": "ricoh"},
          {"localIdentifier": "B/L0/001", "originalFilename": "DSC00001.JPG", "state": "somethingNew", "camera": "leica", "futureField": 42},
          {"originalFilename": "NOID.JPG"},
          "not even an object",
          {"localIdentifier": "C/L0/001", "stem": "p9", "state": "skippedEdited", "captureTime": {"date": 1700000000, "isApproximate": true}}
        ]
        """
        let links = PhotoLinkStore.decode(Data(json.utf8))
        XCTAssertEqual(links?.count, 3)
        XCTAssertEqual(links?[0].camera, .ricoh)
        XCTAssertEqual(links?[0].state, .jpegOnly)
        XCTAssertEqual(links?[0].stem, "R0000001")
        XCTAssertEqual(links?[0].id, "A/L0/001", "missing id falls back to the asset identifier")
        XCTAssertFalse(links?[0].createdWithReadWrite ?? true)
        XCTAssertEqual(links?[0].replacedIdentifiers, [])
        XCTAssertNil(links?[1].camera)
        XCTAssertEqual(links?[1].state, .jpegOnly)
        XCTAssertEqual(links?[2].stem, "P9")
        XCTAssertEqual(links?[2].state, .skippedEdited)
        XCTAssertEqual(links?[2].captureTime?.isApproximate, true)
        XCTAssertEqual(links?[2].captureTime?.date, Date(timeIntervalSince1970: 1_700_000_000))
    }

    func testTolerantDecodingOfObjectFile() {
        let json = """
        {"version": 99, "somethingElse": true, "links": [{"localIdentifier": "A/L0/001", "originalFilename": "X.JPG"}, 5]}
        """
        XCTAssertEqual(PhotoLinkStore.decode(Data(json.utf8))?.map(\.localIdentifier), ["A/L0/001"])
        XCTAssertEqual(PhotoLinkStore.decode(Data("{}".utf8))?.count, 0)
        XCTAssertNil(PhotoLinkStore.decode(Data("not json".utf8)))
    }

    func testPersistUpdateAndReload() {
        let store = PhotoLinkStore(fileURL: fileURL)
        XCTAssertTrue(store.allLinks().isEmpty)
        let link = PhotoLink(localIdentifier: "A", camera: .sony, originalFilename: "DSC1.JPG",
                             captureTime: nil, state: .jpegOnly, createdWithReadWrite: false)
        store.add(link)
        XCTAssertTrue(store.update(id: link.id) {
            $0.replacedIdentifiers = ["A"]
            $0.localIdentifier = "B"
            $0.state = .paired
        })
        XCTAssertFalse(store.update(id: "nope") { $0.state = .missing })

        let reloaded = PhotoLinkStore(fileURL: fileURL)
        XCTAssertEqual(reloaded.allLinks().count, 1)
        XCTAssertEqual(reloaded.link(id: link.id)?.localIdentifier, "B")
        XCTAssertEqual(reloaded.linksWithPendingDeletion().map(\.id), [link.id])

        // Deferred saves are written by flush().
        reloaded.update(id: link.id, save: false) { $0.replacedIdentifiers = [] }
        XCTAssertEqual(PhotoLinkStore(fileURL: fileURL).linksWithPendingDeletion().count, 1)
        reloaded.flush()
        XCTAssertEqual(PhotoLinkStore(fileURL: fileURL).linksWithPendingDeletion().count, 0)
    }

    func testUnreadableFileIsMovedAsideNotOverwritten() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: fileURL)
        let store = PhotoLinkStore(fileURL: fileURL)
        XCTAssertTrue(store.allLinks().isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("links.unreadable-") })
    }

    func testCameraInferredFromLibraryFolder() {
        let url = URL(fileURLWithPath: "/var/mobile/Documents/OM System OM-3/100OMSYS/P1.JPG")
        XCTAssertEqual(CameraModel.inferred(from: url), .olympus)
        XCTAssertNil(CameraModel.inferred(from: URL(fileURLWithPath: "/tmp/P1.JPG")))
    }
}

extension PhotoLinkStoreTests {
    func testDeletedByUserStateRoundTrips() throws {
        let link = PhotoLink(localIdentifier: "X", camera: .olympus, originalFilename: "P1.JPG",
                             captureTime: nil, state: .deletedByUser, createdWithReadWrite: true)
        XCTAssertEqual(PhotoLinkStore.decode(try PhotoLinkStore.encode([link]))?.first?.state, .deletedByUser)
    }
}
