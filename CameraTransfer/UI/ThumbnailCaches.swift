import SwiftUI
import UIKit

/// Lets a decoded CGImage cross from a background task back to the main actor.
struct SendableCGImage: @unchecked Sendable {
    let image: CGImage?
    init(_ image: CGImage?) { self.image = image }
}

/// Byte limits for the app's small-image caches: each was bounded only by count, and a count of large images
/// (a camera's thumbnail that came back as a full JPEG) has no bound in bytes. Each cache also empties itself
/// when iOS asks for memory.
enum ThumbnailCacheLimits {
    /// 64 MB: about 160 thumbnails of 320 px on screen and around it.
    static let bytes = 64 * 1024 * 1024

    /// Decoded bytes of an image (4 bytes per pixel).
    static func cost(_ image: UIImage) -> Int {
        if let cg = image.cgImage { return max(cg.bytesPerRow * cg.height, cg.width * cg.height * 4) }
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        return pixels.isFinite ? max(0, Int(pixels) * 4) : 0
    }

    /// Empties `cache` on every memory warning and whenever the app goes to the background, for as long as
    /// the cache lives (`ImageCacheRegistry`).
    static func clearOnMemoryWarning<Key: AnyObject, Value: AnyObject>(_ cache: NSCache<Key, Value>, name: String = "thumbnails") {
        ImageCacheRegistry.shared.register(cache, name: name)
    }
}

/// Every in-memory image cache of the app, so all of them are bounded in bytes and all of them let go of
/// their images when iOS asks for memory and when the app goes to the background.
///
/// iOS ends an app that uses too much memory without a crash report, and an app in the background is allowed
/// far less than one on screen: images kept for a screen nobody is looking at made the app a first choice to
/// end after leaving it. A view keeps the image it shows (its own reference); anything else loads again when
/// it is needed.
final class ImageCacheRegistry: @unchecked Sendable {
    static let shared = ImageCacheRegistry(listensToSystemPressure: true)

    struct Entry {
        let name: String
        let costLimit: () -> Int?
        let removeAll: () -> Void
    }

    private let lock = NSLock()
    private var entries: [(id: ObjectIdentifier, entry: Entry, isAlive: () -> Bool)] = []
    private var observers: [NSObjectProtocol] = []
    private let center: NotificationCenter
    /// The system's memory-pressure event: it comes in the background too, where no memory warning
    /// notification is posted to a suspended-soon app, and before iOS ends the app for memory.
    private var pressureSource: DispatchSourceMemoryPressure?
    /// How many times everything was released (tests, diagnostics).
    private(set) var releaseCount = 0

    /// `listensToSystemPressure` is false for registries made in tests (the system event is not theirs).
    init(center: NotificationCenter = .default, listensToSystemPressure: Bool = false) {
        self.center = center
        for name in [UIApplication.didReceiveMemoryWarningNotification, UIApplication.didEnterBackgroundNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.releaseAll()
            })
        }
        if listensToSystemPressure {
            let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
            source.setEventHandler { [weak self] in self?.releaseAll() }
            source.resume()
            pressureSource = source
        }
    }

    deinit {
        for observer in observers { center.removeObserver(observer) }
        pressureSource?.cancel()
    }

    /// Whether the system memory-pressure event empties the caches too (tests).
    var listensToSystemPressure: Bool { pressureSource != nil }

    /// Registers something other than an NSCache that holds memory it can rebuild (a model, a Core Image
    /// context's caches, a renderer's decoded stills): `release` is called with the caches, for as long as
    /// `owner` lives (held weakly). `release` must not block for long: it can run on the main thread.
    func register(owner: AnyObject, name: String, release: @escaping () -> Void) {
        let entry = Entry(name: name, costLimit: { nil }, removeAll: release)
        lock.lock()
        entries.removeAll { !$0.isAlive() || ($0.id == ObjectIdentifier(owner) && $0.entry.name == name) }
        entries.append((ObjectIdentifier(owner), entry, { [weak owner] in owner != nil }))
        lock.unlock()
    }

    /// Names of everything registered and alive, caches and other holders (tests, diagnostics).
    var registeredNames: [String] {
        lock.lock()
        defer { lock.unlock() }
        return entries.filter { $0.isAlive() }.map(\.entry.name)
    }

    /// Registers `cache` (held weakly). A cache with no byte limit is refused in debug builds: a count of
    /// large images has no bound in memory.
    func register<Key: AnyObject, Value: AnyObject>(_ cache: NSCache<Key, Value>, name: String) {
        assert(cache.totalCostLimit > 0, "\(name): an image cache needs a limit in bytes")
        let entry = Entry(name: name,
                          costLimit: { [weak cache] in cache.map(\.totalCostLimit) },
                          removeAll: { [weak cache] in cache?.removeAllObjects() })
        lock.lock()
        entries.removeAll { !$0.isAlive() || $0.id == ObjectIdentifier(cache) }
        entries.append((ObjectIdentifier(cache), entry, { [weak cache] in cache != nil }))
        lock.unlock()
    }

    /// The caches alive now, with their byte limits (tests, diagnostics).
    var registered: [(name: String, costLimit: Int)] {
        lock.lock()
        defer { lock.unlock() }
        return entries.compactMap { item in item.entry.costLimit().map { (item.entry.name, $0) } }
    }

    /// Memory warning, system memory pressure or background: every registered cache is emptied and every
    /// registered holder lets go of what it can rebuild.
    func releaseAll() {
        lock.lock()
        entries.removeAll { !$0.isAlive() }
        let current = entries.map(\.entry)
        releaseCount += 1
        lock.unlock()
        for entry in current { entry.removeAll() }
    }
}

