import XCTest
import Photos
import ImageIO
import UniformTypeIdentifiers
@testable import CameraTransfer

/// A stand-in for a Photos resource data request. It can deliver chunks from many threads at once,
/// before `start` returns, slowly, or never finish; it records cancels and answers a cancel the way
/// Photos does (a completion with an error).
private final class FakeStream: PhotosResourceStreaming, @unchecked Sendable {
    enum Delivery { case serial, concurrent, insideStart }

    let chunks: [Data]
    let delivery: Delivery
    let finishError: Error?
    let finishes: Bool
    let delayPerChunk: TimeInterval
    private let lock = NSLock()
    private var cancelled = false
    private var _cancelCount = 0
    private var _startCount = 0
    private var _delivered = 0

    init(chunks: [Data], delivery: Delivery = .serial, finishError: Error? = nil, finishes: Bool = true,
         delayPerChunk: TimeInterval = 0) {
        self.chunks = chunks
        self.delivery = delivery
        self.finishError = finishError
        self.finishes = finishes
        self.delayPerChunk = delayPerChunk
    }

    var wasCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    var cancelCount: Int { lock.lock(); defer { lock.unlock() }; return _cancelCount }
    var startCount: Int { lock.lock(); defer { lock.unlock() }; return _startCount }
    var delivered: Int { lock.lock(); defer { lock.unlock() }; return _delivered }

    private func countDelivery() { lock.lock(); _delivered += 1; lock.unlock() }

    func start(onChunk: @escaping @Sendable (Data) -> Void,
               onFinish: @escaping @Sendable (Error?) -> Void) -> @Sendable () -> Void {
        lock.lock(); _startCount += 1; lock.unlock()
        let run = { [self] in
            switch delivery {
            case .concurrent:
                DispatchQueue.concurrentPerform(iterations: chunks.count) { index in
                    if !wasCancelled { onChunk(chunks[index]); countDelivery() }
                }
            case .serial, .insideStart:
                for chunk in chunks {
                    if wasCancelled { break }
                    if delayPerChunk > 0 { Thread.sleep(forTimeInterval: delayPerChunk) }
                    onChunk(chunk)
                    countDelivery()
                }
            }
            if wasCancelled {
                onFinish(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
            } else if finishes {
                onFinish(finishError)
            }
        }
        if delivery == .insideStart { run() } else { DispatchQueue.global().async(execute: run) }
        return { [self] in
            lock.lock()
            cancelled = true
            _cancelCount += 1
            lock.unlock()
        }
    }
}

final class PhotosResourceBytesTests: XCTestCase {
    private func chunks(_ count: Int, size: Int) -> [Data] {
        (0..<count).map { Data(repeating: UInt8($0 % 251), count: size) }
    }

    private func tempURL() -> URL { PhotosResourceBytes.temporaryFile(extension: "jpg") }

    // MARK: Cause: one growing Data held the whole original

    /// The old handler appended every chunk to one `Data`, so the whole original sat in memory and every
    /// growth needed a new, larger allocation (the allocation whose failure trapped in the reports).
    /// Streaming to a file holds at most one chunk.
    func testFileTargetHoldsOnlyOneChunkInMemory() {
        let url = tempURL()
        let collector = PhotosResourceCollector(.file(url, cap: 64 << 20))
        let parts = chunks(64, size: 256 * 1024)  // 16 MB in all
        for part in parts { collector.receive(part) }
        var outcome: PhotosResourceBytes.Outcome?
        collector.onDone { outcome = $0 }
        collector.finish(nil)
        guard case .file(let file, let bytes, true)? = outcome else { return XCTFail("\(String(describing: outcome))") }
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(bytes, 16 << 20)
        XCTAssertLessThanOrEqual(collector.peakBytesInMemory, 256 * 1024)
        XCTAssertEqual(try Data(contentsOf: file), parts.reduce(Data(), +))
    }

