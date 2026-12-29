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
//
// The time limit counts from the last chunk, not from the start: a large original on a slow device that
// keeps arriving is never cut off, while a request that stalls ends after `timeout` with no data. A
// second, overall limit grows with the size allowed (`timeout` plus one second per MB), so even a read
// that trickles cannot run forever. PhotoKit has no public expected size for a resource, so the
// overall limit is based on the cap.

/// Starts one data request and returns how to cancel it. Photos may call the handlers on any queue,
/// before or after this returns. A fake in tests drives them from several threads.
protocol PhotosResourceStreaming: Sendable {
    func start(onChunk: @escaping @Sendable (Data) -> Void,
               onFinish: @escaping @Sendable (Error?) -> Void) -> @Sendable () -> Void
}

/// The real request: a Photos resource, from this device only. Nothing here downloads from iCloud: a resource
/// that is only in iCloud ends the read as `.notLocal` (`isNotLocal`), and the caller decides what to do, under
/// the person's iCloud setting, with its own request. (Every reader of these bounded reads wants the local
/// bytes: Cull's local JPEG, Learn's photo details, `wholeData`.)
struct PhotosResourceStream: PhotosResourceStreaming, @unchecked Sendable {
    let resource: PHAssetResource

    func start(onChunk: @escaping @Sendable (Data) -> Void,
               onFinish: @escaping @Sendable (Error?) -> Void) -> @Sendable () -> Void {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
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

        /// The most bytes this target accepts.
        var byteLimit: Int {
            switch self {
            case .prefix(let limit): return max(0, limit)
            case .file(_, let cap, _): return max(0, cap)
            }
        }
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

    /// Bytes per second a read is assumed to manage at the very least, for the overall time limit.
    static let slowestBytesPerSecond: Double = 1024 * 1024

    /// The folder every read's temporary file goes in.
    static let temporaryFolder = FileManager.default.temporaryDirectory
        .appendingPathComponent("PhotosResourceRead", isDirectory: true)

    /// Removes the files an earlier run left behind (the app was stopped mid-read). Runs once per launch,
    /// before the first temporary file of this run is handed out, so it never removes a file in use.
    static func sweepLeftoverFilesOnce() { _ = sweptOnce }

    private static let sweptOnce: Void = { removeAllFiles(in: temporaryFolder) }()

    /// Removes every file in `folder` (not the folder). Returns how many were removed.
    @discardableResult
    static func removeAllFiles(in folder: URL) -> Int {
        let fileManager = FileManager.default
        guard let names = try? fileManager.contentsOfDirectory(atPath: folder.path) else { return 0 }
        var removed = 0
        for name in names where (try? fileManager.removeItem(at: folder.appendingPathComponent(name))) != nil {
            removed += 1
        }
        return removed
    }

    /// A temporary file for one read (the caller removes it when done; a read that fails removes it).
    static func temporaryFile(extension ext: String) -> URL {
        sweepLeftoverFilesOnce()
        try? FileManager.default.createDirectory(at: temporaryFolder, withIntermediateDirectories: true)
        let clean = ext.isEmpty ? "bin" : ext.lowercased()
        return temporaryFolder.appendingPathComponent(UUID().uuidString + "." + clean)
    }

    /// The overall time limit for a read into `target` with the given no-progress limit.
    static func totalLimit(for target: Target, timeout: TimeInterval) -> TimeInterval {
        timeout + Double(target.byteLimit) / slowestBytesPerSecond
    }

    /// Reads a resource into `target`. Ends at once when the task is cancelled, when no chunk has arrived
    /// for `timeout` seconds, or after `totalLimit` seconds in all (by default `totalLimit(for:timeout:)`).
    static func read(_ stream: PhotosResourceStreaming, into target: Target, timeout: TimeInterval,
                     totalLimit: TimeInterval? = nil) async -> Outcome {
        let collector = PhotosResourceCollector(target)
        let total = totalLimit ?? Self.totalLimit(for: target, timeout: timeout)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Outcome, Never>) in
                collector.onDone { continuation.resume(returning: $0) }
                if Task.isCancelled { collector.stop(.cancelled) }
                // Cancelled before it started: no request is made at all.
                guard !collector.isDone else { return }
                let cancel = stream.start(onChunk: { collector.receive($0) }, onFinish: { collector.finish($0) })
                collector.setCancel(cancel)
                collector.armTimeout(idle: timeout, total: total)
            }
        } onCancel: {
            collector.stop(.cancelled)
        }
    }

    /// The whole resource as `Data`, read through a temporary file and mapped rather than grown in
    /// memory. Nil when it cannot be read from this device or is over `cap`.
    static func wholeData(of resource: PHAssetResource, cap: Int, timeout: TimeInterval = 120,
                          addressSpaceFull: @Sendable () -> Bool = { AddressSpaceGate.shared.isNearlyFull() }) async -> Data? {
        // A mapped file takes address space as large as itself: none is mapped while it is nearly used up (the
        // caller says the photo could not be read; nothing is lost).
        guard !addressSpaceFull() else { return nil }
        let url = temporaryFile(extension: (resource.originalFilename as NSString).pathExtension)
        let outcome = await read(PhotosResourceStream(resource: resource),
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
    private let startedAt = DispatchTime.now().uptimeNanoseconds
    private var lastProgressAt = DispatchTime.now().uptimeNanoseconds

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
        if !chunk.isEmpty { lastProgressAt = DispatchTime.now().uptimeNanoseconds }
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

    /// Ends the read as `.timedOut` once no chunk has arrived for `idle` seconds or `total` seconds have
    /// passed since it began; until then it checks again when the earlier of the two would be reached.
    func armTimeout(idle: TimeInterval, total: TimeInterval) {
        let idleNanos = Self.nanoseconds(idle)
        let totalNanos = Self.nanoseconds(total)
        lock.lock()
        guard outcome == nil else { lock.unlock(); return }
        let now = DispatchTime.now().uptimeNanoseconds
        let deadline = min(Self.adding(lastProgressAt, idleNanos), Self.adding(startedAt, totalNanos))
        if now >= deadline {
            let deliver = end(.timedOut)
            lock.unlock()
            deliver()
            return
        }
        lock.unlock()
        // Waits at most an hour before checking again, so the wait never overflows a dispatch time.
        let wait = Int(min(deadline - now, 3_600_000_000_000))
        DispatchQueue.global().asyncAfter(deadline: .now() + .nanoseconds(wait)) { [weak self] in
            self?.armTimeout(idle: idle, total: total)
        }
    }

    /// Seconds as nanoseconds, never trapping: negative or NaN is 0, anything over about 30 years is capped.
    static func nanoseconds(_ seconds: TimeInterval) -> UInt64 {
        guard seconds.isFinite, seconds > 0 else { return seconds == .infinity ? 1_000_000_000_000_000_000 : 0 }
        return UInt64(min(seconds, 1_000_000_000) * 1_000_000_000)
    }

    private static func adding(_ a: UInt64, _ b: UInt64) -> UInt64 {
        let (sum, overflow) = a.addingReportingOverflow(b)
        return overflow ? UInt64.max : sum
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
