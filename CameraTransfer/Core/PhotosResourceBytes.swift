import Foundation
import Photos
import UniformTypeIdentifiers

// Reading the bytes of a Photos resource (PHAssetResourceManager.requestData) safely.
//
// Crash reports showed `Data.append` trapping inside the data handler of a Photos resource request: the
// handler grew one `Data` with the whole original, and when the allocation for the next, larger buffer
// failed (many frames read at once, under memory pressure) Foundation stops the app. Everything here keeps
// memory bounded: a resource is streamed to a temporary file (nothing but one chunk in memory), or only
// its first bytes are kept; a resource over the cap is refused; a cancel or a time-out ends the read at
// once; and the handlers are safe whichever queue Photos calls them on, in any order.

/// Starts one data request and returns how to cancel it. Photos may call the handlers on any queue,
/// before or after this returns. A fake in tests drives them from several threads.
protocol PhotosResourceStreaming: Sendable {
    func start(onChunk: @escaping @Sendable (Data) -> Void,
               onFinish: @escaping @Sendable (Error?) -> Void) -> @Sendable () -> Void
}

/// The real request: a Photos resource, from this device unless `allowNetwork` says otherwise.
struct PhotosResourceStream: PhotosResourceStreaming, @unchecked Sendable {
    let resource: PHAssetResource
    let allowNetwork: Bool

    func start(onChunk: @escaping @Sendable (Data) -> Void,
               onFinish: @escaping @Sendable (Error?) -> Void) -> @Sendable () -> Void {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = allowNetwork
        let manager = PHAssetResourceManager.default()
        let id = manager.requestData(for: resource, options: options, dataReceivedHandler: onChunk, completionHandler: onFinish)
        return { manager.cancelDataRequest(id) }
    }
}

enum PhotosResourceBytes {
    /// Where the bytes go.
    enum Target: Sendable {
        /// Keep at most `limit` bytes in memory; reaching it ends the read with the first `limit` bytes.
        case prefix(limit: Int)
        /// Stream into a file at `url`. A resource over `cap` bytes is refused (`.tooLarge`), or, with
        /// `keepPrefix`, ends as the file's first `cap` bytes, marked incomplete.
        case file(URL, cap: Int, keepPrefix: Bool = false)
    }

    enum Outcome: Sendable {
        case bytes(Data, complete: Bool)
        case file(URL, bytes: Int, complete: Bool)
        case tooLarge
        case notLocal
        case failed
        case cancelled
        case timedOut
    }

    /// A temporary file for one read (the caller removes it when done).
    static func temporaryFile(extension ext: String) -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PhotosResourceRead", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let clean = ext.isEmpty ? "bin" : ext.lowercased()
        return folder.appendingPathComponent(UUID().uuidString + "." + clean)
    }

    /// Reads a resource into `target`. Ends at once when the task is cancelled or after `timeout`.
    static func read(_ stream: PhotosResourceStreaming, into target: Target, timeout: TimeInterval) async -> Outcome {
        let collector = PhotosResourceCollector(target)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Outcome, Never>) in
                collector.onDone { continuation.resume(returning: $0) }
                if Task.isCancelled { collector.stop(.cancelled) }
                // Cancelled before it started: no request is made at all.
                guard !collector.isDone else { return }
                let cancel = stream.start(onChunk: { collector.receive($0) }, onFinish: { collector.finish($0) })
                collector.setCancel(cancel)
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak collector] in
                    collector?.stop(.timedOut)
                }
            }
        } onCancel: {
            collector.stop(.cancelled)
        }
    }

    /// The whole resource as `Data`, read through a temporary file and mapped rather than grown in
    /// memory. Nil when it cannot be read from this device or is over `cap`.
    static func wholeData(of resource: PHAssetResource, cap: Int, timeout: TimeInterval = 120) async -> Data? {
        let url = temporaryFile(extension: (resource.originalFilename as NSString).pathExtension)
        let outcome = await read(PhotosResourceStream(resource: resource, allowNetwork: false),
                                 into: .file(url, cap: cap), timeout: timeout)
        guard case .file(let file, _, true) = outcome else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        // A mapped file stays readable after it is removed (the mapping keeps it).
        return try? Data(contentsOf: file, options: .alwaysMapped)
    }

    static func isNotLocal(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == PHPhotosErrorDomain && error.code == PHPhotosError.Code.networkAccessRequired.rawValue
    }
}

/// Collects one request's chunks. Every entry point takes the lock, so chunks, the finish, a cancel and a
/// time-out may arrive from any threads in any order: the outcome is delivered exactly once, nothing is
/// written after it, and the Photos request is cancelled whenever the read ends early.
final class PhotosResourceCollector: @unchecked Sendable {
    private let lock = NSLock()
    private let target: PhotosResourceBytes.Target
    private var memory = Data()
    private var handle: FileHandle?
    private var count = 0
    private var outcome: PhotosResourceBytes.Outcome?
    private var handler: ((PhotosResourceBytes.Outcome) -> Void)?
    private var cancelAction: (@Sendable () -> Void)?
    private var wantsCancel = false
    private var cancelled = false

    /// The largest number of bytes ever held in memory at once (for tests).
    private(set) var peakBytesInMemory = 0

    init(_ target: PhotosResourceBytes.Target) {
        self.target = target
    }

    var isDone: Bool { lock.lock(); defer { lock.unlock() }; return outcome != nil }

