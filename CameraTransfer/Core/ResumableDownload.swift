import Foundation

extension CameraHTTP {
    /// HEAD request: HTTP status and Content-Length (nil if absent).
    func head(_ url: URL, timeout: TimeInterval = 3, using other: URLSession? = nil) async throws -> (status: Int, length: Int64?) {
        var request = try checkedRequest(url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = timeout
        let (_, response) = try await (other ?? session).data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CameraError.badResponse("not an HTTP response")
        }
        let length = http.expectedContentLength >= 0 ? http.expectedContentLength : nil
        return (http.statusCode, length)
    }

    /// The file's total size from a ranged GET of one byte (`Range: bytes=<at>-<at>`): the total of the
    /// Content-Range of a 206 or 416 answer, nil otherwise. Only the answer's headers are read, so a
    /// camera that ignores Range and sends the whole file is cut off at once.
    func rangeTotal(_ url: URL, at byte: Int64, timeout: TimeInterval = 10, using other: URLSession? = nil) async throws -> Int64? {
        var request = try checkedRequest(url)
        request.setValue("bytes=\(byte)-\(byte)", forHTTPHeaderField: "Range")
        request.timeoutInterval = timeout
        let (stream, response) = try await (other ?? session).bytes(for: request)
        stream.task.cancel()
        guard let http = response as? HTTPURLResponse else { return nil }
        return DownloadSizeCheck.probedTotal(status: http.statusCode, contentRange: http.value(forHTTPHeaderField: "Content-Range"))
    }

    /// Downloads with resume: data streams into a hidden ".part" file next to `destination` (never into
    /// memory); after a dropped connection the download continues with `Range: bytes=<offset>-`. A 200
    /// to a ranged request restarts the file. Retries with a 0.75 s x attempts pause, gives up after 5
    /// attempts in a row without progress or 20 resumes (osmo-sync section 6). The ".part" file is kept
    /// when it fails, so a later attempt resumes it; it is renamed into place when complete.
    /// `identity` names the camera file (path, size and date): a ".part" left by a different file at
    /// the same path (the camera reused the name) is started again instead of being resumed.
    func downloadResumable(from url: URL,
                           to destination: URL,
                           expectedSize: Int64?,
                           identity: String? = nil,
                           log: (@Sendable (String) -> Void)? = nil,
                           progress: @escaping @Sendable (Double) -> Void) async throws {
        // Offline gate first: throws before anything is sent or created on disk.
        let request = try checkedRequest(url)
        let fileManager = FileManager.default
        let directory = destination.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let partURL = directory.appendingPathComponent("." + destination.lastPathComponent + ".part")
        if let identity, PartFileIdentity.prepare(part: partURL, identity: identity) {
            log?("A partial download of \(destination.lastPathComponent) was of a different file: starting it again")
        }

        func partSize() -> Int64 {
            let attributes = try? fileManager.attributesOfItem(atPath: partURL.path)
            return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        }

        // A ".part" longer than the file is not resumed (the camera answers 416, and the size check
        // below starts it again).
        var expected = expectedSize.flatMap { $0 > 0 ? $0 : nil }
        var probed = false
        /// The size the camera's own answer gave (Content-Length or Content-Range): it decides over
        /// the listing's size.
        var answered: Int64?
        var attemptsWithoutProgress = 0
        var resumes = 0
        while true {
            try Task.checkCancellation()
            let offset = partSize()
            let operation = StreamingFileDownload(request: request, partURL: partURL, offset: offset,
                                                  expectedSize: expected, log: log, progress: progress)
            do {
                try await operation.run(configuration: configuration)
                if let total = operation.reportedTotal { answered = total }
                // Neither the listing nor the camera's answer gave the size: a connection the camera
                // closed early would look complete (audit finding 10). Ask for the size once (HEAD,
                // then a one-byte ranged GET at the last byte received, for a camera without HEAD);
                // without it the copy is not taken as complete.
                if operation.endedWithoutKnownSize && expected == nil {
                    guard !probed else { throw DownloadSizeCheck.unknownSize(destination.lastPathComponent) }
                    probed = true
                    let probe = LocalSession.make(configuration: configuration)
                    defer { probe.invalidateAndCancel() }
                    var length: Int64?
                    // A failed probe only means "no size"; a Cancel stays a Cancel (not a size error).
                    if let answer = try await DownloadSizeCheck.probe({ try await head(url, timeout: 10, using: probe) }),
                       (200..<300).contains(answer.status), let headLength = answer.length, headLength > 0 {
                        length = headLength
                    }
                    if length == nil, partSize() > 0 {
                        let last = partSize() - 1
                        length = try await DownloadSizeCheck.probe { try await rangeTotal(url, at: last, using: probe) }
                    }
                    try Task.checkCancellation()
                    guard let length else {
                        log?("\(destination.lastPathComponent): the camera did not give its size; the copy is not used")
                        throw DownloadSizeCheck.unknownSize(destination.lastPathComponent)
                    }
                    expected = length
                    if partSize() < length {
                        log?("\(destination.lastPathComponent) ended at \(partSize()) of \(length) bytes: reading the rest")
                        continue
                    }
                }
                break
            } catch let error as DownloadSizeCheck.Failure {
                throw error
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    throw CancellationError()
                }
                let newOffset = partSize()
                attemptsWithoutProgress = newOffset > offset ? 0 : attemptsWithoutProgress + 1
                resumes += 1
                log?("Download of \(url.query ?? url.path) interrupted at \(newOffset) bytes: \(CameraError.userMessage(for: error, baseURL: nil)) (attempt \(resumes))")
                if attemptsWithoutProgress >= 5 || resumes >= 20 {
                    throw error
                }
                if case CameraError.httpStatus(let code, _) = error, ![404, 416, 500, 502, 503].contains(code) {
                    throw error
                }
                try await Task.sleep(nanoseconds: UInt64(0.75 * Double(max(1, attemptsWithoutProgress)) * 1_000_000_000))
            }
        }

