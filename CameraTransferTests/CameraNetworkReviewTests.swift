import XCTest
import Network
@testable import CameraTransfer

/// Fixes from the camera connections review (Photos duplicates, Ricoh partial copies, DJI write
/// pacing, FTP passive mode, Auto-Transfer joins, Ricoh discovery). Synthetic data only.
final class CameraNetworkReviewTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("netreview-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func world() -> (LibraryStore, AppFileDeliveries) {
        (LibraryStore(documentsURL: root.appendingPathComponent("Documents"), indexDirectory: root.appendingPathComponent("idx")),
         AppFileDeliveries(fileURL: root.appendingPathComponent("idx/deliveries.json"), documentsURL: root.appendingPathComponent("Documents")))
    }

    private let plan = WirelessPlan(destination: .photos, videosToPhotos: false)

    /// A Ricoh pair as its listing gives names only: no size, no date.
    private let ricohPair = WirelessUnit(primary: RemotePhoto(folder: "DCIM/100RICOH", filename: "R0000001.JPG"),
                                         raw: RemotePhoto(folder: "DCIM/100RICOH", filename: "R0000001.DNG"))

    private func real(_ url: URL?) -> String? {
        url?.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private final class Downloads {
        var names: [String] = []
        var urls: [String: URL] = [:]
        var failRAW = false
        var content = "old"
    }

    private func downloader(_ box: Downloads) -> WirelessTransfer.Downloader {
        { photo, url in
            if box.failRAW && photo.filename.hasSuffix(".DNG") { throw URLError(.networkConnectionLost) }
            box.names.append(photo.filename)
            box.urls[photo.filename] = url
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(box.content.utf8).write(to: url)
        }
    }

    // MARK: cameras-network-02: Photos kept the JPEG without its RAW

    func testAPairPhotosKeptWithoutItsRAWIsNotAddedAgainByItself() async throws {
        let photos = DeferringWirelessPhotos()
        photos.rawMissing = ["R0000001.JPG"]
        var reader = FakePhotosReader()
        reader.assets["asset-1"] = [.photo]
        let (store, deliveries) = world()
        let transfer = WirelessTransfer(camera: .ricoh, store: store, deliveries: deliveries, sender: photos,
                                        reader: reader, validate: { _, _ in nil })
        _ = await transfer.transfer(ricohPair, plan: plan, download: downloader(Downloads()))
        _ = await transfer.checkDeferredRAWs()
        XCTAssertEqual(photos.sends, 1)

        let again = await transfer.finishPending()
        XCTAssertEqual(photos.sends, 1, "the JPEG is still in Photos: no second item by itself")
        guard case .waitingForPhotos(let reason)? = again.first?.outcome else { return XCTFail("\(again)") }
        XCTAssertTrue(reason.contains("RAW"), reason)
        _ = await transfer.finishPending()
        XCTAssertEqual(photos.sends, 1, "nor on the next try")
        XCTAssertEqual(deliveries.pending(camera: .ricoh).count, 1, "still pending, its copies kept")

        // "Add Them to Photos": the person asked, as the reason says.
        _ = await transfer.finishPending(maxAttempts: Int.max, addAgainIfRAWMissing: true)
        XCTAssertEqual(photos.sends, 2)
    }

    // MARK: cameras-network-03: a Ricoh JPEG listed without a size

    func testARicohJPEGWithoutASizeIsUsedAgainAfterTheCameraSleptBeforeItsRAW() async throws {
        let (store, deliveries) = world()
        let transfer = WirelessTransfer(camera: .ricoh, store: store, deliveries: deliveries, sender: DeferringWirelessPhotos(),
                                        reader: FakePhotosReader(), validate: { _, _ in nil })
        let first = Downloads()
        first.failRAW = true
        _ = await transfer.transfer(ricohPair, plan: plan, download: downloader(first))
        XCTAssertEqual(first.names, ["R0000001.JPG"])

        let second = Downloads()
        let result = await transfer.transfer(ricohPair, plan: plan, download: downloader(second))
        XCTAssertEqual(second.names, ["R0000001.DNG"], "the JPEG already downloaded is used again")
        XCTAssertEqual(real(result.localFiles.first), real(first.urls["R0000001.JPG"]), "no second copy")
        XCTAssertTrue(deliveries.partialPaths().isEmpty)
    }

    func testARicohPartialThatNoLongerChecksOutIsReplacedNotDuplicated() async throws {
        let (store, deliveries) = world()
        let first = Downloads()
        first.failRAW = true
        _ = await WirelessTransfer(camera: .ricoh, store: store, deliveries: deliveries, sender: DeferringWirelessPhotos(),
                                   reader: FakePhotosReader(), validate: { _, _ in nil })
            .transfer(ricohPair, plan: plan, download: downloader(first))
        let oldCopy = try XCTUnwrap(first.urls["R0000001.JPG"])

        // The copy kept from the first attempt no longer checks out.
        let transfer = WirelessTransfer(camera: .ricoh, store: store, deliveries: deliveries, sender: DeferringWirelessPhotos(),
                                        reader: FakePhotosReader(),
                                        validate: { url, _ in (try? String(contentsOf: url, encoding: .utf8)) == "old" ? "cut off" : nil })
        let second = Downloads()
        second.content = "new"
        let result = await transfer.transfer(ricohPair, plan: plan, download: downloader(second))
        XCTAssertEqual(second.names, ["R0000001.JPG", "R0000001.DNG"])
        XCTAssertEqual(real(second.urls["R0000001.JPG"]), real(oldCopy), "downloaded again in its place, not beside it")
        XCTAssertEqual(try String(contentsOf: oldCopy, encoding: .utf8), "new")
        XCTAssertEqual(real(result.localFiles.first), real(oldCopy))
        XCTAssertTrue(deliveries.partialPaths().isEmpty, "no stale record left")
    }

    // MARK: cameras-network-08: DJI write pacing

    @MainActor
    func testDJIWritePauseNeverExceedsTheWriteGap() {
        XCTAssertEqual(DJIBLE.writeWait(gap: -3600), 0.06, accuracy: 0.0001, "a clock step back never means an hour's wait")
        XCTAssertEqual(DJIBLE.writeWait(gap: 0.02), 0.04, accuracy: 0.0001)
        XCTAssertEqual(DJIBLE.writeWait(gap: 0.06), 0)
        XCTAssertEqual(DJIBLE.writeWait(gap: 5), 0)
    }

    // MARK: cameras-network-01: Auto-Transfer with no permit to join

    private final class FakeHotspots: HotspotConfigurationRemoving {
        func removeConfiguration(forSSID ssid: String) {}
        func configuredSSIDs() async -> [String]? { [] }
    }

    @MainActor
    func testAJoinNobodyAskedForIsNotKeptAsAFailedJoin() async {
        let suite = "CameraNetworkReviewTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = CameraWiFiJoinCoordinator(defaults: defaults)
        let page = CameraBrowserViewModel(camera: .ricoh)
        page.joinCoordinator = coordinator
        page.networkKeeper = CameraNetworkKeeper(manager: FakeHotspots(), defaults: defaults)
        let asked = Downloads()
        page.hotspotJoin = { ssid, _, _ in
            asked.names.append(ssid)
            return .joined
        }
        let result = await page.joinCameraWiFi(ssid: "SAMPLE", passphrase: nil)
        XCTAssertEqual(result, .failed(CameraWiFiJoinCoordinator.noPermitReason))
        page.autoTransferCouldNotReachCamera()
        XCTAssertTrue(asked.names.isEmpty, "iOS was never asked")
        XCTAssertFalse(page.joinFailedUntilAsked, "so no \u{201C}couldn\u{2019}t join\u{201D}")
        XCTAssertFalse(coordinator.isFailedUntilAsked(.ricoh))
    }

    // MARK: cameras-network-05: one Ricoh discovery at a time

    @MainActor private final class FlightProbe {
        var runs = 0
        var release: CheckedContinuation<Void, Never>?
    }

    @MainActor
    func testASecondRicohDiscoveryWaitsForTheRunningOne() async throws {
        let flight = RicohSingleFlight()
        let probe = FlightProbe()
        let first = Task { @MainActor in
            try await flight.run {
                probe.runs += 1
                await withCheckedContinuation { probe.release = $0 }
            }
        }
        while probe.release == nil { await Task.yield() }
        let second = Task { @MainActor in
            try await flight.run { probe.runs += 1 }
        }
        for _ in 0..<20 { await Task.yield() }
        probe.release?.resume()
        try await first.value
        try await second.value
        XCTAssertEqual(probe.runs, 1, "the second caller shared the running discovery")
        try await flight.run { probe.runs += 1 }
        XCTAssertEqual(probe.runs, 2, "a later caller runs a new one")
    }

    // MARK: cameras-network-06: a new PASV drops a STOR still waiting for its data connection

    private final class LineClient: @unchecked Sendable {
        let connection: NWConnection
        private let queue = DispatchQueue(label: "CameraNetworkReviewTests.client")
        private var buffer = ""
        private var waiting: [(String) -> Void] = []
        private var lines: [String] = []

        init(port: UInt16) {
            connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            connection.start(queue: queue)
            receive()
        }

        private func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, complete, error in
                guard let self else { return }
                if let data { self.buffer += String(decoding: data, as: UTF8.self) }
                while let range = self.buffer.range(of: "\r\n") {
                    self.lines.append(String(self.buffer[..<range.lowerBound]))
                    self.buffer.removeSubrange(..<range.upperBound)
                }
                self.flush()
                if !complete && error == nil { self.receive() }
            }
        }

        private func flush() {
            while !lines.isEmpty, !waiting.isEmpty {
                waiting.removeFirst()(lines.removeFirst())
            }
        }

        func nextLine(_ done: @escaping (String) -> Void) {
            queue.async {
                self.waiting.append(done)
                self.flush()
            }
        }

        func send(_ line: String) {
            connection.send(content: Data((line + "\r\n").utf8), completion: .contentProcessed { _ in })
        }
    }

    private func line(_ client: LineClient, timeout: TimeInterval = 5) -> String? {
        let got = expectation(description: "line")
        var result: String?
        client.nextLine { result = $0; got.fulfill() }
        wait(for: [got], timeout: timeout)
        return result
    }

    func testANewPASVDropsAStoreStillWaitingForItsDataConnection() throws {
        let port = UInt16.random(in: 52000...58000)
        let started = expectation(description: "started")
        let server = FTPServer(port: port, root: root, username: "camera", password: "secret", limits: FTPLimits()) { event in
            if case .started = event { started.fulfill() }
        }
        try server.start()
        wait(for: [started], timeout: 5)
        defer { server.stop() }
        let client = LineClient(port: port)
        defer { client.connection.cancel() }
        XCTAssertEqual(line(client)?.prefix(3), "220")
        client.send("USER camera")
        XCTAssertEqual(line(client)?.prefix(3), "331")
        client.send("PASS secret")
        XCTAssertEqual(line(client)?.prefix(3), "230")
        client.send("PASV")
        XCTAssertEqual(line(client)?.prefix(3), "227")
        client.send("STOR A.JPG")
        XCTAssertEqual(line(client)?.prefix(3), "150")
        // The camera never reached that port and asks for a new one.
        client.send("PASV")
        XCTAssertEqual(line(client)?.prefix(3), "227")
        client.send("STOR B.JPG")
        XCTAssertEqual(line(client), "150 Opening BINARY mode data connection for B.JPG.",
                       "not \u{201C}\(FTPSession.busyReply)\u{201D}")
    }

    /// The same for PORT (active mode): a STOR still waiting for its data connection is dropped, so the next
    /// STOR is not refused as busy and the stale one never starts on the new connection.
    func testANewPORTDropsAStoreStillWaitingForItsDataConnection() throws {
        let port = UInt16.random(in: 52000...58000)
        let started = expectation(description: "started")
        let server = FTPServer(port: port, root: root, username: "camera", password: "secret", limits: FTPLimits()) { event in
            if case .started = event { started.fulfill() }
        }
        try server.start()
        wait(for: [started], timeout: 5)
        defer { server.stop() }
        // The camera's side of active mode: a port that accepts the data connection and holds it.
        let dataListener = try NWListener(using: .tcp, on: .any)
        final class Held: @unchecked Sendable { var connections: [NWConnection] = [] }
        let held = Held()
        let heldQueue = DispatchQueue(label: "CameraNetworkReviewTests.data")
        let listening = expectation(description: "listening")
        dataListener.stateUpdateHandler = { if case .ready = $0 { listening.fulfill() } }
        dataListener.newConnectionHandler = { incoming in
            held.connections.append(incoming)
            incoming.start(queue: heldQueue)
        }
        dataListener.start(queue: heldQueue)
        wait(for: [listening], timeout: 5)
        defer {
            dataListener.cancel()
            heldQueue.sync { held.connections.forEach { $0.cancel() } }
        }
        let dataPort = try XCTUnwrap(dataListener.port?.rawValue)

        let client = LineClient(port: port)
        defer { client.connection.cancel() }
        XCTAssertEqual(line(client)?.prefix(3), "220")
        client.send("USER camera")
        XCTAssertEqual(line(client)?.prefix(3), "331")
        client.send("PASS secret")
        XCTAssertEqual(line(client)?.prefix(3), "230")
        client.send("PASV")
        XCTAssertEqual(line(client)?.prefix(3), "227")
        client.send("STOR A.JPG")
        XCTAssertEqual(line(client)?.prefix(3), "150")
        // The camera never reached that port and switches to active mode.
        client.send("PORT 127,0,0,1,\(dataPort >> 8),\(dataPort & 0xFF)")
        XCTAssertEqual(line(client)?.prefix(3), "200")
        client.send("STOR B.JPG")
        XCTAssertEqual(line(client), "150 Opening BINARY mode data connection for B.JPG.",
                       "not \u{201C}\(FTPSession.busyReply)\u{201D}")
    }

    // MARK: cameras-network-07: a resend after auto mode removed the confirmed copy is not added again

    func testAResendOfAFilePhotosConfirmedIsRecognisedByNameAndContents() {
        var record = DeliveredFileRecord()
        let first = ExportedFileIdentity(size: 1200, modified: Date(timeIntervalSince1970: 1), sha256: "aa")
        // The resend is a new file on disk: same bytes, a new modification date.
        let resend = ExportedFileIdentity(size: 1200, modified: Date(timeIntervalSince1970: 99), sha256: "aa")
        XCTAssertFalse(record.contains(name: "DSC0001.JPG", identity: resend))
        record.insert(name: "DSC0001.JPG", identity: first)
        XCTAssertTrue(record.contains(name: "DSC0001.JPG", identity: resend))
        XCTAssertTrue(record.contains(name: "dsc0001.jpg", identity: resend))
        // A new photo under a reused name, or other bytes, is a new file.
        XCTAssertFalse(record.contains(name: "DSC0001.JPG",
                                       identity: ExportedFileIdentity(size: 1200, modified: Date(), sha256: "bb")))
        XCTAssertFalse(record.contains(name: "DSC0002.JPG", identity: resend))
    }
}
