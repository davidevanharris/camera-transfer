import Foundation

extension CameraHTTP {
    /// HEAD request: HTTP status and Content-Length (nil if absent).
    func head(_ url: URL, timeout: TimeInterval = 3) async throws -> (status: Int, length: Int64?) {
        var request = try checkedRequest(url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = timeout
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CameraError.badResponse("not an HTTP response")
        }
        let length = http.expectedContentLength >= 0 ? http.expectedContentLength : nil
        return (http.statusCode, length)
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

        if let expectedSize, expectedSize > 0, partSize() > expectedSize {
            try? fileManager.removeItem(at: partURL)
        }

        var attemptsWithoutProgress = 0
        var resumes = 0
        while true {
            try Task.checkCancellation()
            let offset = partSize()
            let operation = StreamingFileDownload(request: request, partURL: partURL, offset: offset,
                                                  expectedSize: expectedSize, log: log, progress: progress)
            do {
                try await operation.run(configuration: configuration)
                break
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

        if rename(partURL.path, destination.path) != 0 {
            let message = String(cString: strerror(errno))
            throw CameraError.badResponse("could not save file (\(message))")
        }
        if identity != nil { try? fileManager.removeItem(at: PartFileIdentity.url(for: partURL)) }
        progress(1.0)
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
                if !fileManager.fileExists(atPath: partURL.path) {
                    fileManager.createFile(atPath: partURL.path, contents: nil)
                }
                let handle = try FileHandle(forWritingTo: partURL)
                _ = try handle.seekToEnd()
                lock.lock()
                self.handle = handle
                written = offset
                total = length.map { offset + $0 } ?? expectedSize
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
            continuation.resume()
        }
    }
}
