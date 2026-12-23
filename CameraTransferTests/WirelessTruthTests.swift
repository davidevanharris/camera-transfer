import XCTest
@testable import CameraTransfer

// "Said imported, not in Photos": every claim follows a verified outcome. Synthetic data only.

/// Photos as the verifier sees it.
struct FakePhotosReader: PhotosAssetReading {
    var canRead = true
    var assets: [String: Set<PhotosResourceKind>] = [:]
    var album: Set<String> = []

    func read(_ identifiers: [String], listResourcesOf: Set<String>) -> [String: PhotosAssetSnapshot] {
        var result: [String: PhotosAssetSnapshot] = [:]
        for id in identifiers {
            guard let kinds = assets[id] else { continue }
            result[id] = PhotosAssetSnapshot(kind: kinds.contains(.video) ? .video : .photo,
                                             resources: listResourcesOf.contains(id) ? kinds : nil)
        }
        return result
    }

    func members(ofAlbum albumID: String, among identifiers: [String]) -> Set<String> {
        album.intersection(identifiers)
    }
}

/// Sends to a fake Photos: answers in order (default confirmed), optionally throws.
final class FakeWirelessSender: WirelessPhotosSending {
    var answers: [PhotosCheck] = []
    var error: Error?
    var calls = 0
    var sent: [URL] = []
    var onSend: (() -> Void)?

    func send(_ item: PhotoExporter.ExportItem, camera: CameraModel) async throws -> PhotoExportResult {
        calls += 1
        sent.append(contentsOf: item.files)
        onSend?()
        if let error { throw error }
        let check = answers.isEmpty ? PhotosCheck.confirmed : answers.removeFirst()
        var result = PhotoExportResult()
        for url in item.files {
            result.checks[url] = check
            if check.reachedPhotos { result.assets[url] = "asset-\(calls)" }
        }
        switch check {
        case .confirmed: result.confirmed = 1
        case .unconfirmed: result.unconfirmed = 1
        case .notKept(let reason): result.failures = ["\(item.primary.lastPathComponent): \(reason)"]
        }
        if check.reachedPhotos { result.albumTitle = "Trip" }
        return result
    }
}

