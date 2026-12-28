import XCTest
@testable import CameraTransfer

/// Plays a camera's HTTP file server for `downloadResumable` (installed as the only protocol class of
/// the session under test, so nothing reaches a socket). Synthetic bytes only.
final class CameraFileStubProtocol: URLProtocol {
    struct Behaviour {
        var data = Data()
        /// Send Content-Length with GET answers.
        var sendsLength = true
        /// The first full GET ends cleanly after this many bytes (the camera's Wi-Fi went to sleep).
        var firstAnswerCutAt: Int?
        /// HEAD answers with this Content-Length (nil: none).
        var headLength: Int64?
        /// A ranged GET answers from byte 0 whatever was asked.
        var wrongRangeStart = false
        /// Ranged GETs honour an end ("bytes=99-99") and a 416 names the total ("bytes */1000").
        var honoursRangeEnd = false
    }

    private static let lock = NSLock()
    private static var behaviour = Behaviour()
    private static var log: [String] = []
    private static var fullAnswers = 0

    static func reset(_ value: Behaviour) {
        lock.lock(); behaviour = value; log = []; fullAnswers = 0; lock.unlock()
    }

    static var requests: [String] { lock.lock(); defer { lock.unlock() }; return log }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let method = request.httpMethod ?? "GET"
        let range = request.value(forHTTPHeaderField: "Range")
        Self.lock.lock()
        Self.log.append(method + (range.map { " " + $0 } ?? ""))
        let behaviour = Self.behaviour
        var fullIndex = 0
        if method == "GET" && range == nil { Self.fullAnswers += 1; fullIndex = Self.fullAnswers }
        Self.lock.unlock()
        let data = behaviour.data
        if method == "HEAD" {
            var headers: [String: String] = [:]
            if let length = behaviour.headLength { headers["Content-Length"] = "\(length)" }
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        var status = 200
        var body = data
        var headers: [String: String] = [:]
        if let range, behaviour.honoursRangeEnd {
            let spec = range.replacingOccurrences(of: "bytes=", with: "").split(separator: "-", omittingEmptySubsequences: false)
            let start = Int(spec.first ?? "") ?? 0
            let end = spec.count > 1 ? Int(spec[1]) : nil
            guard start < data.count else {
                let response = HTTPURLResponse(url: url, statusCode: 416, httpVersion: "HTTP/1.1",
                                               headerFields: ["Content-Range": "bytes */\(data.count)"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            let last = min(end ?? data.count - 1, data.count - 1)
            status = 206
            body = data.subdata(in: start..<(last + 1))
            headers["Content-Range"] = "bytes \(start)-\(last)/\(data.count)"
        } else if let range, let requested = Int(range.replacingOccurrences(of: "bytes=", with: "").replacingOccurrences(of: "-", with: "")) {
            let start = behaviour.wrongRangeStart ? 0 : requested
            guard start < data.count else {
                let response = HTTPURLResponse(url: url, statusCode: 416, httpVersion: "HTTP/1.1", headerFields: [:])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            status = 206
            body = data.subdata(in: start..<data.count)
            headers["Content-Range"] = "bytes \(start)-\(data.count - 1)/\(data.count)"
        } else if fullIndex == 1, let cut = behaviour.firstAnswerCutAt {
            body = data.prefix(cut)
        }
        if behaviour.sendsLength { headers["Content-Length"] = "\(body.count)" }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Audit finding 10: a Wi-Fi download is only taken as complete when its size is known and right.
final class ResumableDownloadSizeTests: XCTestCase {
    private var directory: URL!
    private let file = URL(string: "http://192.168.0.1/DCIM/100/IMG_0001.JPG")!
    private let bytes = Data((0..<5_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("resumable-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func client() -> CameraHTTP {
        let http = CameraHTTP(baseURL: URL(string: "http://192.168.0.1")!, requestTimeout: 5)
        http.configuration.protocolClasses = [CameraFileStubProtocol.self]
        return http
    }

    private var destination: URL { directory.appendingPathComponent("IMG_0001.JPG") }

    /// No size anywhere and the camera closes the connection early but cleanly: the old code renamed
    /// the cut file into place as complete.
    func testAnEarlyCleanCloseWithNoSizeIsNotTakenAsComplete() async throws {
        CameraFileStubProtocol.reset(.init(data: bytes, sendsLength: false, firstAnswerCutAt: 1_000, headLength: nil))
        do {
            try await client().downloadResumable(from: file, to: destination, expectedSize: nil, progress: { _ in })
            XCTFail("a copy of unknown size was saved")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("did not say how big"), error.localizedDescription)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testTheSizeFromAHeadRequestCompletesACutDownload() async throws {
        CameraFileStubProtocol.reset(.init(data: bytes, sendsLength: false, firstAnswerCutAt: 1_000, headLength: Int64(5_000)))
        try await client().downloadResumable(from: file, to: destination, expectedSize: nil, progress: { _ in })
        XCTAssertEqual(try Data(contentsOf: destination), bytes)
        XCTAssertTrue(CameraFileStubProtocol.requests.contains("GET bytes=1000-"), "\(CameraFileStubProtocol.requests)")
    }

    /// Review item 6: no size in the listing, no Content-Length and no HEAD size (a DJI file over 4 GiB).
    /// A one-byte ranged GET at the last byte received gives the total: a complete copy is kept.
    func testARangeProbeConfirmsACompleteCopyOfUnknownSize() async throws {
        CameraFileStubProtocol.reset(.init(data: bytes, sendsLength: false, headLength: nil, honoursRangeEnd: true))
        try await client().downloadResumable(from: file, to: destination, expectedSize: nil, progress: { _ in })
        XCTAssertEqual(try Data(contentsOf: destination), bytes)
        XCTAssertEqual(CameraFileStubProtocol.requests, ["GET", "HEAD", "GET bytes=4999-4999"])
    }

    /// The same, but the camera closed the connection early: the probe's total reads the rest.
    func testARangeProbeCompletesACutCopyOfUnknownSize() async throws {
        CameraFileStubProtocol.reset(.init(data: bytes, sendsLength: false, firstAnswerCutAt: 1_000, headLength: nil, honoursRangeEnd: true))
        try await client().downloadResumable(from: file, to: destination, expectedSize: nil, progress: { _ in })
        XCTAssertEqual(try Data(contentsOf: destination), bytes)
        XCTAssertTrue(CameraFileStubProtocol.requests.contains("GET bytes=999-999"), "\(CameraFileStubProtocol.requests)")
        XCTAssertTrue(CameraFileStubProtocol.requests.contains("GET bytes=1000-"), "\(CameraFileStubProtocol.requests)")
    }

    func testAKnownSizeStillDownloadsInOneGo() async throws {
        CameraFileStubProtocol.reset(.init(data: bytes))
        try await client().downloadResumable(from: file, to: destination, expectedSize: Int64(bytes.count), progress: { _ in })
        XCTAssertEqual(try Data(contentsOf: destination), bytes)
        XCTAssertEqual(CameraFileStubProtocol.requests, ["GET"])
    }

    /// A resume answered with bytes from another offset was appended to the part file as if it
    /// continued it.
    func testARangeAnswerFromAnotherOffsetIsNotAppended() async throws {
        CameraFileStubProtocol.reset(.init(data: bytes, wrongRangeStart: true))
        let part = directory.appendingPathComponent(".IMG_0001.JPG.part")
        try bytes.prefix(800).write(to: part)
        try await client().downloadResumable(from: file, to: destination, expectedSize: Int64(bytes.count), progress: { _ in })
        XCTAssertEqual(try Data(contentsOf: destination), bytes, "started again, never spliced")
    }

    /// The camera gives no size and sends more than the listing said: never saved as that file.
    func testACopyLongerThanTheListedSizeIsRefused() async throws {
        CameraFileStubProtocol.reset(.init(data: bytes, sendsLength: false))
        do {
            try await client().downloadResumable(from: file, to: destination, expectedSize: 4_000, progress: { _ in })
            XCTFail("a copy of the wrong size was saved")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("5000 bytes instead of 4000"), error.localizedDescription)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    /// The camera's own size wins over a listing that disagrees (the copy matches what it sent).
    func testTheCamerasOwnSizeDecides() async throws {
        CameraFileStubProtocol.reset(.init(data: bytes))
        try await client().downloadResumable(from: file, to: destination, expectedSize: 4_000, progress: { _ in })
        XCTAssertEqual(try Data(contentsOf: destination), bytes)
    }

    func testSizeHelpers() {
        XCTAssertTrue(DownloadSizeCheck.agrees(expected: 10, actual: 10))
        XCTAssertFalse(DownloadSizeCheck.agrees(expected: 10, actual: 9))
        XCTAssertTrue(DownloadSizeCheck.agrees(expected: 1_000, actual: (1 << 32) + 1_000), "a 32-bit size that ran over 4 GiB")
        XCTAssertFalse(DownloadSizeCheck.agrees(expected: 1_000, actual: (1 << 32) + 999))
        XCTAssertEqual(DownloadSizeCheck.contentRange("bytes 100-199/1000")?.start, 100)
        XCTAssertEqual(DownloadSizeCheck.contentRange("bytes 100-199/1000")?.total, 1_000)
        XCTAssertNil(DownloadSizeCheck.contentRange("bytes 100-199/*")?.total)
        XCTAssertNil(DownloadSizeCheck.contentRange(nil))
        XCTAssertEqual(DownloadSizeCheck.probedTotal(status: 206, contentRange: "bytes 4999-4999/5000"), 5_000)
        XCTAssertEqual(DownloadSizeCheck.probedTotal(status: 416, contentRange: "bytes */5000"), 5_000)
        XCTAssertNil(DownloadSizeCheck.probedTotal(status: 200, contentRange: "bytes 0-0/5000"), "Range ignored")
        XCTAssertNil(DownloadSizeCheck.probedTotal(status: 206, contentRange: "bytes 0-0/*"))
        XCTAssertNil(DownloadSizeCheck.probedTotal(status: 416, contentRange: nil))
        XCTAssertNil(DJIMediaRecord.size(fromU32: 0))
        XCTAssertNil(DJIMediaRecord.size(fromU32: 0xFFFF_FFFF))
        XCTAssertEqual(DJIMediaRecord.size(fromU32: 4_000_000), 4_000_000)
    }

    func testACancelDuringASizeProbeIsACancelNotASizeError() async throws {
        // A failed probe is only "no size".
        let none: Int64? = try await DownloadSizeCheck.probe { throw URLError(.timedOut) }
        XCTAssertNil(none)
        let some: Int64? = try await DownloadSizeCheck.probe { 42 }
        XCTAssertEqual(some, 42)
        // A cancel is passed on as a cancel.
        for error in [CancellationError() as Error, URLError(.cancelled)] {
            do {
                let _: Int64? = try await DownloadSizeCheck.probe { throw error }
                XCTFail("a cancel must not read as \"no size\"")
            } catch {
                XCTAssertTrue(error is CancellationError, "\(error)")
            }
        }
        // The task itself was cancelled while the probe failed some other way.
        let task = Task { () -> Error? in
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                let _: Int64? = try await DownloadSizeCheck.probe { throw URLError(.networkConnectionLost) }
                return nil
            } catch {
                return error
            }
        }
        let thrown = await task.value
        XCTAssertTrue(thrown is CancellationError, "\(String(describing: thrown))")
    }
}
