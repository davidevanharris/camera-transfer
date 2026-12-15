import XCTest
@testable import CameraTransfer

/// A Photos stand-in for Wi-Fi downloads that defers a pair's RAW check like the app: the add
/// returns the pair as pending, `checkRAWs` checks later (and counts its calls).
final class DeferringWirelessPhotos: WirelessPhotosSending, @unchecked Sendable {
    var sends = 0
    var checkCalls: [Int] = []
    var rawMissing: Set<String> = []

    func send(_ item: PhotoExporter.ExportItem, camera: CameraModel) async throws -> PhotoExportResult {
        try await send(item, camera: camera, willCommit: { _ in }, deferResourceCheck: false)
    }

    func send(_ item: PhotoExporter.ExportItem, camera: CameraModel,
              willCommit: @escaping ([String: String]) -> Void) async throws -> PhotoExportResult {
        try await send(item, camera: camera, willCommit: willCommit, deferResourceCheck: false)
    }

    func send(_ item: PhotoExporter.ExportItem, camera: CameraModel,
              willCommit: @escaping ([String: String]) -> Void, deferResourceCheck: Bool) async throws -> PhotoExportResult {
        sends += 1
        let asset = "asset-\(sends)"
        willCommit([item.primary.path: asset])
        var result = PhotoExportResult()
        if deferResourceCheck && item.alternateRAW != nil {
            result.resourcesPending[item.primary] = asset
            return result
        }
        let check: PhotosCheck = rawMissing.contains(item.primary.lastPathComponent) && item.alternateRAW != nil
            ? .notKept(PhotosVerifier.rawMissingReason(nil)) : .confirmed
        for url in item.files {
            result.checks[url] = check
            if check.reachedPhotos { result.assets[url] = asset }
        }
        if check == .confirmed { result.confirmed = 1 }
        return result
    }

    func checkRAWs(_ pending: [(item: PhotoExporter.ExportItem, asset: String)], camera: CameraModel) async -> [URL: PhotosCheck] {
        checkCalls.append(pending.count)
        var result: [URL: PhotosCheck] = [:]
        for (item, _) in pending {
            result[item.primary] = rawMissing.contains(item.primary.lastPathComponent)
                ? .notKept(PhotosVerifier.rawMissingReason(nil)) : .confirmed
        }
        return result
    }
}