        let finalSize = partSize()
        if let expected = answered ?? expected, !DownloadSizeCheck.agrees(expected: expected, actual: finalSize) {
            // Never renamed into place: the next attempt starts the file again.
            try? fileManager.removeItem(at: partURL)
            log?("\(destination.lastPathComponent): \(finalSize) bytes instead of \(expected); discarded")
            throw DownloadSizeCheck.mismatch(destination.lastPathComponent, expected: expected, actual: finalSize)
        }
        if rename(partURL.path, destination.path) != 0 {
            let message = String(cString: strerror(errno))
            throw CameraError.badResponse("could not save file (\(message))")
        }
        if identity != nil { try? fileManager.removeItem(at: PartFileIdentity.url(for: partURL)) }
        progress(1.0)
    }
}

/// Whether a finished download has the size it should (audit finding 10).
enum DownloadSizeCheck {
    struct Failure: LocalizedError, Equatable {
        var message: String
        var errorDescription: String? { message }
    }

    static func unknownSize(_ name: String) -> Failure {
        Failure(message: "The camera did not say how big \(name) is, so the copy could not be checked. It was not saved; try again.")
    }

    /// Runs a size probe: any failure is "no answer" (nil), except a cancel, which is thrown as
    /// `CancellationError` so a user's Cancel is not shown as a size problem.
    static func probe<T>(_ body: () async throws -> T?) async throws -> T? {
        do {
            return try await body()
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                throw CancellationError()
            }
            return nil
        }
    }

    static func mismatch(_ name: String, expected: Int64, actual: Int64) -> Failure {
        Failure(message: "The copy of \(name) has \(actual) bytes instead of \(expected). It was not saved; try again.")
    }

    /// The bytes received are the expected size, or (a size kept in 32 bits by the camera) larger by
    /// whole multiples of 4 GiB.
    static func agrees(expected: Int64, actual: Int64) -> Bool {
        if actual == expected { return true }
        let wrap: Int64 = 1 << 32
        return expected < wrap && actual > expected && actual % wrap == expected
    }

    /// The total size in a 206 or 416 answer's Content-Range ("bytes 99-99/1000" or "bytes */1000");
    /// nil for any other status, a "*" total or a total of 0.
    static func probedTotal(status: Int, contentRange: String?) -> Int64? {
        guard status == 206 || status == 416, let header = contentRange?.trimmingCharacters(in: .whitespaces),
              header.lowercased().hasPrefix("bytes "), let slash = header.lastIndex(of: "/") else { return nil }
        guard let total = Int64(header[header.index(after: slash)...].trimmingCharacters(in: .whitespaces)), total > 0 else { return nil }
        return total
    }

    /// The range a 206 answer says it holds: "bytes 100-199/1000" -> (100, 1000); total nil for "*".
    static func contentRange(_ header: String?) -> (start: Int64, total: Int64?)? {
        guard let header else { return nil }
        let trimmed = header.trimmingCharacters(in: .whitespaces)
        guard trimmed.lowercased().hasPrefix("bytes ") else { return nil }
        let spec = trimmed.dropFirst(6)
        let parts = spec.split(separator: "/", maxSplits: 1)
        guard let range = parts.first, let dash = range.firstIndex(of: "-"),
              let start = Int64(range[..<dash].trimmingCharacters(in: .whitespaces)) else { return nil }
        var total: Int64?
        if parts.count == 2, parts[1] != "*" { total = Int64(parts[1].trimmingCharacters(in: .whitespaces)) }
        return (start, total)
    }
}