final class WirelessTruthTests: XCTestCase {
    private var root: URL!
    private var store: LibraryStore!
    private var deliveries: AppFileDeliveries!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("truth-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = LibraryStore(documentsURL: root.appendingPathComponent("Documents"), indexDirectory: root.appendingPathComponent("idx"))
        deliveries = makeDeliveries()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeDeliveries() -> AppFileDeliveries {
        AppFileDeliveries(fileURL: root.appendingPathComponent("idx/deliveries.json"), documentsURL: root.appendingPathComponent("Documents"))
    }

    private func photo(_ name: String, size: Int64? = nil, date: Date? = Date(timeIntervalSince1970: 1_750_000_000)) -> RemotePhoto {
        RemotePhoto(folder: "DCIM/100MEDIA", filename: name, size: size, date: date, storage: "sd1")
    }

    private let jpegBytes = Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10])

    private func writer(_ data: Data? = nil) -> WirelessTransfer.Downloader {
        let bytes = data ?? jpegBytes
        return { _, url in
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: url)
        }
    }

    private func transfer(_ sender: FakeWirelessSender, camera: CameraModel = .djiAction6,
                          validate: ((URL, RemotePhoto) -> String?)? = nil) -> WirelessTransfer {
        WirelessTransfer(camera: camera, store: store, deliveries: deliveries, sender: sender,
                         validate: validate ?? { _, _ in nil })
    }

    private let toPhotos = WirelessPlan(destination: .photos, videosToPhotos: false)

    // MARK: Verification

    func testVerifierConfirmsOnlyWhatPhotosKept() {
        let reader = FakePhotosReader(assets: ["a": [.photo, .alternatePhoto], "b": [.photo], "v": [.video], "e": []])
        let checks = PhotosVerifier.check([
            "pair": (asset: "a", expect: PhotosExpectation(kind: .photo, hasAlternateRAW: true, rawName: "DJI_0001.DNG")),
            "pairNoRAW": (asset: "b", expect: PhotosExpectation(kind: .photo, hasAlternateRAW: true, rawName: "DJI_0002.DNG")),
            "missing": (asset: "gone", expect: PhotosExpectation(kind: .photo)),
            "noPlaceholder": (asset: nil, expect: PhotosExpectation(kind: .photo)),
            "video": (asset: "v", expect: PhotosExpectation(kind: .video)),
            "videoAsPhoto": (asset: "b", expect: PhotosExpectation(kind: .video)),
            "unlisted": (asset: "e", expect: PhotosExpectation(kind: .photo, hasAlternateRAW: true))
        ], reader: reader)
        XCTAssertEqual(checks["pair"], .confirmed)
        XCTAssertEqual(checks["pairNoRAW"]?.failureReason?.contains("DJI_0002.DNG"), true, "a missing RAW resource is a failure")
        XCTAssertEqual(checks["missing"], .notKept(PhotosVerifier.notKeptReason))
        XCTAssertEqual(checks["noPlaceholder"], .notKept(PhotosVerifier.noPlaceholderReason))
        XCTAssertEqual(checks["video"], .confirmed)
        XCTAssertEqual(checks["videoAsPhoto"], .notKept(PhotosVerifier.videoMissingReason))
        XCTAssertEqual(checks["unlisted"], .confirmed, "an existing asset whose resources cannot be listed is not re-added")
    }

    func testAddOnlyAccessIsNeverConfirmed() {
        let checks = PhotosVerifier.check(["x": (asset: "a", expect: PhotosExpectation(kind: .photo)), "y": (asset: nil, expect: PhotosExpectation(kind: .video))],
                                          reader: FakePhotosReader(canRead: false))
        XCTAssertEqual(checks["x"], .unconfirmed)
        XCTAssertFalse(checks["y"]?.reachedPhotos ?? true)
    }

    func testResultWordingForEveryCombination() {
        XCTAssertEqual(PhotosWording.result(confirmed: 18, unconfirmed: 0, failed: 0, album: "Trip"),
                       "18 items added to Photos (album \u{201C}Trip\u{201D}).")
        XCTAssertEqual(PhotosWording.result(confirmed: 0, unconfirmed: 2, failed: 0, album: nil),
                       "2 items sent to Photos (can\u{2019}t check: this app can only add to Photos).")
        XCTAssertEqual(PhotosWording.result(confirmed: 1, unconfirmed: 0, failed: 1, album: nil),
                       "1 item added to Photos. 1 item not added to Photos.")
        XCTAssertEqual(PhotosWording.result(confirmed: 0, unconfirmed: 0, failed: 0, album: nil), "Nothing was added to Photos.")
        let album = PhotosWording.albumProblem(album: "Trip", count: 3, reason: "the album was deleted.")
        XCTAssertEqual(album, "3 items added to Photos, but not to album \u{201C}Trip\u{201D}: the album was deleted.")
        XCTAssertTrue(PhotosWording.result(confirmed: 3, unconfirmed: 0, failed: 0, album: nil, albumProblem: album).hasSuffix(album))
        var result = PhotoExportResult()
        result.confirmed = 2
        result.unconfirmed = 1
        XCTAssertEqual(result.added, 3)
        XCTAssertFalse(result.line.hasPrefix("Saved"))
    }

    // MARK: Destination wording (cause 1)

    func testDJIDestinationLineSaysVideosStayInTheApp() {
        let line = WirelessDestination.line(.photos, camera: .djiAction6, videosToPhotos: false, albumTitle: "Trip", addOnly: false)
        XCTAssertEqual(line, "Photos go to Photos, album \u{201C}Trip\u{201D}. Videos stay in this app.")
        let both = WirelessDestination.line(.photos, camera: .djiAction6, videosToPhotos: true, albumTitle: nil, addOnly: true)
        XCTAssertEqual(both, "Goes to Photos. A copy stays in this app.")
        XCTAssertEqual(WirelessDestination.progressVerb(destination: .photos, goesToPhotos: false), "Downloading")
        XCTAssertEqual(WirelessDestination.progressVerb(destination: .photos, goesToPhotos: true), "Downloading and adding to Photos")
    }

    func testDJIVideoChoiceIsAskedOnce() {
        XCTAssertNil(WirelessDestination.videosChoice(camera: .djiAction6, stored: nil, legacyOption: false), "ask")
        XCTAssertEqual(WirelessDestination.videosChoice(camera: .djiAction6, stored: nil, legacyOption: true), true)
        XCTAssertEqual(WirelessDestination.videosChoice(camera: .djiAction6, stored: false, legacyOption: true), false)
        XCTAssertEqual(WirelessDestination.videosChoice(camera: .ricoh, stored: nil, legacyOption: false), true)
        let defaults = UserDefaults(suiteName: "truth-\(UUID().uuidString)")!
        WirelessDestination.setVideosToPhotos(true, camera: .djiAction6, defaults)
        XCTAssertTrue(WirelessDestination.videosToPhotos(.djiAction6, defaults))
    }

    // MARK: Units and download checks

    func testUnitsPairJPEGWithItsRAWOnly() {
        let units = WirelessUnit.group([photo("DJI_0001.JPG"), photo("DJI_0001.DNG"), photo("DJI_0002.DNG"),
                                        photo("DJI_0003.MP4"), photo("DJI_0003.LRF")])
        XCTAssertEqual(units.count, 4)
        XCTAssertEqual(units[0].raw?.filename, "DJI_0001.DNG")
        XCTAssertEqual(units[1].primary.filename, "DJI_0002.DNG")
        XCTAssertTrue(units[2].isVideo)
        XCTAssertFalse(units[3].photosCanTake)
    }

    func testDownloadValidatorRejectsFalseSuccess() {
        let jpeg: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE1]
        XCTAssertEqual(DownloadValidator.problem(header: [], size: 0, expectedSize: 100, filename: "A.JPG"), "the camera sent 0 bytes.")
        XCTAssertNotNil(DownloadValidator.problem(header: jpeg, size: 50, expectedSize: 100, filename: "A.JPG"), "truncated")
        XCTAssertNotNil(DownloadValidator.problem(header: Array("<!DOCTYPE html>".utf8), size: 100, expectedSize: nil, filename: "A.JPG"))
        XCTAssertNotNil(DownloadValidator.problem(header: [0x00, 0x00, 0x00, 0x18], size: 100, expectedSize: nil, filename: "A.JPG"))
        XCTAssertNil(DownloadValidator.problem(header: jpeg, size: 100, expectedSize: 100, filename: "A.JPG"))
        XCTAssertNil(DownloadValidator.problem(header: [0x49, 0x49, 0x2A, 0x00], size: 100, expectedSize: nil, filename: "A.DNG"))
        XCTAssertNotNil(DownloadValidator.problem(header: jpeg, size: 100, expectedSize: nil, filename: "A.DNG"), "a JPEG is not a DNG")
        XCTAssertNil(DownloadValidator.problem(header: [0, 0, 0, 0x20] + Array("ftypisom".utf8), size: 100, expectedSize: nil, filename: "A.MP4"))
        XCTAssertNotNil(DownloadValidator.problem(header: jpeg, size: 100, expectedSize: nil, filename: "A.MP4"))
    }

    // MARK: Pending state machine (cause 3)

    func testConfirmedDeliveryMarksDownloadedOnlyAfterPhotos() async throws {
        let sender = FakeWirelessSender()
        let deliveries = self.deliveries!
        var pendingAtSend = 0
        sender.onSend = { pendingAtSend = deliveries.pending().count }
        let item = photo("DJI_0001.JPG")
        let result = await transfer(sender).transfer(WirelessUnit(primary: item, raw: nil), plan: toPhotos, download: writer())
        XCTAssertEqual(result.outcome, .inPhotos(.confirmed))
        XCTAssertEqual(pendingAtSend, 1, "recorded as pending before the Photos add")
        XCTAssertTrue(store.downloadedIDs(for: .djiAction6).contains(item.id))
        XCTAssertTrue(deliveries.pending().isEmpty)
        XCTAssertEqual(deliveries.delivered(item.id, camera: .djiAction6), .photosConfirmed)
        XCTAssertEqual(deliveries.record(for: result.localFiles[0])?.check, nil, "records come from PhotoExporter (faked here)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.localFiles[0].path), "the file is never deleted here")
    }

    func testFailedAddStaysPendingAndIsRetried() async throws {
        let sender = FakeWirelessSender()
        sender.answers = [.notKept(PhotosVerifier.notKeptReason)]
        let item = photo("DJI_0002.JPG")
        let first = await transfer(sender).transfer(WirelessUnit(primary: item, raw: nil), plan: toPhotos, download: writer())
        XCTAssertEqual(first.outcome, .waitingForPhotos(PhotosVerifier.notKeptReason))
        XCTAssertFalse(store.downloadedIDs(for: .djiAction6).contains(item.id), "never 'downloaded' without Photos")
        XCTAssertEqual(deliveries.pending().first?.attempts, 1)
        XCTAssertTrue(deliveries.pendingKeys(camera: .djiAction6).contains(item.id), "not new: finished from this app's copy")
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.localFiles[0].path), "kept in this app")

        let retry = await transfer(sender).finishPending()
        XCTAssertEqual(retry.map(\.outcome), [.inPhotos(.confirmed)])
        XCTAssertTrue(store.downloadedIDs(for: .djiAction6).contains(item.id))
        XCTAssertTrue(deliveries.pending().isEmpty)
        XCTAssertEqual(sender.calls, 2, "no second download: the copy in the app was used")
    }

    func testAppEndedBetweenDownloadAndPhotosFinishesOnNextLaunch() async throws {
        let crashing = FakeWirelessSender()
        crashing.error = CancellationError()
        let item = photo("DJI_0003.JPG")
        _ = await transfer(crashing).transfer(WirelessUnit(primary: item, raw: nil), plan: toPhotos, download: writer())
        XCTAssertFalse(store.downloadedIDs(for: .djiAction6).contains(item.id))

        // Next launch: a new store instance reads the pending list from disk.
        deliveries = makeDeliveries()
        XCTAssertEqual(deliveries.pending().count, 1)
        XCTAssertTrue(WirelessSession.finishingLine(deliveries.pending(), camera: .djiAction6)
            .hasPrefix("Finishing 1 photo from DJI Osmo Action 6 that were downloaded but not yet added to Photos"))
        let fine = FakeWirelessSender()
        let results = await transfer(fine).finishPending()
        XCTAssertEqual(results.map(\.outcome), [.inPhotos(.confirmed)])
        XCTAssertTrue(store.downloadedIDs(for: .djiAction6).contains(item.id))
    }

    func testAddOnlyAccessIsSentNotImported() async throws {
        let sender = FakeWirelessSender()
        sender.answers = [.unconfirmed]
        let item = photo("DJI_0004.JPG")
        var session = WirelessSession(camera: .djiAction6, origin: .download)
        session.results = [await transfer(sender).transfer(WirelessUnit(primary: item, raw: nil), plan: toPhotos, download: writer())]
        XCTAssertEqual(deliveries.delivered(item.id, camera: .djiAction6), .photosUnconfirmed)
        XCTAssertEqual(session.line, "1 photo sent to Photos (can\u{2019}t check: this app can only add to Photos)")
        XCTAssertFalse(session.line.contains("added to Photos"))
    }

    func testDJIVideosStayInTheAppAndSayWhere() async throws {
        let sender = FakeWirelessSender()
        let t = transfer(sender)
        var session = WirelessSession(camera: .djiAction6, origin: .download)
        session.results.append(await t.transfer(WirelessUnit(primary: photo("DJI_0005.JPG"), raw: photo("DJI_0005.DNG")), plan: toPhotos,
                                                download: writer()))
        session.results.append(await t.transfer(WirelessUnit(primary: photo("DJI_0006.MP4"), raw: nil), plan: toPhotos,
                                                download: writer(Data([0, 0, 0, 0x20] + Array("ftypisom".utf8)))))
        XCTAssertEqual(sender.calls, 1, "the video is not sent")
        XCTAssertEqual(sender.sent.count, 2, "JPEG and RAW as one item")
        XCTAssertEqual(session.line, "1 photo added to Photos (album \u{201C}Trip\u{201D}) \u{00B7} 1 video kept in this app")
        XCTAssertEqual(session.countsLine, "2 items (3 files: 1 RAW+JPEG pair, 1 video)")
        XCTAssertEqual(session.videosKeptOut.count, 1)
        XCTAssertEqual(session.placementLine,
                       "Photos \u{2192} Photos library, album \u{201C}Trip\u{201D} \u{00B7} Videos \u{2192} kept in this app")
        XCTAssertTrue(store.downloadedIDs(for: .djiAction6).contains(photo("DJI_0006.MP4").id), "its destination is this app")
    }

    func testEmptyDownloadIsAFailureAndStaysNew() async throws {
        let sender = FakeWirelessSender()
        let item = photo("DJI_0007.JPG", size: 4_000_000)
        let t = WirelessTransfer(camera: .djiAction6, store: store, deliveries: deliveries, sender: sender)
        let result = await t.transfer(WirelessUnit(primary: item, raw: nil), plan: toPhotos, download: writer(Data()))
        XCTAssertEqual(result.outcome, .downloadFailed(WirelessTransfer.downloadFailedPrefix + "the camera sent 0 bytes."))
        XCTAssertEqual(sender.calls, 0)
        XCTAssertFalse(store.downloadedIDs(for: .djiAction6).contains(item.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.destination(for: item, camera: .djiAction6).path))
    }

    func testFileRemovedFromAppIsOfferedAgain() async throws {
        let sender = FakeWirelessSender()
        sender.answers = [.notKept("no")]
        let item = photo("DJI_0008.JPG")
        let first = await transfer(sender).transfer(WirelessUnit(primary: item, raw: nil), plan: toPhotos, download: writer())
        try FileManager.default.removeItem(at: first.localFiles[0])
        let retry = await transfer(sender).finishPending()
        if case .downloadFailed = retry.first?.outcome {} else { XCTFail("expected a failure") }
        XCTAssertTrue(deliveries.pending().isEmpty)
        XCTAssertFalse(store.downloadedIDs(for: .djiAction6).contains(item.id))
    }

    @MainActor
    func testWaitingFilesAreNotNewAndNotDownloadedBefore() {
        let model = CameraBrowserViewModel(camera: .olympus, store: store, deliveries: deliveries)
        let waiting = photo("P1.JPG")
        let done = photo("P2.JPG")
        deliveries.addPending(.init(files: ["OM System OM-3/x/P1.JPG"], camera: CameraModel.olympus.rawValue,
                                    remoteKeys: WirelessTransfer.keys([waiting]), kind: .photo, downloadedAt: Date()))
        store.markDownloaded(done.id, camera: .olympus)
        deliveries.markDelivered([done.id], camera: .olympus, as: .photosConfirmed)
        model.refreshDeliveryState()
        model.photos = [waiting, done, photo("P3.JPG")]
        XCTAssertEqual(model.newPhotos.map(\.filename), ["P3.JPG"])
        XCTAssertEqual(model.deliveryState(waiting), .waitingForPhotos)
        XCTAssertEqual(model.deliveryState(done), .inPhotos)
        XCTAssertNotEqual(model.deliveryState(waiting).label, "Downloaded before")
    }

    // MARK: History (item 4)

    func testWirelessSessionIsRecordedInImportHistory() async throws {
        let sender = FakeWirelessSender()
        sender.answers = [.confirmed, .notKept("Photos did not keep this item.")]
        let t = transfer(sender)
        var session = WirelessSession(camera: .djiAction6, origin: .autoTransfer)
        session.results.append(await t.transfer(WirelessUnit(primary: photo("A.JPG"), raw: nil), plan: toPhotos, download: writer()))
        session.results.append(await t.transfer(WirelessUnit(primary: photo("B.JPG"), raw: nil), plan: toPhotos, download: writer()))
        let history = ImportHistoryStore(fileURL: root.appendingPathComponent("history.json"))
        let log = ImportLog(fileURL: root.appendingPathComponent("log.txt"))
        session.record(history: history, log: log)
        let entry = try XCTUnwrap(history.entries().first)
        XCTAssertEqual(entry.sourceName, "DJI Osmo Action 6 (auto-transfer)")
        XCTAssertEqual(entry.outcome, .finishedWithProblems)
        XCTAssertEqual(entry.origin, "autoTransfer")
        XCTAssertEqual(entry.headline, "1 photo added to Photos (album \u{201C}Trip\u{201D}) \u{00B7} 1 item downloaded but not in Photos yet (kept in this app)")
        XCTAssertEqual(entry.problems.count, 1)
        XCTAssertTrue(entry.reportText().contains("Counts: 2 items"))
        XCTAssertFalse(log.lines().isEmpty)
    }

    func testCountsPeopleCanReconcile() {
        XCTAssertEqual(ImportCounts.line(items: 3, files: 3, pairs: 0, videos: 0), "3 items")
        XCTAssertEqual(ImportCounts.line(items: 10, files: 20, pairs: 10, videos: 0), "10 items (20 files: 10 RAW+JPEG pairs)")
        var summary = ImportRunSummary()
        summary.imported = 12
        summary.importedFiles = 17
        summary.importedPairs = 5
        summary.unconfirmed = 2
        XCTAssertEqual(summary.line, "12 imported (17 files: 5 RAW+JPEG pairs), 2 of them sent to Photos (can\u{2019}t check: this app can only add to Photos).")
        XCTAssertEqual(summary.countsLine, "12 items (17 files: 5 RAW+JPEG pairs)")
    }

    // MARK: On iPhone (item 5)

    private func link(_ name: String, asset: String, camera: CameraModel = .djiAction6) -> PhotoLink {
        PhotoLink(localIdentifier: asset, camera: camera, originalFilename: name, captureTime: nil, state: .jpegOnly, createdWithReadWrite: true)
    }

    func testOnIPhoneStatusPerItem() {
        let record = AppFileDeliveries.Record(path: "DJI Osmo Action 6/a/A.JPG", asset: "a1", check: .confirmed, album: nil, at: Date())
        let gone = AppFileDeliveries.Record(path: "DJI Osmo Action 6/a/G.JPG", asset: "g1", check: .confirmed, album: nil, at: Date())
        let library = [LibraryAssetRecord(id: "v1", filenames: ["V.MP4"], created: 1_000, width: 1, height: 1)]
        let knowledge = PhotosKnowledge(records: [record.path: record, gone.path: gone], links: [link("L.JPG", asset: "l1")],
                                        existingAssets: ["a1", "l1"], library: library)
        func facts(_ name: String) -> AppFileFacts {
            AppFileFacts(relativePath: "DJI Osmo Action 6/a/\(name)", name: name, camera: .djiAction6, captureSecond: nil)
        }
        XCTAssertEqual(knowledge.status(facts("A.JPG")), .inPhotos(confirmed: true))
        XCTAssertEqual(knowledge.status(facts("G.JPG")), .onlyHere, "deleted from Photos since")
        XCTAssertEqual(knowledge.status(facts("L.JPG")), .inPhotos(confirmed: true), "older downloads by their link")
        XCTAssertEqual(knowledge.status(facts("V.MP4")), .inPhotos(confirmed: true), "found in the library index")
        XCTAssertEqual(knowledge.status(facts("N.JPG")), .onlyHere)
        let blind = PhotosKnowledge(records: [:], links: [], existingAssets: nil, library: nil)
        XCTAssertEqual(blind.status(facts("N.JPG")), .unknown)
        XCTAssertEqual(LibraryWording.header(total: 34, inPhotos: 20, onlyHere: 14, unknown: 0),
                       "Kept in this app: 20 also in Photos \u{00B7} 14 only in this app")
        XCTAssertFalse(LibraryWording.header(total: 3, inPhotos: 3, onlyHere: 0, unknown: 0).contains("not in Photos"))
    }

    // MARK: Recovery for earlier versions

    func testMarkedDownloadedWithoutDeliveryIsOfferedAgain() {
        let lost = photo("DJI_0100.JPG")
        let kept = photo("DJI_0101.JPG")
        let inPhotos = photo("DJI_0102.JPG")
        let waiting = photo("DJI_0103.JPG")
        let all = [lost, kept, inPhotos, waiting, photo("DJI_0104.JPG")]
        let downloaded = Set([lost, kept, inPhotos, waiting].map(\.id))
        let result = DownloadReconciler.unconfirmed(listed: all, downloaded: downloaded, pendingKeys: [waiting.id],
                                                    delivered: { _ in false },
                                                    hasLocalCopy: { $0 == kept },
                                                    inPhotos: { $0 == inPhotos })
        XCTAssertEqual(result, [lost])
    }

    func testOneTimeRepairFindsBothCases() throws {
        let folder = root.appendingPathComponent("Documents/DJI Osmo Action 6/sd1/100MEDIA", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var files: [LocalFile] = []
        for name in ["DJI_0200.JPG", "DJI_0200.DNG", "DJI_0201.JPG", "DJI_0202.MP4"] {
            let url = folder.appendingPathComponent(name)
            try jpegBytes.write(to: url)
            files.append(LocalFile(url: url, camera: .djiAction6, size: 6, modified: Date()))
        }
        let facts = PhotosKnowledgeLoader.facts(for: files, deliveries: deliveries)
        let knowledge = PhotosKnowledge(records: [:], links: [link("DJI_0201.JPG", asset: "x")], existingAssets: ["x"], library: [])
        let finding = DeliveryRepair.scan(camera: .djiAction6, files: files, facts: facts, knowledge: knowledge, deliveries: deliveries,
                                          destination: .photos, videosToPhotos: false,
                                          downloadedIDs: ["sd1/DCIM/100MEDIA/DJI_0200.JPG", "sd1/DCIM/100MEDIA/DJI_0300.JPG", "x|1|2"])
        XCTAssertEqual(finding.notAddedItems, 1, "the pair; the linked JPEG is in Photos; the video stays by choice")
        XCTAssertEqual(finding.neverConfirmed, 1, "DJI_0300 is neither here nor in Photos")
        XCTAssertTrue(finding.message.contains("1 item downloaded from DJI Osmo Action 6 were never added to Photos") ||
                      finding.message.contains("1 item downloaded from DJI Osmo Action 6"))
        XCTAssertTrue(finding.message.contains("They should still be on the camera: connect it to get them again"))
        let appOnly = DeliveryRepair.scan(camera: .djiAction6, files: files, facts: facts, knowledge: knowledge, deliveries: deliveries,
                                          destination: .appOnly, videosToPhotos: false, downloadedIDs: [])
        XCTAssertTrue(appOnly.isEmpty, "files meant to stay in the app are never offered")
    }

    // MARK: Engine (items 1, 6, 7)

    private func source(_ names: [String]) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var data: [String: Data] = [:]
        for (index, name) in names.enumerated() {
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name,
                                  kind: ImportMediaKind.classify(name) ?? .photo, size: 100 + Int64(index),
                                  captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 10)))
            items.append(item)
            data[item.id] = Data(repeating: UInt8(index + 1), count: 100 + index)
        }
        return InMemoryImportSource(items: items, files: data)
    }

    private func engine(_ source: ImportSource, _ destination: ImportDestination) -> ImportEngine {
        ImportEngine(source: source, destination: destination,
                     journal: ImportJournal(directory: root.appendingPathComponent("journal")),
                     ledger: ImportLedger(fileURL: root.appendingPathComponent("ledger.jsonl")),
                     log: ImportLog(fileURL: root.appendingPathComponent("log.txt")),
                     stagingRoot: root.appendingPathComponent("staging"),
                     freeSpace: { nil })
    }

    func testEngineCountsOnlyItemsPhotosKept() async throws {
        let src = source(["A.JPG", "B.JPG", "C.JPG", "C.ORF"])
        let destination = CheckingDestination()
        destination.checks = ["DCIM/100/B.JPG": .notKept(PhotosVerifier.notKeptReason), "DCIM/100/C.JPG+DCIM/100/C.ORF": .unconfirmed]
        destination.missedAlbum = ["DCIM/100/A.JPG"]
        let e = engine(src, destination)
        let units = ImportPlanner.units(for: src.items, options: ImportOptions())
        let (summary, final) = await e.run(state: try e.begin(units: units, options: ImportOptions()), units: units,
                                           isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(summary.imported, 2)
        XCTAssertEqual(summary.failed.map(\.reason), [PhotosVerifier.notKeptReason])
        XCTAssertEqual(summary.unconfirmed, 1)
        XCTAssertEqual(summary.importedPairs, 1)
        XCTAssertEqual(summary.importedFiles, 3)
        XCTAssertNotNil(summary.albumProblem, "an album that was not applied is said")
        XCTAssertEqual(summary.notInAlbumAssets.count, 1)
        XCTAssertFalse(e.ledger.entries().contains { $0.identity.filename.uppercased() == "B.JPG" }, "not recorded as imported")
        XCTAssertTrue(final.remaining(includingFailed: true).contains("DCIM/100/B.JPG"), "retryable")
        let entry = ImportHistoryEntry(state: final, summary: summary, destination: "x")
        XCTAssertEqual(entry.unconfirmed, 1)
        XCTAssertNotNil(entry.albumProblem)
        let went = ImportDestinationSummary.actual(kind: .photos, summary: summary, keepCopy: false, fallback: "now")
        XCTAssertTrue(went.hasPrefix("Photos library, album \u{201C}Used\u{201D}"), went)
    }

    func testPhotosImportIgnoresFilesAndShareRecords() throws {
        let ledger = ImportLedger(fileURL: root.appendingPathComponent("l.jsonl"))
        let src = source(["A.JPG", "B.JPG", "C.JPG"])
        let ids = src.items.map(\.identity)
        try ledger.append([
            ImportLedger.Entry(identity: ids[0], importedAt: Date(), destination: .photos, assetIdentifier: "a", confirmed: true),
            ImportLedger.Entry(identity: ids[1], importedAt: Date(), destination: .appFolder, assetIdentifier: nil),
            ImportLedger.Entry(identity: ids[2], importedAt: Date(), destination: .share, assetIdentifier: nil)
        ])
        let photos = ledger.provider(forImportTo: .photos)
        XCTAssertNotNil(photos.importedReason(for: src.items[0]))
        XCTAssertNil(photos.importedReason(for: src.items[1]), "saved to Files is never hidden from a Photos import")
        XCTAssertNil(photos.importedReason(for: src.items[2]), "share is not an import")
        XCTAssertNil(ledger.provider().importedReason(for: src.items[2]))
    }

    // MARK: Camera clock (item 9)

    func testCameraClockWarning() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertNil(CameraClockCheck.check(dates: [now.addingTimeInterval(-3600)], now: now, calendar: utc))
        let reset = utc.date(from: DateComponents(year: 2020, month: 1, day: 1, hour: 0, minute: 5))!
        let old = CameraClockCheck.check(dates: [reset, reset.addingTimeInterval(60)], now: now, calendar: utc)
        XCTAssertEqual(old?.day, utc.startOfDay(for: reset))
        XCTAssertEqual(old?.isFuture, false)
        XCTAssertTrue(old?.message.hasPrefix("This camera's clock looks wrong") == true)
        XCTAssertTrue(old?.message.contains("Recently Saved") == true)
        XCTAssertEqual(CameraClockCheck.check(dates: [now.addingTimeInterval(5 * 86400)], now: now, calendar: utc)?.isFuture, true)
    }
}

