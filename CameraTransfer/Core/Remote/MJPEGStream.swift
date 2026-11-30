import Foundation

/// Pulls complete JPEG images out of a byte stream by their start (FFD8) and end (FFD9) markers.
/// Works for multipart MJPEG without knowing the boundary string (the Ricoh GR's is undocumented).
struct JPEGFrameSplitter {
    private(set) var buffer = Data()
    /// Drop everything if this many bytes pile up without a complete frame (corrupt stream).
    var maxBufferSize = 8 * 1024 * 1024

    /// Appends bytes and returns every complete JPEG now available, oldest first.
    mutating func append(_ bytes: Data) -> [Data] {
        buffer.append(bytes)
        var frames: [Data] = []
        while let frame = nextFrame() {
            frames.append(frame)
        }
        if buffer.count > maxBufferSize {
            buffer.removeAll(keepingCapacity: true)
        }
        return frames
    }

    private mutating func nextFrame() -> Data? {
        guard let start = Self.find(0xD8, in: buffer, from: buffer.startIndex) else {
            // Keep a trailing 0xFF in case the marker is split across chunks.
            if let last = buffer.last, last == 0xFF {
                buffer = Data([0xFF])
            } else {
                buffer.removeAll(keepingCapacity: true)
            }
            return nil
        }
        guard let end = Self.find(0xD9, in: buffer, from: start + 2) else {
            if start > buffer.startIndex {
                buffer = Data(buffer[start...])
            }
            return nil
        }
        let frame = Data(buffer[start..<(end + 2)])
        buffer = Data(buffer[(end + 2)...])
        return frame
    }

    /// Index of the 0xFF that begins marker `0xFF second`, searching from `from`.
    private static func find(_ second: UInt8, in data: Data, from: Data.Index) -> Data.Index? {
        guard from < data.endIndex else { return nil }
        var index = from
        while index < data.endIndex - 1 {
            if data[index] == 0xFF && data[index + 1] == second {
                return index
            }
            index += 1
        }
        return nil
    }
}

/// Streams an endless HTTP MJPEG response as JPEG frames. Cancelling the consuming task stops the request.
final class MJPEGStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let request: URLRequest
    private let lock = NSLock()
    private var splitter = JPEGFrameSplitter()
    private var continuation: AsyncThrowingStream<Data, Error>.Continuation?
    private var session: URLSession?

    init(request: URLRequest) {
        var request = request
        // Live view never "finishes", so the request must not time out while frames keep coming.
        request.timeoutInterval = 15
        self.request = request
        super.init()
    }

    func frames() -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(2)) { continuation in
            self.lock.lock()
            self.continuation = continuation
            let configuration = URLSessionConfiguration.ephemeral
            configuration.allowsCellularAccess = false
            configuration.timeoutIntervalForRequest = 15
            configuration.timeoutIntervalForResource = 60 * 60 * 6
            configuration.urlCache = nil
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
            self.session = session
            self.lock.unlock()
            session.dataTask(with: self.request).resume()
            continuation.onTermination = { [weak self] _ in
                self?.stop()
            }
        }
    }

    func stop() {
        lock.lock()
        let session = self.session
        self.session = nil
        lock.unlock()
        session?.invalidateAndCancel()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            finish(throwing: CameraError.httpStatus(http.statusCode, request.url?.path ?? "live view"))
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        let frames = splitter.append(data)
        let continuation = self.continuation
        lock.unlock()
        for frame in frames {
            continuation?.yield(frame)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error, (error as? URLError)?.code != .cancelled {
            finish(throwing: error)
        } else {
            finish(throwing: nil)
        }
    }

    private func finish(throwing error: Error?) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        if let error {
            continuation?.finish(throwing: error)
        } else {
            continuation?.finish()
        }
    }
}