    func testPrefixTargetNeverHoldsMoreThanTheLimit() {
        let collector = PhotosResourceCollector(.prefix(limit: 100))
        var outcomes: [PhotosResourceBytes.Outcome] = []
        collector.onDone { outcomes.append($0) }
        for part in chunks(5, size: 64) { collector.receive(part) }
        collector.finish(nil)
        XCTAssertEqual(outcomes.count, 1)
        guard case .bytes(let data, let complete)? = outcomes.first else { return XCTFail() }
        XCTAssertEqual(data.count, 100)
        XCTAssertFalse(complete)
        XCTAssertLessThanOrEqual(collector.peakBytesInMemory, 100)
    }

    // MARK: Bounded size

    func testResourceOverTheCapIsRefusedAndCancelled() async {
        let url = tempURL()
        let stream = FakeStream(chunks: chunks(48, size: 64 * 1024))  // 3 MB
        let outcome = await PhotosResourceBytes.read(stream, into: .file(url, cap: 1 << 20), timeout: 10)
        guard case .tooLarge = outcome else { return XCTFail("\(outcome)") }
        XCTAssertTrue(stream.wasCancelled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "a refused read leaves no file")
    }

    func testOverTheCapWithKeepPrefixGivesTheFirstBytesMarkedIncomplete() async {
        let url = tempURL()
        let stream = FakeStream(chunks: chunks(8, size: 1000))
        let outcome = await PhotosResourceBytes.read(stream, into: .file(url, cap: 2500, keepPrefix: true), timeout: 10)
        guard case .file(let file, let bytes, false) = outcome else { return XCTFail("\(outcome)") }
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(bytes, 2500)
        XCTAssertEqual(try Data(contentsOf: file).count, 2500)
        XCTAssertTrue(stream.wasCancelled)
    }

    func testChunksDeliveredBeforeStartReturnsStillCancelTheRequest() async {
        let url = tempURL()
        let stream = FakeStream(chunks: chunks(4, size: 1000), delivery: .insideStart, finishes: false)
        let outcome = await PhotosResourceBytes.read(stream, into: .file(url, cap: 1500), timeout: 10)
        guard case .tooLarge = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(stream.cancelCount, 1)
    }

    // MARK: Cancel, time-out, errors

    func testTaskCancelMidStreamEndsAtOnceAndCancelsPhotos() async {
        let url = tempURL()
        let stream = FakeStream(chunks: chunks(200, size: 1024), delayPerChunk: 0.05)  // ~10 s if not cancelled
        let task = Task { await PhotosResourceBytes.read(stream, into: .file(url, cap: 1 << 30), timeout: 30) }
        // Cancel only once data is flowing (a fixed sleep could cancel before the read began on a busy Mac).
        let waitLimit = Date().addingTimeInterval(8)
        while stream.delivered < 2 && Date() < waitLimit { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertGreaterThanOrEqual(stream.delivered, 2, "the read never started")
        task.cancel()
        let started = Date()
        let outcome = await task.value
        guard case .cancelled = outcome else { return XCTFail("\(outcome)") }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "far less than the 10 s the rest of the read would take")
        XCTAssertTrue(stream.wasCancelled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testAlreadyCancelledTaskDoesNotRead() async {
        let stream = FakeStream(chunks: chunks(10, size: 10))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await PhotosResourceBytes.read(stream, into: .prefix(limit: 1000), timeout: 10)
        }
        guard case .cancelled = await task.value else { return XCTFail() }
        XCTAssertEqual(stream.startCount, 0, "no Photos request is made for a cancelled task")
    }

    func testRequestThatNeverFinishesTimesOut() async {
        let stream = FakeStream(chunks: chunks(2, size: 10), finishes: false)
        let outcome = await PhotosResourceBytes.read(stream, into: .file(tempURL(), cap: 1000), timeout: 0.3)
        guard case .timedOut = outcome else { return XCTFail("\(outcome)") }
        XCTAssertTrue(stream.wasCancelled)
    }

    func testOriginalInICloudIsNotLocal() async {
        let error = NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.Code.networkAccessRequired.rawValue)
        let stream = FakeStream(chunks: [], finishError: error)
        guard case .notLocal = await PhotosResourceBytes.read(stream, into: .file(tempURL(), cap: 1000), timeout: 10) else {
            return XCTFail()
        }
    }