/// A Photos-like destination whose read-back answer is chosen per unit.
final class CheckingDestination: ImportDestination {
    let kind: ImportDestinationKind = .photos
    let keepsStagedFiles = false
    let supportsBatch = true
    var checks: [String: PhotosCheck] = [:]
    var missedAlbum: Set<String> = []
    private var counter = 0

    func deliver(_ unit: ImportUnit, stagedFiles: [URL], camera: CameraModel?) async throws -> ImportReceipt {
        let receipts = try await deliverBatch([ImportDeliveryRequest(unit: unit, stagedFiles: stagedFiles, camera: camera)], willCommit: { _ in })
        return receipts[unit.id] ?? ImportReceipt()
    }

    func deliverBatch(_ batch: [ImportDeliveryRequest],
                      willCommit: @escaping ([String: String]) -> Void) async throws -> [String: ImportReceipt] {
        var receipts: [String: ImportReceipt] = [:]
        var identifiers: [String: String] = [:]
        for request in batch {
            counter += 1
            identifiers[request.unit.id] = "asset-\(counter)"
        }
        willCommit(identifiers)
        for request in batch {
            let missed = missedAlbum.contains(request.unit.id)
            receipts[request.unit.id] = ImportReceipt(assetIdentifier: identifiers[request.unit.id], files: [],
                                                      check: checks[request.unit.id] ?? .confirmed,
                                                      album: missed ? nil : "Used", albumID: "album-1",
                                                      albumProblem: missed ? "1 item added to Photos, but not to album \u{201C}Used\u{201D}: test" : nil,
                                                      notInAlbum: missed)
        }
        return receipts
    }

    func assetExists(_ identifier: String) -> Bool? { true }
}

final class CardImportRoutingTests: XCTestCase {
    func testRoutingForNoneOneAndMany() {
        XCTAssertEqual(CardImportRouting.decide(sourceIDs: []), .noneFound)
        XCTAssertEqual(CardImportRouting.decide(sourceIDs: ["card-1"]), .open("card-1"))
        XCTAssertEqual(CardImportRouting.decide(sourceIDs: ["card-1", "camera-2"]), .chooseFromList)
        let dji = CardImportRouting.noneFoundMessage(camera: .djiAction6)
        XCTAssertTrue(dji.hasPrefix("Connect the card reader or the camera's USB-C cable"), "the heading above says nothing was found")
        XCTAssertTrue(dji.contains("USB Mode"))
    }
}