final class DeferredWirelessRAWTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("wraw-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// Fresh objects over the same files: the app as launched again.
    private func world() -> (LibraryStore, AppFileDeliveries) {
        (LibraryStore(documentsURL: root.appendingPathComponent("Documents"), indexDirectory: root.appendingPathComponent("idx")),
         AppFileDeliveries(fileURL: root.appendingPathComponent("idx/deliveries.json"), documentsURL: root.appendingPathComponent("Documents")))
    }

    private func transfer(_ photos: DeferringWirelessPhotos) -> (WirelessTransfer, LibraryStore, AppFileDeliveries) {
        let (store, deliveries) = world()
        let transfer = WirelessTransfer(camera: .olympus, store: store, deliveries: deliveries, sender: photos,
                                        validate: { _, _ in nil })
        return (transfer, store, deliveries)
    }

    private func pair(_ number: Int) -> WirelessUnit {
        let date = Date(timeIntervalSince1970: 1_750_000_000 + Double(number))
        return WirelessUnit(primary: RemotePhoto(folder: "DCIM/100OMSYS", filename: String(format: "P%07d.JPG", number), size: nil, date: date, storage: "sd1"),
                            raw: RemotePhoto(folder: "DCIM/100OMSYS", filename: String(format: "P%07d.ORF", number), size: nil, date: date, storage: "sd1"))
    }

    private let download: WirelessTransfer.Downloader = { photo, url in
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(photo.filename.utf8).write(to: url)
    }

    private let plan = WirelessPlan(destination: .photos, videosToPhotos: false)

    func testAPairIsDeliveredOnlyAfterItsRAWCheck() async throws {
        let photos = DeferringWirelessPhotos()
        let (transfer, store, deliveries) = transfer(photos)
        let unit = pair(1)
        let first = await transfer.transfer(unit, plan: plan, download: download)
        XCTAssertEqual(first.outcome, .waitingForPhotos(WirelessTransfer.rawCheckWaiting))
        XCTAssertTrue(store.downloadedIDs(for: .olympus).isEmpty, "not marked downloaded before the RAW check")
        let pending = try XCTUnwrap(deliveries.pending(camera: .olympus).first)
        XCTAssertEqual(pending.rawCheckPending, true)
        XCTAssertEqual(pending.asset, "asset-1")
        XCTAssertTrue(first.localFiles.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "the copies stay")

        let checked = await transfer.checkDeferredRAWs()
        XCTAssertEqual(checked.map(\.outcome), [.inPhotos(.confirmed)])
        XCTAssertEqual(photos.checkCalls, [1])
        XCTAssertTrue(deliveries.pending(camera: .olympus).isEmpty)
        XCTAssertTrue(store.downloadedIDs(for: .olympus).isSuperset(of: unit.files.map(\.id)), "marked downloaded after the check")
        XCTAssertEqual(photos.sends, 1, "added once")
    }

    func testKilledBeforeTheCheckIsCheckedAtTheNextLaunchAndNeverAddedAgain() async throws {
        let photos = DeferringWirelessPhotos()
        do {
            let (transfer, _, _) = transfer(photos)
            _ = await transfer.transfer(pair(1), plan: plan, download: download)
            // The app ends here: no check yet.
        }
        let (relaunched, store, deliveries) = transfer(photos)
        XCTAssertEqual(deliveries.pending(camera: .olympus).first?.rawCheckPending, true, "survives the kill")
        let results = await relaunched.finishPending()
        XCTAssertEqual(results.map(\.outcome), [.inPhotos(.confirmed)])
        XCTAssertEqual(photos.sends, 1, "the pair is never added a second time")
        XCTAssertEqual(photos.checkCalls, [1])
        XCTAssertTrue(deliveries.pending(camera: .olympus).isEmpty)
        XCTAssertTrue(store.downloadedIDs(for: .olympus).isSuperset(of: pair(1).files.map(\.id)))
    }

    func testAMissingRAWStaysPendingWithItsCopies() async throws {
        let photos = DeferringWirelessPhotos()
        photos.rawMissing = ["P0000001.JPG"]
        let (transfer, store, deliveries) = transfer(photos)
        let first = await transfer.transfer(pair(1), plan: plan, download: download)
        let checked = await transfer.checkDeferredRAWs()
        guard case .waitingForPhotos(let reason)? = checked.first?.outcome else { return XCTFail("\(checked)") }
        XCTAssertTrue(reason.contains("RAW"))
        XCTAssertTrue(store.downloadedIDs(for: .olympus).isEmpty, "not delivered")
        let pending = try XCTUnwrap(deliveries.pending(camera: .olympus).first)
        XCTAssertNil(pending.rawCheckPending)
        XCTAssertEqual(pending.attempts, 1)
        XCTAssertTrue(first.localFiles.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "the copies stay")
    }

    @MainActor
    func testADownloadSessionChecksItsPairsInOneReadAtTheEnd() async throws {
        let photos = DeferringWirelessPhotos()
        let (transfer, _, deliveries) = transfer(photos)
        let session = await WirelessRun.run(camera: .olympus, units: [pair(1), pair(2), pair(3)], plan: plan,
                                            transfer: transfer, finishPendingFirst: false, download: download)
        XCTAssertEqual(photos.checkCalls, [3], "one read for the session's pairs")
        XCTAssertEqual(session.results.map(\.outcome), Array(repeating: .inPhotos(.confirmed), count: 3))
        XCTAssertTrue(deliveries.pending(camera: .olympus).isEmpty)
    }
}