/// Which camera file a resumable ".part" belongs to, kept in a hidden file beside it.
enum PartFileIdentity {
    static func url(for part: URL) -> URL {
        part.deletingLastPathComponent().appendingPathComponent(part.lastPathComponent + ".id")
    }

    /// Before a download: removes a ".part" that belongs to another file (or to no recorded file)
    /// and records `identity` for it. True when a ".part" was removed.
    @discardableResult
    static func prepare(part: URL, identity: String) -> Bool {
        let fileManager = FileManager.default
        let idURL = url(for: part)
        let recorded = try? String(contentsOf: idURL, encoding: .utf8)
        guard recorded != identity else { return false }
        let existed = fileManager.fileExists(atPath: part.path)
        if existed { try? fileManager.removeItem(at: part) }
        try? identity.write(to: idURL, atomically: true, encoding: .utf8)
        return existed
    }
}

/// One HTTP GET (optionally ranged) appended to a file as the data arrives.
final class StreamingFileDownload: LocalSessionDelegate, URLSessionDataDelegate, @unchecked Sendable {
    private var request: URLRequest
    private let partURL: URL
    private let offset: Int64
    private let expectedSize: Int64?
    private let log: (@Sendable (String) -> Void)?
    private let progress: @Sendable (Double) -> Void

    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var task: URLSessionDataTask?
    private var handle: FileHandle?
    private var written: Int64 = 0
    private var total: Int64?
    private var failure: Error?
    private var isCancelled = false
    private var complete = false
    private var finishedWithoutSize = false
    private var answeredTotal: Int64?

    /// The file's size as the camera's answer gave it (Content-Length, or the total of Content-Range).
    var reportedTotal: Int64? {
        lock.lock()
        defer { lock.unlock() }
        return answeredTotal
    }

    /// The answer ended without error and nothing said how long the file is (no Content-Length,
    /// no Content-Range total, no expected size).
    var endedWithoutKnownSize: Bool {
        lock.lock()
        defer { lock.unlock() }
        return finishedWithoutSize
    }

    init(request: URLRequest, partURL: URL, offset: Int64, expectedSize: Int64?,
         log: (@Sendable (String) -> Void)?, progress: @escaping @Sendable (Double) -> Void) {
        var request = request
        if offset > 0 {
            request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range")
        }
        self.request = request
        self.partURL = partURL
        self.offset = offset
        self.expectedSize = expectedSize
        self.log = log
        self.progress = progress
        super.init()
    }

