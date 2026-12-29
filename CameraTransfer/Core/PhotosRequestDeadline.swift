import Foundation
import Photos

/// Waits for a Photos request (which may download from iCloud) without ever hanging: the request is
/// cancelled and the wait ends with a failure when the task is cancelled or nothing has happened for
/// `stall` seconds. Each progress report restarts the stall timer, so a slow download that is moving
/// is not cut off. The first of answer, stall and cancel wins; later answers are ignored.
enum PhotosRequestDeadline {
    /// Photos did not answer (or report progress) in time.
    struct Stalled: LocalizedError, Equatable {
        var errorDescription: String? { "Photos did not answer in time. Try again." }
    }

    /// Stall limits: photos, and videos or large originals.
    static let photoStall: TimeInterval = 120
    static let largeStall: TimeInterval = 300

    /// `start` begins the request: it calls `finish` with the answer, `progress` on each progress report,
    /// and returns what cancels the request. `timedOut` / `cancelled` are returned on a stall / cancel.
    static func run<T>(stall: TimeInterval, timedOut: T, cancelled: T,
                       start: (_ finish: @escaping (T) -> Void, _ progress: @escaping () -> Void) -> () -> Void) async -> T {
        let state = State<T>(stall: stall, timedOut: timedOut)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
                state.arm(continuation)
                let cancel = start({ state.complete($0, cancelRequest: false) }, { state.touch() })
                state.setCancel(cancel)
                state.watch()
            }
        } onCancel: {
            state.complete(cancelled, cancelRequest: true)
        }
    }

    /// The throwing form: a stall throws `timeoutError`, a cancelled task throws CancellationError.
    static func runThrowing<T>(stall: TimeInterval, timeoutError: Error = Stalled(),
                               start: (_ finish: @escaping (Result<T, Error>) -> Void, _ progress: @escaping () -> Void) -> () -> Void) async throws -> T {
        try await run(stall: stall, timedOut: .failure(timeoutError), cancelled: .failure(CancellationError()), start: start).get()
    }

    private final class State<T>: @unchecked Sendable {
        private let lock = NSLock()
        private let stallNanos: UInt64
        private let timedOut: T
        private var continuation: CheckedContinuation<T, Never>?
        private var done = false
        private var value: T?
        private var cancel: (() -> Void)?
        private var cancelWanted = false
        private var lastActivity = DispatchTime.now().uptimeNanoseconds

        init(stall: TimeInterval, timedOut: T) {
            stallNanos = UInt64(max(0, stall) * 1_000_000_000)
            self.timedOut = timedOut
        }

        func arm(_ continuation: CheckedContinuation<T, Never>) {
            lock.lock()
            if done, let value {
                lock.unlock()
                continuation.resume(returning: value)
                return
            }
            self.continuation = continuation
            lock.unlock()
        }

        /// First call wins; `cancelRequest` also cancels the Photos request.
        func complete(_ result: T, cancelRequest: Bool) {
            lock.lock()
            guard !done else { lock.unlock(); return }
            done = true
            value = result
            let pending = continuation
            continuation = nil
            var toCancel: (() -> Void)?
            if cancelRequest {
                cancelWanted = true
                toCancel = cancel
            }
            cancel = nil
            lock.unlock()
            // The request is cancelled before the waiter goes on, so nothing of it is still running then.
            toCancel?()
            pending?.resume(returning: result)
        }

        func setCancel(_ cancel: @escaping () -> Void) {
            lock.lock()
            if cancelWanted {
                lock.unlock()
                cancel()
                return
            }
            if !done { self.cancel = cancel }
            lock.unlock()
        }

        func touch() {
            lock.lock()
            lastActivity = DispatchTime.now().uptimeNanoseconds
            lock.unlock()
        }

        /// Checks for a stall when the limit since the last activity is up; waits again after progress.
        func watch() {
            lock.lock()
            let finished = done
            let due = lastActivity &+ stallNanos
            lock.unlock()
            if finished { return }
            if DispatchTime.now().uptimeNanoseconds >= due {
                complete(timedOut, cancelRequest: true)
                return
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: DispatchTime(uptimeNanoseconds: due)) { self.watch() }
        }
    }
}

extension PhotosRequestDeadline {
    /// Streams a Photos resource to `url` like PHAssetResourceManager.writeData, but cancellable and with a
    /// stall limit (each chunk and download report counts as progress). A partial file is removed on failure.
    static func writeResource(_ resource: PHAssetResource, to url: URL, options: PHAssetResourceRequestOptions,
                              stall: TimeInterval = largeStall) async throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let writer = ChunkWriter(try FileHandle(forWritingTo: url))
        do {
            let _: Void = try await runThrowing(stall: stall) { finish, progress in
                options.progressHandler = { _ in progress() }
                let manager = PHAssetResourceManager.default()
                let id = manager.requestData(for: resource, options: options, dataReceivedHandler: { data in
                    progress()
                    writer.write(data)
                }, completionHandler: { error in
                    let writeError = writer.close()
                    if let error = error ?? writeError { finish(.failure(error)) } else { finish(.success(())) }
                })
                return { manager.cancelDataRequest(id) }
            }
        } catch {
            _ = writer.close()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    /// Writes chunks to a file; keeps the first write error.
    private final class ChunkWriter: @unchecked Sendable {
        private let lock = NSLock()
        private var handle: FileHandle?
        private var error: Error?

        init(_ handle: FileHandle) { self.handle = handle }

        func write(_ data: Data) {
            lock.lock()
            defer { lock.unlock() }
            guard error == nil, let handle else { return }
            do { try handle.write(contentsOf: data) } catch { self.error = error }
        }

        /// Closes the file (once) and returns the first error.
        func close() -> Error? {
            lock.lock()
            defer { lock.unlock() }
            if let handle {
                do { try handle.close() } catch { if self.error == nil { self.error = error } }
                self.handle = nil
            }
            return error
        }
    }
}