    /// Called once with the outcome (at once if it is already known).
    func onDone(_ handler: @escaping (PhotosResourceBytes.Outcome) -> Void) {
        lock.lock()
        if let outcome {
            lock.unlock()
            handler(outcome)
            return
        }
        self.handler = handler
        lock.unlock()
    }

    func setCancel(_ action: @escaping @Sendable () -> Void) {
        lock.lock()
        cancelAction = action
        let now = wantsCancel && !cancelled
        if now { cancelled = true }
        lock.unlock()
        if now { action() }
    }

    func receive(_ chunk: Data) {
        lock.lock()
        guard outcome == nil else { lock.unlock(); return }
        var ended: PhotosResourceBytes.Outcome?
        switch target {
        case .prefix(let limit):
            let room = max(0, limit - memory.count)
            if room > 0 { memory.append(chunk.prefix(room)) }
            peakBytesInMemory = max(peakBytesInMemory, memory.count)
            if memory.count >= limit { ended = .bytes(memory, complete: false) }
        case .file(let url, let cap, let keepPrefix):
            peakBytesInMemory = max(peakBytesInMemory, chunk.count)
            let room = cap - count
            let piece = chunk.count > room ? (keepPrefix ? chunk.prefix(max(0, room)) : Data()) : chunk
            if chunk.count > room && !keepPrefix {
                ended = .tooLarge
            } else if write(piece, to: url) {
                count += piece.count
                if chunk.count > room { ended = closeFile(url, complete: false) }
            } else {
                ended = .failed
            }
        }
        let deliver = ended.map { end($0) }
        lock.unlock()
        deliver?()
    }

    func finish(_ error: Error?) {
        lock.lock()
        guard outcome == nil else { lock.unlock(); return }
        let result: PhotosResourceBytes.Outcome
        if let error, PhotosResourceBytes.isNotLocal(error) {
            result = .notLocal
        } else {
            switch target {
            case .prefix:
                if memory.isEmpty { result = .failed } else { result = .bytes(memory, complete: error == nil) }
            case .file(let url, _, _):
                if error != nil || count == 0 { result = .failed } else { result = closeFile(url, complete: true) }
            }
        }
        let deliver = end(result, cancelRequest: false)
        lock.unlock()
        deliver()
    }

    /// Ends the read early (`.cancelled` or `.timedOut`); ignored when it already ended.
    func stop(_ reason: PhotosResourceBytes.Outcome) {
        lock.lock()
        guard outcome == nil else { lock.unlock(); return }
        let deliver = end(reason)
        lock.unlock()
        deliver()
    }

    // MARK: Under the lock

    private func write(_ piece: Data, to url: URL) -> Bool {
        if piece.isEmpty { return true }
        do {
            if handle == nil {
                guard FileManager.default.createFile(atPath: url.path, contents: nil) else { return false }
                handle = try FileHandle(forWritingTo: url)
            }
            try handle?.write(contentsOf: piece)
            return true
        } catch {
            return false
        }
    }

    private func closeFile(_ url: URL, complete: Bool) -> PhotosResourceBytes.Outcome {
        do {
            try handle?.close()
            handle = nil
            return .file(url, bytes: count, complete: complete)
        } catch {
            handle = nil
            return .failed
        }
    }

    /// Records the outcome, drops what is no longer needed and returns the work to do after unlocking
    /// (deliver the outcome; cancel the Photos request when the read ended before Photos finished).
    private func end(_ result: PhotosResourceBytes.Outcome, cancelRequest: Bool = true) -> () -> Void {
        outcome = result
        switch result {
        case .bytes, .file: break
        default:
            try? handle?.close()
            handle = nil
            if case .file(let url, _, _) = target { try? FileManager.default.removeItem(at: url) }
            memory = Data()
        }
        if case .bytes = result {} else { memory = Data() }
        let handler = self.handler
        self.handler = nil
        var cancel: (@Sendable () -> Void)?
        if cancelRequest && !cancelled {
            if let cancelAction { cancelled = true; cancel = cancelAction } else { wantsCancel = true }
        }
        return {
            cancel?()
            handler?(result)
        }
    }
}

/// Which resource of an asset to read for a JPEG/HEIF preview: never a RAW, a video or anything that is
/// not a still image, so a large original is never read for a preview by mistake.
enum PhotosPreviewResource {
    struct Candidate: Equatable {
        var type: PHAssetResourceType
        var filename: String
        var uti: String
    }

    static let preferredTypes: [PHAssetResourceType] = [.fullSizePhoto, .photo, .alternatePhoto]

    /// Index into `candidates` of the resource to read, or nil.
    static func pick(_ candidates: [Candidate]) -> Int? {
        for type in preferredTypes {
            if let index = candidates.indices.first(where: { candidates[$0].type == type && isPreviewable(candidates[$0]) }) {
                return index
            }
        }
        return nil
    }

    static func isPreviewable(_ candidate: Candidate) -> Bool {
        if RawPairing.role(of: candidate.filename) == .raw { return false }
        if let type = UTType(candidate.uti) {
            return type.conforms(to: .image) && !type.conforms(to: .rawImage)
        }
        // A type iOS does not know: only by a JPEG or HEIF name.
        return RawPairing.role(of: candidate.filename) == .jpeg
    }

    static func resource(of asset: PHAsset) -> PHAssetResource? {
        let resources = PHAssetResource.assetResources(for: asset)
        let candidates = resources.map { Candidate(type: $0.type, filename: $0.originalFilename, uti: $0.uniformTypeIdentifier) }
        return pick(candidates).map { resources[$0] }
    }
}