    func run(configuration: URLSessionConfiguration) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                if isCancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                self.continuation = continuation
                let queue = OperationQueue()
                queue.maxConcurrentOperationCount = 1
                // Only through the factory (offline guarantee); `configuration` is CameraHTTP's LocalSession one.
                let session = LocalSession.make(configuration: configuration, delegate: self, delegateQueue: queue)
                let task = session.dataTask(with: request)
                self.task = task
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            self.cancel()
        }
    }

    private func cancel() {
        lock.lock()
        isCancelled = true
        let task = self.task
        lock.unlock()
        task?.cancel()
    }

    private func setFailure(_ error: Error) {
        lock.lock()
        if failure == nil { failure = error }
        lock.unlock()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            setFailure(CameraError.badResponse("not an HTTP response"))
            completionHandler(.cancel)
            return
        }
        let path = request.url?.query ?? request.url?.path ?? ""
        let length = http.expectedContentLength >= 0 ? http.expectedContentLength : nil
        log?("HTTP \(http.statusCode) for \(path)\(offset > 0 ? " (Range from \(offset))" : "")\(length.map { ", \($0) bytes" } ?? "")")
        let fileManager = FileManager.default
        let alreadyComplete = offset > 0 && (expectedSize.map { offset >= $0 } ?? false)
        do {
            switch http.statusCode {
            case 206 where offset > 0:
                // The part must start where the file on this device ends (audit finding 10); a camera
                // that answers with another range gets the file started again.
                let range = DownloadSizeCheck.contentRange(http.value(forHTTPHeaderField: "Content-Range"))
                if let range, range.start != offset {
                    log?("The camera sent bytes from \(range.start) instead of \(offset): starting the file again")
                    try? fileManager.removeItem(at: partURL)
                    setFailure(CameraError.badResponse("the camera sent the wrong part of the file"))
                    completionHandler(.cancel)
                    return
                }
                if !fileManager.fileExists(atPath: partURL.path) {
                    fileManager.createFile(atPath: partURL.path, contents: nil)
                }
                let handle = try FileHandle(forWritingTo: partURL)
                _ = try handle.seekToEnd()
                lock.lock()
                self.handle = handle
                written = offset
                // A camera's Content-Length can be anything; a sum past Int64 stops the app, so it counts as unknown.
                answeredTotal = range?.total ?? length.flatMap { offset.addingReportingOverflow($0).overflow ? nil : offset + $0 }
                total = answeredTotal ?? expectedSize
                lock.unlock()
            case 200...299:
                if offset > 0 {
                    log?("The camera ignored the Range request (HTTP \(http.statusCode)): starting the file again")
                }
                fileManager.createFile(atPath: partURL.path, contents: nil)
                let handle = try FileHandle(forWritingTo: partURL)
                lock.lock()
                self.handle = handle
                written = 0
                answeredTotal = length
                total = length ?? expectedSize
                lock.unlock()
            case 416 where alreadyComplete:
                // Everything is already in the .part file.
                lock.lock()
                complete = true
                lock.unlock()
                completionHandler(.cancel)
                return
            default:
                if http.statusCode == 416 {
                    try? fileManager.removeItem(at: partURL)
                }
                setFailure(CameraError.httpStatus(http.statusCode, path))
                completionHandler(.cancel)
                return
            }
            completionHandler(.allow)
        } catch {
            setFailure(error)
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        let handle = self.handle
        lock.unlock()
        guard let handle else { return }
        do {
            try handle.write(contentsOf: data)
        } catch {
            setFailure(error)
            dataTask.cancel()
            return
        }
        lock.lock()
        written += Int64(data.count)
        let done = written
        let total = self.total
        lock.unlock()
        if let total, total > 0 {
            progress(min(1.0, Double(done) / Double(total)))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        let handle = self.handle
        self.handle = nil
        let cancelled = isCancelled
        let failure = self.failure
        let complete = self.complete
        let written = self.written
        let total = self.total
        lock.unlock()

        try? handle?.close()
        session.finishTasksAndInvalidate()

        guard let continuation else { return }
        if cancelled {
            continuation.resume(throwing: CancellationError())
        } else if complete {
            continuation.resume()
        } else if let failure {
            continuation.resume(throwing: failure)
        } else if let error {
            continuation.resume(throwing: error)
        } else if let total, total > 0, written < total {
            continuation.resume(throwing: URLError(.networkConnectionLost))
        } else {
            if total == nil {
                lock.lock()
                finishedWithoutSize = true
                lock.unlock()
            }
            continuation.resume()
        }
    }
}