/// Loads camera thumbnails with limited concurrency (cameras dislike many parallel requests)
/// and caches them in memory. Most recently requested thumbnails are served first.
@MainActor
final class RemoteThumbnailLoader {
    private let cache = NSCache<NSString, UIImage>()
    private var client: CameraClient?
    private var active = 0
    private let maxConcurrent = 2
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// While paused (for example during downloads) no new thumbnail requests are sent.
    var isPaused = false {
        didSet {
            if !isPaused { pump() }
        }
    }

    init() {
        cache.countLimit = 600
        cache.totalCostLimit = ThumbnailCacheLimits.bytes
        ThumbnailCacheLimits.clearOnMemoryWarning(cache)
    }

    func reset(client: CameraClient?) {
        self.client = client
        cache.removeAllObjects()
    }

    func cachedImage(for photo: RemotePhoto) -> UIImage? {
        cache.object(forKey: photo.id as NSString)
    }

    /// Puts an image in the cache (screenshot mode's sample thumbnails).
    func prime(_ image: UIImage, for photo: RemotePhoto) {
        cache.setObject(image, forKey: photo.id as NSString, cost: ThumbnailCacheLimits.cost(image))
    }

    func image(for photo: RemotePhoto) async -> UIImage? {
        if let cached = cachedImage(for: photo) { return cached }
        await acquire()
        defer { release() }
        if Task.isCancelled { return nil }
        if let cached = cachedImage(for: photo) { return cached }
        guard let client else { return nil }
        guard let data = try? await client.thumbnailData(for: photo), !data.isEmpty else { return nil }
        let decoded: CGImage? = await Task.detached(priority: .utility) {
            SendableCGImage(ThumbnailGenerator.imageThumbnail(from: data, maxPixelSize: 320))
        }.value.image
        let image: UIImage?
        if let decoded {
            image = UIImage(cgImage: decoded)
        } else {
            image = UIImage(data: data)
        }
        if let image {
            cache.setObject(image, forKey: photo.id as NSString, cost: ThumbnailCacheLimits.cost(image))
        }
        return image
    }

    private func acquire() async {
        if active < maxConcurrent && !isPaused {
            active += 1
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters.append(continuation)
        }
        // The slot was handed over by pump(), which already incremented `active`.
    }

    private func release() {
        active -= 1
        pump()
    }

    private func pump() {
        while !isPaused && active < maxConcurrent && !waiters.isEmpty {
            let next = waiters.removeLast()
            active += 1
            next.resume()
        }
    }
}

/// Thumbnails for files already saved on the phone.
final class LocalThumbnailCache: @unchecked Sendable {
    static let shared = LocalThumbnailCache()

    private let cache = NSCache<NSURL, UIImage>()

    init() {
        cache.countLimit = 800
        cache.totalCostLimit = ThumbnailCacheLimits.bytes
        ThumbnailCacheLimits.clearOnMemoryWarning(cache)
    }

    func cachedImage(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func thumbnail(for file: LocalFile) async -> UIImage? {
        if let cached = cachedImage(for: file.url) { return cached }
        let url = file.url
        let cgImage: CGImage?
        if file.kind == .video {
            cgImage = await ThumbnailGenerator.videoThumbnail(at: url, maxPixelSize: 320)
        } else {
            cgImage = await Task.detached(priority: .utility) {
                SendableCGImage(ThumbnailGenerator.imageThumbnail(at: url, maxPixelSize: 320))
            }.value.image
        }
        guard let cgImage else { return nil }
        let image = UIImage(cgImage: cgImage)
        cache.setObject(image, forKey: url as NSURL, cost: ThumbnailCacheLimits.cost(image))
        return image
    }

    func remove(_ url: URL) {
        cache.removeObject(forKey: url as NSURL)
    }
}
