import XCTest
import Network
@testable import CameraTransfer

/// Wireless transfer: offline gate edge cases, the FTP receiver, estimates and camera dates.
final class WirelessNightTests: XCTestCase {
    private var root: URL!
    private var session: FTPSession!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("WirelessNightTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        session = FTPSession(root: root, username: "camera", password: "secret")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: Offline gate

    /// Only IPv6 has a scope: "a.b.c.d%x" is a host name, and looking it up would leave the network.
    func testIPv4WithAScopeSuffixIsRefused() {
        XCTAssertNotNil(NetworkPolicy.check(host: "192.168.0.1%zz"))
        XCTAssertNotNil(NetworkPolicy.check(host: "10.0.0.1%"))
        XCTAssertNil(CameraHTTP.parseBaseURL("192.168.0.1%25zz"))
        // IPv6 scopes still pass.
        XCTAssertNil(NetworkPolicy.check(host: "fe80::1%en0"))
        XCTAssertNil(NetworkPolicy.check(host: "192.168.0.1"))
    }

    // MARK: FTP receiver

    private func replies(_ actions: [FTPAction]) -> [String] {
        actions.compactMap { if case .reply(let text) = $0 { return text } else { return nil } }
    }

    private func code(_ line: String) -> String {
        String((replies(session.handle(line: line)).last ?? "").prefix(3))
    }

    private func login() {
        XCTAssertEqual(code("USER camera"), "331")
        XCTAssertEqual(code("PASS secret"), "230")
    }

    private func openPassive() {
        _ = session.handle(line: "PASV")
        _ = session.passiveListenerReady(ipv4: "192.168.0.2", port: 50001, extended: false)
    }

    private func store(_ name: String) -> URL? {
        let actions = session.handle(line: "STOR \(name)")
        guard case .receiveFile(let part, _, _)? = actions.last else { return nil }
        return part
    }

    /// A second STOR while one is still running used to replace the first upload's record: the first
    /// part file was orphaned and the transport hung (no reply ever came).
    func testSecondTransferWhileOneRunsIsRefusedAndTheFirstIsKept() throws {
        login()
        openPassive()
        let first = try XCTUnwrap(store("A.JPG"))
        try Data("first".utf8).write(to: first)
        let second = session.handle(line: "STOR B.JPG")
        XCTAssertEqual(replies(second).first?.prefix(3), "425")
        XCTAssertFalse(second.contains { if case .receiveFile = $0 { return true } else { return false } })
        XCTAssertEqual(code("LIST"), "425", "no listing on the busy data channel either")
        let result = session.storeFinished(success: true)
        XCTAssertEqual(result.savedFile?.lastPathComponent, "A.JPG")
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("A.JPG"), encoding: .utf8), "first")
        // Free again afterwards.
        openPassive()
        XCTAssertNotNil(store("B.JPG"))
        session.transferAborted()
        openPassive()
        XCTAssertNotNil(store("C.JPG"), "an aborted transfer frees the channel")
    }

    /// RFC 2577: active mode only back to the control connection's host, never a privileged port.
    func testActiveModeOnlyToThePeerAndAnUnprivilegedPort() {
        session.peerAddress = "192.168.0.5"
        login()
        XCTAssertEqual(code("PORT 192,168,0,9,4,1"), "504", "another host on the network")
        XCTAssertEqual(code("EPRT |1|192.168.0.9|6275|"), "504")
        XCTAssertEqual(code("PORT 192,168,0,5,0,80"), "504", "a privileged port")
        let ok = session.handle(line: "PORT 192,168,0,5,4,1")
        XCTAssertEqual(ok.first, .connectActive(host: "192.168.0.5", port: 1025))
        XCTAssertEqual(code("EPRT |1|192.168.0.5|6275|"), "200")
    }

    /// The camera missed the 226 and sent the same file again: kept once (not added to Photos twice).
    func testTheSameFileSentTwiceIsKeptOnce() throws {
        login()
        openPassive()
        try Data("same bytes".utf8).write(to: try XCTUnwrap(store("DSC1.JPG")))
        XCTAssertEqual(session.storeFinished(success: true).savedFile?.lastPathComponent, "DSC1.JPG")
        openPassive()
        let part = try XCTUnwrap(store("DSC1.JPG"))
        try Data("same bytes".utf8).write(to: part)
        let again = session.storeFinished(success: true)
        XCTAssertNil(again.savedFile, again.reply)
        XCTAssertTrue(again.reply.hasPrefix("226"), again.reply)
        XCTAssertFalse(FileManager.default.fileExists(atPath: part.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("DSC1-2.JPG").path))
        // Different bytes under the same name are a different photo: kept under the next free name.
        openPassive()
        try Data("other bytes".utf8).write(to: try XCTUnwrap(store("DSC1.JPG")))
        XCTAssertEqual(session.storeFinished(success: true).savedFile?.lastPathComponent, "DSC1-2.JPG")
    }

    /// A legal 250-byte name: its part file must still be a legal name (at most 255 bytes).
    func testALongNameStillGetsALegalPartFile() throws {
        login()
        openPassive()
        let name = String(repeating: "a", count: 246) + ".JPG"
        let part = try XCTUnwrap(store(name))
        XCTAssertLessThanOrEqual(part.lastPathComponent.utf8.count, 255)
        XCTAssertNoThrow(try Data("x".utf8).write(to: part))
        XCTAssertEqual(session.storeFinished(success: true).savedFile?.lastPathComponent, name)
    }

    func testNamesWithControlCharactersAreRefused() {
        XCTAssertNil(session.resolve("a\rb.jpg"))
        XCTAssertNil(session.resolve("a\u{7F}.jpg"))
        XCTAssertNotNil(session.resolve("DSC 0001.JPG"))
    }

    /// The controller drops its reference right after stop(): the listener must still be stopped.
    func testStoppingTheServerStopsItEvenWhenReleasedAtOnce() throws {
        let port = UInt16.random(in: 52000...58000)
        let started = expectation(description: "started")
        let stopped = expectation(description: "stopped")
        var server: FTPServer? = FTPServer(port: port, root: root, username: "u", password: "p") { event in
            switch event {
            case .started: started.fulfill()
            case .stopped: stopped.fulfill()
            default: break
            }
        }
        try server?.start()
        wait(for: [started], timeout: 5)
        server?.stop()
        server = nil
        wait(for: [stopped], timeout: 3)
    }

    // MARK: Estimates

    private func file(_ name: String, size: Int64?) -> RemotePhoto {
        RemotePhoto(folder: "100TEST", filename: name, size: size)
    }

    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: 1_000_000 + seconds) }

    /// The camera slept at the end and the run waited a minute before giving up: that minute is not
    /// the link's speed (it made the next import's estimate several times too long).
    func testATrailingStallIsNotRememberedAsSlowSpeed() {
        var meter = WirelessThroughput()
        meter.record(bytesDone: 0, at: at(0))
        for second in 1...10 { meter.record(bytesDone: Double(second) * 2_000_000, at: at(Double(second))) }
        for second in stride(from: 12, through: 70, by: 2) { meter.record(bytesDone: 20_000_000, at: at(Double(second))) }
        XCTAssertEqual(meter.overallRate ?? 0, 2_000_000, accuracy: 1)

        var estimate = WirelessDownloadEstimate(files: [file("A.JPG", size: 100_000_000)], listed: [])
        estimate.tick(at: at(0))
        for second in 1...10 { estimate.progress(file: "100TEST/A.JPG", fraction: Double(second) * 0.02, at: at(Double(second))) }
        for second in stride(from: 12, through: 70, by: 2) { estimate.tick(at: at(Double(second))) }
        XCTAssertEqual(estimate.measuredRate ?? 0, 2_000_000, accuracy: 1)
    }

    /// Under the JPEG filter the videos stay on the camera too, and the line says so.
    func testJPEGOnlyLineSaysVideosStayToo() throws {
        let files = [file("R1.JPG", size: 10_000_000), file("R1.DNG", size: 30_000_000), file("V1.MOV", size: 500_000_000)]
        let sizes = WirelessSizeGuess(listed: files)
        let all = WirelessImportPlanText.cost(of: files, sizes: sizes, bytesPerSecond: 5_000_000)
        let jpegs = try XCTUnwrap(WirelessImportPlanText.jpegOnly(of: files))
        let jpegCost = WirelessImportPlanText.cost(of: jpegs, sizes: sizes, bytesPerSecond: 5_000_000)
        let line = try XCTUnwrap(WirelessImportPlanText.jpegOnlyLine(all: all, jpegOnly: jpegCost))
        XCTAssertTrue(line.hasSuffix("RAWs and videos stay on the camera."), line)
    }

    // MARK: Resume after a pause

    /// The person selected a photo rejected in Cull earlier; the download paused in the background.
    /// The resume used to take only "new" files, so that photo was dropped without a word.
    @MainActor
    func testResumeKeepsSelectedFilesThatAreNotNew() {
        let model = CameraBrowserViewModel(camera: .olympus)
        let rejected = RemotePhoto(folder: "/DCIM/100NIGHT", filename: "NIGHT1.JPG", size: 10)
        let plain = RemotePhoto(folder: "/DCIM/100NIGHT", filename: "NIGHT2.JPG", size: 10)
        model.photos = [rejected, plain]
        model.rejectedEarlierIDs = [rejected.id]
        XCTAssertFalse(model.newPhotos.contains(rejected), "precondition: not counted as new")
        let items = model.pausedDownloadItems(wanted: [rejected.id, plain.id])
        XCTAssertEqual(Set(items.map(\.id)), [rejected.id, plain.id])
        XCTAssertEqual(model.pausedDownloadItems(wanted: [plain.id]).map(\.id), [plain.id])
    }

    // MARK: Partial files

    /// A camera that lists a size of 0 gave nothing to compare with, so the JPEG end check must run:
    /// a cut-off JPEG was taken as whole.
    func testCutOffJPEGIsCaughtWhenTheListedSizeIsZero() throws {
        let full = WiFiFixtures.jpeg(7)
        let cut = full.prefix(full.count - 60)
        let url = root.appendingPathComponent("CUT.JPG")
        try cut.write(to: url)
        for listed in [Int64(0), -1] {
            let expected = RemotePhoto(folder: "/DCIM/100NIGHT", filename: "CUT.JPG", size: listed)
            XCTAssertEqual(DownloadValidator.problem(at: url, expected: expected), DownloadValidator.jpegCutOffMessage)
        }
        try full.write(to: url)
        XCTAssertNil(DownloadValidator.problem(at: url, expected: RemotePhoto(folder: "/DCIM/100NIGHT", filename: "CUT.JPG", size: 0)))
    }

    /// Every join (Ricoh, OM QR code, DJI) checks that this device really is on the camera's network.
    @MainActor
    func testJoinCheckNeedsANumericCameraAddress() {
        XCTAssertNotNil(CameraBrowserViewModel.cameraNetworkCheck(CameraHTTP.parseBaseURL("192.168.0.10")))
        XCTAssertNil(CameraBrowserViewModel.cameraNetworkCheck(nil))
        XCTAssertNil(CameraBrowserViewModel.cameraNetworkCheck(CameraHTTP.parseBaseURL("[::1]")))
    }

    // MARK: A full device

    /// URLSession reports a full device as "cannot write to file": the message blamed the Wi-Fi
    /// ("Move closer to the camera") instead of saying this device is full.
    func testAFullDeviceIsNamedNotBlamedOnTheWiFi() {
        let full: [Error] = [URLError(.cannotWriteToFile), URLError(.cannotCreateFile),
                             NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError),
                             POSIXError(.ENOSPC),
                             NSError(domain: NSCocoaErrorDomain, code: 4, userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOSPC)])]
        for error in full {
            let message = CameraError.userMessage(for: error, baseURL: nil)
            XCTAssertTrue(message.contains("is full"), message)
            XCTAssertFalse(message.contains("closer"), message)
        }
        XCTAssertFalse(CameraError.userMessage(for: URLError(.networkConnectionLost), baseURL: nil).contains("is full"))
        XCTAssertFalse(CameraError.isStorageFull(URLError(.timedOut)))
    }

    // MARK: Camera dates

    func testImpossibleFATDatesAreNotShiftedIntoTheNextMonth() {
        let utc = TimeZone(identifier: "UTC")!
        let feb31 = ((2026 - 1980) << 9) | (2 << 5) | 31
        XCTAssertNil(OlympusParser.decodeFATDateTime(date: feb31, time: 0, timeZone: utc))
        let feb28 = ((2026 - 1980) << 9) | (2 << 5) | 28
        XCTAssertNotNil(OlympusParser.decodeFATDateTime(date: feb28, time: 0, timeZone: utc))

        XCTAssertNil(DJIManifest.date(fromFAT: UInt32(feb31) << 16, timeZone: utc))
        XCTAssertNotNil(DJIManifest.date(fromFAT: UInt32(feb28) << 16, timeZone: utc))
        // Seconds are stored halved: 31 would be 62 seconds.
        XCTAssertNil(DJIManifest.date(fromFAT: (UInt32(feb28) << 16) | 31, timeZone: utc))
    }
}
