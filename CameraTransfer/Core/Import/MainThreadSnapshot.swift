import Foundation

/// A reading of state that only the main thread may touch (ImageCaptureCore changes a camera's catalogue
/// there), for a watchdog on another thread. Off the main thread `value` asks the main thread for a fresh
/// reading and returns the last one made (nil before the first); it never waits for the main thread, so it
/// cannot deadlock when the main thread waits on the watchdog.
final class MainThreadSnapshot<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: Value?
    private let read: () -> Value

    init(read: @escaping () -> Value) {
        self.read = read
        if Thread.isMainThread { latest = read() }
    }

    var value: Value? {
        if Thread.isMainThread {
            let fresh = read()
            store(fresh)
            return fresh
        }
        DispatchQueue.main.async { self.store(self.read()) }
        lock.lock()
        defer { lock.unlock() }
        return latest
    }

    private func store(_ value: Value) {
        lock.lock()
        latest = value
        lock.unlock()
    }
}