    func testErrorMidStreamIsFailedAndLeavesNoPartialFile() async {
        let url = tempURL()
        let stream = FakeStream(chunks: chunks(3, size: 100), finishError: NSError(domain: "test", code: 1))
        guard case .failed = await PhotosResourceBytes.read(stream, into: .file(url, cap: 1000), timeout: 10) else {
            return XCTFail()
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    /// Every order of data, completion, time-out and cancel: the first one decides, the outcome is delivered
    /// once, later events change nothing and the Photos request is cancelled only when the read ended early.
    func testEachOrderingOfDataCompletionTimeoutAndCancel() {
        typealias O = PhotosResourceBytes.Outcome
        enum Event { case chunk, finish, timeout, cancel }
        func run(_ events: [Event]) -> (outcomes: [O], cancels: Int) {
            let collector = PhotosResourceCollector(.prefix(limit: 1000))
            var outcomes: [O] = []
            collector.onDone { outcomes.append($0) }
            let cancels = ResourceTestCounter()
            collector.setCancel { cancels.increment() }
            for event in events {
                switch event {
                case .chunk: collector.receive(Data(repeating: 9, count: 10))
                case .finish: collector.finish(nil)
                case .timeout: collector.stop(.timedOut)
                case .cancel: collector.stop(.cancelled)
                }
            }
            return (outcomes, cancels.value)
        }
        func name(_ o: O?) -> String {
            switch o {
            case .bytes(let d, let c)?: return "bytes\(d.count)\(c ? "complete" : "partial")"
            case .cancelled?: return "cancelled"
            case .timedOut?: return "timedOut"
            case .failed?: return "failed"
            default: return "other"
            }
        }
        let cases: [([Event], String, Int)] = [
            ([.chunk, .finish, .timeout, .cancel], "bytes10complete", 0),
            ([.chunk, .timeout, .finish, .chunk, .cancel], "timedOut", 1),
            ([.chunk, .cancel, .chunk, .finish, .timeout], "cancelled", 1),
            ([.timeout, .chunk, .finish], "timedOut", 1),
            ([.cancel, .timeout, .chunk, .finish], "cancelled", 1),
            ([.finish, .chunk, .timeout], "failed", 0)
        ]
        for (events, expected, cancels) in cases {
            let result = run(events)
            XCTAssertEqual(result.outcomes.count, 1, "\(events)")
            XCTAssertEqual(name(result.outcomes.first), expected, "\(events)")
            XCTAssertEqual(result.cancels, cancels, "\(events)")
        }
    }

    // MARK: Time limits

    /// A large original on a slow device keeps arriving for longer than the time limit: the limit counts
    /// from the last chunk, so the read completes instead of being cut off.
    func testSlowReadThatKeepsArrivingIsNotCutOff() async {
        let stream = FakeStream(chunks: chunks(40, size: 1000), delayPerChunk: 0.05)  // ~2 s in all
        let outcome = await PhotosResourceBytes.read(stream, into: .file(tempURL(), cap: 64 << 20), timeout: 1.0)
        guard case .file(let file, let bytes, true) = outcome else { return XCTFail("\(outcome)") }
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(bytes, 40_000)
        XCTAssertFalse(stream.wasCancelled)
    }

    /// Even a read that keeps trickling ends at the overall limit, and leaves no file.
    func testOverallLimitEndsATricklingRead() async {
        let url = tempURL()
        let stream = FakeStream(chunks: chunks(200, size: 100), delayPerChunk: 0.05)  // ~10 s in all
        let started = Date()
        let outcome = await PhotosResourceBytes.read(stream, into: .file(url, cap: 1 << 20), timeout: 5, totalLimit: 0.5)
        guard case .timedOut = outcome else { return XCTFail("\(outcome)") }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        XCTAssertTrue(stream.wasCancelled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testOverallLimitGrowsWithTheSizeAllowed() {
        let small = PhotosResourceBytes.totalLimit(for: .prefix(limit: 512 * 1024), timeout: 20)
        let large = PhotosResourceBytes.totalLimit(for: .file(tempURL(), cap: 256 << 20), timeout: 20)
        XCTAssertEqual(small, 20.5, accuracy: 0.001)
        XCTAssertEqual(large, 20 + 256, accuracy: 0.001)
    }

    func testTimeConversionNeverTraps() {
        XCTAssertEqual(PhotosResourceCollector.nanoseconds(-1), 0)
        XCTAssertEqual(PhotosResourceCollector.nanoseconds(.nan), 0)
        XCTAssertEqual(PhotosResourceCollector.nanoseconds(0.5), 500_000_000)
        XCTAssertGreaterThan(PhotosResourceCollector.nanoseconds(.infinity), 0)
        XCTAssertGreaterThan(PhotosResourceCollector.nanoseconds(1e300), 0)
    }

    // MARK: Zero bytes

    func testZeroByteResourceIsUnreadableAndLeavesNoFile() async {
        let url = tempURL()
        let stream = FakeStream(chunks: [Data(), Data()])
        guard case .failed = await PhotosResourceBytes.read(stream, into: .file(url, cap: 1000), timeout: 10) else {
            return XCTFail()
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        guard case .failed = await PhotosResourceBytes.read(FakeStream(chunks: []), into: .prefix(limit: 100), timeout: 10) else {
            return XCTFail()
        }
    }

    // MARK: Temporary files

    /// The file is closed before the outcome is delivered, so the reader sees every byte.
    func testFileIsCompleteAndClosedWhenDelivered() async throws {
        let parts = chunks(10, size: 3000)
        let outcome = await PhotosResourceBytes.read(FakeStream(chunks: parts), into: .file(tempURL(), cap: 1 << 20), timeout: 10)
        guard case .file(let file, let bytes, true) = outcome else { return XCTFail("\(outcome)") }
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(bytes, 30_000)
        XCTAssertEqual(try Data(contentsOf: file), parts.reduce(Data(), +))
    }

    /// Files left by a run that was stopped mid-read are removed (the launch-time sweep).
    func testLeftoverFilesAreSwept() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PhotosResourceSweepTest-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for index in 0..<3 {
            try Data(repeating: 1, count: 10).write(to: folder.appendingPathComponent("\(index).jpg"))
        }
        XCTAssertEqual(PhotosResourceBytes.removeAllFiles(in: folder), 3)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        XCTAssertEqual(PhotosResourceBytes.removeAllFiles(in: folder.appendingPathComponent("missing")), 0)
    }

    func testTemporaryFilesAreInTheSweptFolder() {
        let url = tempURL()
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL, PhotosResourceBytes.temporaryFolder.standardizedFileURL)
        XCTAssertEqual(url.pathExtension, "jpg")
        XCTAssertEqual(PhotosResourceBytes.temporaryFile(extension: "").pathExtension, "bin")
    }

    // MARK: Any queue, any order

    func testConcurrentChunksAreAllWritten() async {
        let url = tempURL()
        let stream = FakeStream(chunks: chunks(400, size: 4096), delivery: .concurrent)
        let outcome = await PhotosResourceBytes.read(stream, into: .file(url, cap: 64 << 20), timeout: 10)
        guard case .file(let file, let bytes, true) = outcome else { return XCTFail("\(outcome)") }
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(bytes, 400 * 4096)
    }

    /// Chunks, the finish, a cancel and a time-out all at once from many threads: exactly one outcome,
    /// nothing written after it, no crash (run under Thread Sanitizer too).
    func testRaceOfChunksFinishCancelAndTimeoutDeliversOnce() {
        for round in 0..<300 {
            let url = tempURL()
            let collector = PhotosResourceCollector(round.isMultiple(of: 2) ? .file(url, cap: 40_000) : .prefix(limit: 40_000))
            let delivered = ResourceTestCounter()
            collector.onDone { _ in delivered.increment() }
            let cancels = ResourceTestCounter()
            DispatchQueue.concurrentPerform(iterations: 64) { index in
                switch index {
                case 10: collector.finish(nil)
                case 20: collector.stop(.cancelled)
                case 30: collector.stop(.timedOut)
                case 40: collector.setCancel { cancels.increment() }
                default: collector.receive(Data(repeating: 1, count: 1000))
                }
            }
            collector.finish(nil)
            XCTAssertEqual(delivered.value, 1, "round \(round)")
            XCTAssertLessThanOrEqual(cancels.value, 1, "round \(round)")
            XCTAssertLessThanOrEqual(collector.peakBytesInMemory, 40_000)
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: The Cull preview read

    private func syntheticJPEG(width: Int, height: Int) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func split(_ data: Data, size: Int) -> [Data] {
        stride(from: 0, to: data.count, by: size).map { data.subdata(in: $0..<min($0 + size, data.count)) }
    }

    func testLocalJPEGDecodesAStreamedResourceDownsampled() async {
        let jpeg = syntheticJPEG(width: 1200, height: 800)
        let image = await PhotosResourceImage.localJPEG(from: FakeStream(chunks: split(jpeg, size: 4096)),
                                                        extension: "jpg", maxPixelSize: 300)
        XCTAssertNotNil(image)
        XCTAssertLessThanOrEqual(max(image?.width ?? 0, image?.height ?? 0), 300)
    }

    func testLocalJPEGOfAnInterruptedReadIsUnreadableNotAPartialImage() async {
        let jpeg = syntheticJPEG(width: 1200, height: 800)
        let half = Array(split(jpeg, size: 1024).prefix(3))
        let image = await PhotosResourceImage.localJPEG(from: FakeStream(chunks: half, finishError: NSError(domain: "t", code: 1)),
                                                        extension: "jpg", maxPixelSize: 300)
        XCTAssertNil(image)
    }

    func testLocalJPEGOfAnOversizedResourceIsUnreadable() async {
        let jpeg = syntheticJPEG(width: 1200, height: 800)
        let image = await PhotosResourceImage.localJPEG(from: FakeStream(chunks: split(jpeg, size: 1024)),
                                                        extension: "jpg", maxPixelSize: 300, cap: 2048)
        XCTAssertNil(image)
    }

    func testLocalJPEGOfBytesThatAreNotAnImageIsUnreadable() async {
        let image = await PhotosResourceImage.localJPEG(from: FakeStream(chunks: chunks(4, size: 1000)),
                                                        extension: "jpg", maxPixelSize: 300)
        XCTAssertNil(image)
    }

    // MARK: Which resource is read

    private typealias C = PhotosPreviewResource.Candidate

    func testPreviewResourceIsTheJPEGHalfOfARawPair() {
        let candidates = [C(type: .photo, filename: "P1010001.ORF", uti: "com.olympus.raw-image"),
                          C(type: .alternatePhoto, filename: "P1010001.JPG", uti: UTType.jpeg.identifier)]
        XCTAssertEqual(PhotosPreviewResource.pick(candidates), 1)
    }

    func testPreviewResourcePrefersTheFullSizeRender() {
        let candidates = [C(type: .photo, filename: "IMG_0001.HEIC", uti: UTType.heic.identifier),
                          C(type: .fullSizePhoto, filename: "FullSizeRender.jpg", uti: UTType.jpeg.identifier)]
        XCTAssertEqual(PhotosPreviewResource.pick(candidates), 1)
    }

    func testPreviewResourceIsNeverAVideoOrARaw() {
        let candidates = [C(type: .photo, filename: "IMG_0002.JPG", uti: "com.adobe.raw-image"),
                          C(type: .pairedVideo, filename: "IMG_0002.MOV", uti: UTType.quickTimeMovie.identifier),
                          C(type: .alternatePhoto, filename: "IMG_0002.MOV", uti: UTType.quickTimeMovie.identifier),
                          C(type: .fullSizePhoto, filename: "odd", uti: "dyn.unknown-type")]
        XCTAssertNil(PhotosPreviewResource.pick(candidates))
    }
}

private final class ResourceTestCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}
