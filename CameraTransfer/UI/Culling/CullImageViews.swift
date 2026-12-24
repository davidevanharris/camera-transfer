import SwiftUI
import UIKit

/// In-memory thumbnails and the few large review images, loaded from the session's source.
@MainActor
final class CullImageCache {
    /// Long edge of review images. "100%" in the review means one pixel of this image per screen point;
    /// larger originals (e.g. the A7CR's 9504 px) are shown at this size to keep memory bounded.
    static let displaySize = 5000
    static let thumbnailSize = 320

    /// The images themselves are kept in one store for the whole app: every session (the Cull tab, Best
    /// Photos, the Wildlife log...) has its own `CullImageCache`, and with a store each their limits added up.
    /// Keys are content identities, so two sessions showing the same photo share it.
    private var thumbnails: NSCache<NSString, UIImage> { CullImageStore.shared.thumbnails }
    private var large: NSCache<NSString, CullDisplayImage> { CullImageStore.shared.large }
    private var peaking: NSCache<NSString, UIImage> { CullImageStore.shared.peaking }
    /// Reduced (about 2048 px) copies of the frames beside the one being looked at, for the slide animation.
    private var reduced: NSCache<NSString, UIImage> { CullImageStore.shared.reduced }
    /// Screen-size previews of every frame of the burst on screen, for scrubbing (`BurstPreloadPlan`).
    private var scrub: NSCache<NSString, UIImage> { CullImageStore.shared.scrub }

    /// Full-size loads under way, so a photo asked for twice at once (the viewer and the review under it, a
    /// preload) is decoded once. The decode is cancelled when everyone waiting for it has gone.
    private static var loading: [CullContentID: CullSharedLoad] = [:]

    /// Keys this session put in the shared store: closing it (or its screen) removes only these, never
    /// the images of another session (the Cull tab keeps its images when Best Photos closes).
    private var thumbnailKeys = Set<NSString>()
    private var largeKeys = Set<NSString>()
    private var peakingKeys = Set<NSString>()
    private var reducedKeys = Set<NSString>()
    private var scrubKeys = Set<NSString>()

    init() {}

    private static func remove<Value>(_ keys: inout Set<NSString>, from cache: NSCache<NSString, Value>) {
        for key in keys { cache.removeObject(forKey: key) }
        keys = []
    }

    private func peakingKey(_ id: CullContentID, edge: Int) -> NSString {
        "\(id.rawValue)|\(edge)" as NSString
    }

    func cachedPeaking(_ id: CullContentID, edge: Int = FocusPeaking.overlaySize) -> UIImage? {
        peaking.object(forKey: peakingKey(id, edge: edge))
    }

    /// Focus-peaking overlay for a display image at a mask of `edge` px on the long edge (computed off the
    /// main thread, cached). The mask size follows the zoom: viewport size at Fit, full mask when zoomed.
    func peaking(for id: CullContentID, display: CullDisplayImage, edge: Int = FocusPeaking.overlaySize) async -> UIImage? {
        if let cached = cachedPeaking(id, edge: edge) { return cached }
        guard let source = display.image.cgImage else { return nil }
        let overlay = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            FocusPeaking.overlay(for: source, maxLongEdge: edge).map { UIImage(cgImage: $0) }
        }.value
        if let overlay {
            let key = peakingKey(id, edge: edge)
            peaking.setObject(overlay, forKey: key, cost: CullImageCost.bytes(overlay))
            peakingKeys.insert(key)
        }
        return overlay
    }

    /// Peaking turned off (or the screen closed): the overlays go.
    func releasePeaking() {
        Self.remove(&peakingKeys, from: peaking)
    }

    func cachedReduced(_ id: CullContentID) -> UIImage? {
        reduced.object(forKey: id.rawValue as NSString)
    }

    /// What a swipe slides in for a frame that is not the current one: its reduced copy when that is
    /// decoded, else its filmstrip thumbnail. A soft photo that slides with the finger is better than
    /// no slide; the sharp image replaces it as soon as the frame is current.
    func slideImage(_ id: CullContentID) -> UIImage? {
        cachedReduced(id) ?? cachedScrub(id) ?? cachedThumbnail(id)
    }

    // MARK: Scrub previews

    func cachedScrub(_ id: CullContentID) -> UIImage? {
        scrub.object(forKey: id.rawValue as NSString)
    }

    /// What scrubbing shows for a frame whose full image is not decoded: its reduced copy (sharper) or its
    /// screen-size preview. Nil when neither is ready (the thumbnail stands in at Fit).
    func scrubImage(_ id: CullContentID) -> UIImage? {
        cachedReduced(id) ?? cachedScrub(id)
    }

    /// A screen-size preview of `item` (long edge at most `edge`), decoded and drawn off the main thread so
    /// it shows at once. Read like a thumbnail: a RAW file's embedded preview, and for Photos items only
    /// what is on this device (never iCloud). Nil when it could not be made or the task was cancelled.
    func scrubPreview(for item: CullItem, source: CullSource, edge: Int) async -> UIImage? {
        if let cached = cachedScrub(item.id) { return cached }
        guard !Task.isCancelled,
              let loaded = try? await source.image(for: item, maxPixelSize: edge, purpose: .thumbnail),
              !Task.isCancelled else { return nil }
        let cg = loaded.image
        let ready = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            // Larger than asked (Photos may give more): a smaller bitmap. Else decoded now, not on first draw.
            if max(cg.width, cg.height) > edge + edge / 8, let small = CullImageResize.downsample(cg, maxLongEdge: edge) {
                return UIImage(cgImage: small)
            }
            let image = UIImage(cgImage: cg)
            return image.preparingForDisplay() ?? image
        }.value
        guard let ready else { return nil }
        let key = item.id.rawValue as NSString
        scrub.setObject(ready, forKey: key, cost: CullImageCost.bytes(ready))
        scrubKeys.insert(key)
        return ready
    }

    /// The previews kept for scrubbing: `limit` bytes in all, and those of frames no longer wanted go (another
    /// burst, or a long burst's window moved on).
    func keepScrubPreviews(only wanted: Set<CullContentID>, limit: Int) {
        scrub.totalCostLimit = max(1, limit)
        let keep = Set(wanted.map { $0.rawValue as NSString })
        for key in scrubKeys where !keep.contains(key) { scrub.removeObject(forKey: key) }
        scrubKeys.formIntersection(keep)
    }

    /// The review closed or memory is short: the scrub previews go.
    func releaseScrubPreviews() {
        Self.remove(&scrubKeys, from: scrub)
    }

    /// A reduced copy (at most `CullImageSizing.neighbourLongEdge` px) of a neighbouring frame: made from the
    /// full image when that is already decoded, else decoded straight at the smaller size. Never keeps a
    /// second full-size image.
    func reducedImage(for item: CullItem, source: CullSource) async -> UIImage? {
        if let cached = cachedReduced(item.id) { return cached }
        let edge = CullImageSizing.longEdge(for: .neighbour)
        var result: UIImage?
        if let full = cachedDisplay(item.id), let cg = full.image.cgImage {
            result = CullImageResize.downsample(cg, maxLongEdge: edge).map { UIImage(cgImage: $0) }
        } else if let loaded = try? await source.image(for: item, maxPixelSize: edge, purpose: .display) {
            let cg = loaded.image
            result = UIImage(cgImage: CullImageResize.downsample(cg, maxLongEdge: edge) ?? cg)
        }
        if let result {
            let key = item.id.rawValue as NSString
            reduced.setObject(result, forKey: key, cost: CullImageCost.bytes(result))
            reducedKeys.insert(key)
        }
        return result
    }

    /// Neighbour copies and overlays go (memory warning, or the screen closes); the images on screen stay.
    func releaseNeighbours() {
        Self.remove(&reducedKeys, from: reduced)
        Self.remove(&peakingKeys, from: peaking)
        Self.remove(&scrubKeys, from: scrub)
    }

    func cachedThumbnail(_ id: CullContentID) -> UIImage? {
        thumbnails.object(forKey: id.rawValue as NSString)
    }

    func thumbnail(for item: CullItem, source: CullSource) async -> UIImage? {
        if let cached = cachedThumbnail(item.id) { return cached }
        guard let loaded = try? await source.image(for: item, maxPixelSize: CullImageCache.thumbnailSize, purpose: .thumbnail) else {
            return nil
        }
        let image = UIImage(cgImage: loaded.image)
        let key = item.id.rawValue as NSString
        thumbnails.setObject(image, forKey: key, cost: CullImageCost.bytes(image))
        thumbnailKeys.insert(key)
        return image
    }

    func cachedDisplay(_ id: CullContentID) -> CullDisplayImage? {
        large.object(forKey: id.rawValue as NSString)
    }

    /// The full-size review image. Nil when the load was cancelled (no reason is recorded: a swipe is not a
    /// failure) or when nothing could be shown (`failure(_:)` says why). When the full-size image cannot be
    /// made but a smaller copy can, that copy is returned with a note; it is not kept as the display
    /// image, so the full size is tried again next time.
    func display(for item: CullItem, source: CullSource) async -> CullDisplayImage? {
        if let cached = cachedDisplay(item.id) { return cached }
        // A new attempt: an earlier reason may have been a busy or cancelled moment, and a viewer must not
        // show it while this load runs.
        failures[item.id] = nil
        do {
            let result: CullDisplayImage
            do {
                result = try await sharedDisplayLoad(item, source: source)
            } catch where !Task.isCancelled && CullDisplayLoadPolicy.isCancellation(error, taskCancelled: false) {
                // The shared load was cancelled by the others waiting for it (they swiped away), not by
                // this caller: load it once more rather than show a good photo as "could not be loaded".
                result = try await sharedDisplayLoad(item, source: source)
            }
            let key = item.id.rawValue as NSString
            if large.object(forKey: key) !== result {
                large.setObject(result, forKey: key, cost: CullImageCost.bytes(result.image))
            }
            largeKeys.insert(key)
            return result
        } catch {
            if CullDisplayLoadPolicy.isCancellation(error, taskCancelled: Task.isCancelled) { return nil }
            let smaller = await reducedImage(for: item, source: source)
            let edge = smaller?.cgImage.map { max($0.width, $0.height) }
            switch CullDisplayLoadPolicy.decide(error: error, taskCancelled: Task.isCancelled, name: item.name, smallerLongEdge: edge) {
            case .cancelled:
                return nil
            case .showSmaller(let note):
                guard let smaller else { return nil }
                return CullDisplayImage(image: smaller, lowConfidence: true, note: note)
            case .failed(let reason):
                failures[item.id] = reason
                return nil
            }
        }
    }

    /// Joins the full-size load of this photo that is already running, or starts one.
    private func sharedDisplayLoad(_ item: CullItem, source: CullSource) async throws -> CullDisplayImage {
        let id = item.id
        let load: CullSharedLoad
        // A load everyone else gave up on is not joined: it ends in a cancellation, not an image.
        if let running = CullImageCache.loading[id], !running.task.isCancelled {
            load = running
        } else {
            load = CullSharedLoad(Task {
                let loaded = try await source.image(for: item, maxPixelSize: CullImageCache.displaySize, purpose: .display)
                return CullDisplayImage(image: UIImage(cgImage: loaded.image), lowConfidence: loaded.lowConfidence, note: loaded.note)
            })
            CullImageCache.loading[id] = load
        }
        let token = load.join()
        defer {
            load.finish(token)
            if load.isIdle, CullImageCache.loading[id] === load { CullImageCache.loading[id] = nil }
        }
        return try await withTaskCancellationHandler {
            try await load.task.value
        } onCancel: {
            Task { @MainActor in
                load.cancel(token)
                // Every caller has gone: the next request for this photo starts a new load.
                if load.task.isCancelled, CullImageCache.loading[id] === load { CullImageCache.loading[id] = nil }
            }
        }
    }

    /// Why a review image could not be shown (so the review shows a message, not an endless spinner).
    /// Cleared when the photo is tried again.
    private(set) var failures: [CullContentID: String] = [:]

    func failure(_ id: CullContentID) -> String? { failures[id] }

    /// The session closed: its images go from the shared store, other sessions' stay. A memory warning
    /// still empties the whole store (`CullImageStore.releaseForMemoryWarning`).
    func removeAll() {
        Self.remove(&thumbnailKeys, from: thumbnails)
        Self.remove(&largeKeys, from: large)
        Self.remove(&peakingKeys, from: peaking)
        Self.remove(&reducedKeys, from: reduced)
        Self.remove(&scrubKeys, from: scrub)
    }
}

/// One full-size load shared by everyone waiting for the same photo.
@MainActor
final class CullSharedLoad {
    let task: Task<CullDisplayImage, Error>
    /// Callers awaiting the result, and those of them whose task was cancelled.
    private var active: Set<Int> = []
    private var cancelled: Set<Int> = []
    private var nextToken = 0

    init(_ task: Task<CullDisplayImage, Error>) { self.task = task }

    func join() -> Int {
        nextToken += 1
        active.insert(nextToken)
        return nextToken
    }

    func finish(_ token: Int) {
        active.remove(token)
        cancelled.remove(token)
    }

    var isIdle: Bool { active.isEmpty }

    /// A caller was cancelled; when every caller still waiting was, the decode is cancelled too (one that
    /// has not started yet is skipped, see `CullBlockingWork.run`).
    func cancel(_ token: Int) {
        guard active.contains(token) else { return }
        cancelled.insert(token)
        if cancelled == active { task.cancel() }
    }
}

/// The app's one store of Cull review images (see `CullImageCache`).
@MainActor
final class CullImageStore {
    static let shared = CullImageStore()

    let thumbnails = NSCache<NSString, UIImage>()
    let large = NSCache<NSString, CullDisplayImage>()
    let peaking = NSCache<NSString, UIImage>()
    let reduced = NSCache<NSString, UIImage>()
    let scrub = NSCache<NSString, UIImage>()

    private init() {
        thumbnails.countLimit = 800
        thumbnails.totalCostLimit = CullImageCost.thumbnailLimit
        // Full-size images: the panes on screen (1, or 2 in Compare) plus one being loaded. Neighbours are
        // kept reduced (`reduced`), so a swipe never needs a second full-size copy.
        large.countLimit = CullImageCost.largeCount
        large.totalCostLimit = CullImageCost.largeLimit
        reduced.countLimit = 4
        reduced.totalCostLimit = CullImageCost.reducedLimit
        // Scrub previews: the budget is set for the burst on screen (`keepScrubPreviews`).
        scrub.totalCostLimit = CullImageCost.scrubLimit
        peaking.countLimit = 6
        peaking.totalCostLimit = CullImageCost.peakingLimit
        // iOS asks for memory back, or the app goes to the background (with no Cull session open as well):
        // every image goes. A view keeps the image it is showing, and anything else loads again when needed.
        let registry = ImageCacheRegistry.shared
        registry.register(thumbnails, name: "Cull thumbnails")
        registry.register(large, name: "Cull full-size images")
        registry.register(peaking, name: "Cull focus peaking")
        registry.register(reduced, name: "Cull neighbour copies")
        registry.register(scrub, name: "Cull scrub previews")
    }

    func releaseForMemoryWarning() {
        large.removeAllObjects()
        peaking.removeAllObjects()
        reduced.removeAllObjects()
        scrub.removeAllObjects()
        thumbnails.removeAllObjects()
    }
}

/// Decoded size of cached Cull images, so the caches are bounded in bytes and not only in count.
enum CullImageCost {
    /// Three full review images (5000 px long edge, about 75 MB each) fit: the panes on screen and one being
    /// loaded; more are evicted.
    static let largeCount = 3
    static let largeLimit = 240 * 1024 * 1024
    /// Four reduced neighbour copies (2048 px, about 17 MB each).
    static let reducedLimit = 80 * 1024 * 1024
    /// Scrub previews before a burst sets its own budget (`BurstPreloadPlan.budgetBytes`, at most 128 MB).
    static let scrubLimit = 32 * 1024 * 1024
    static let peakingLimit = 60 * 1024 * 1024
    static let thumbnailLimit = 120 * 1024 * 1024

    static func bytes(pixelWidth: Int, pixelHeight: Int) -> Int {
        max(0, pixelWidth) * max(0, pixelHeight) * 4
    }

    static func bytes(_ image: UIImage) -> Int {
        guard let cg = image.cgImage else { return 0 }
        return max(cg.bytesPerRow * cg.height, bytes(pixelWidth: cg.width, pixelHeight: cg.height) / 4)
    }
}

final class CullDisplayImage {
    let image: UIImage
    let lowConfidence: Bool
    let note: String?

    init(image: UIImage, lowConfidence: Bool, note: String?) {
        self.image = image
        self.lowConfidence = lowConfidence
        self.note = note
    }
}

/// A thumbnail cell loaded lazily from the session.
struct CullThumbnail: View {
    let model: CullSessionModel
    let id: CullContentID
    var size: CGFloat = 64
    /// "RAW+J" / "RAW" badge in the bottom-left corner.
    var showsFormat = true
    /// Width when it is not square (a slice of the photo in the filmstrip); `size` is then the height.
    var width: CGFloat?

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Rectangle().fill(Color.secondary.opacity(0.15))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: width ?? size, height: size)
        .clipped()
        .overlay(alignment: .bottomLeading) {
            if showsFormat, let format = model.item(id)?.format {
                CullFormatBadge(format: format, compact: size < 70)
                    .padding(2)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if model.isFavorite(id) {
                CullHeartBadge(size: size < 50 ? 8 : 11)
                    .padding(2)
            }
        }
        .task(id: id) {
            if let cached = model.images.cachedThumbnail(id) {
                image = cached
                return
            }
            image = nil
            guard let item = model.item(id), let source = model.source else { return }
            image = await model.images.thumbnail(for: item, source: source)
        }
    }
}

/// Decision / suggestion colours and symbols.
enum CullStyle {
    static func color(_ decision: CullDecision) -> Color {
        switch decision {
        case .keep: return .green
        case .reject: return .red
        case .undecided: return .clear
        }
    }

    static func symbol(_ suggestion: CullSuggestion) -> String {
        switch suggestion {
        case .best: return "star.fill"
        case .keep: return "checkmark.circle"
        case .nearDuplicate, .stackExtra, .soft, .unusable: return "xmark.circle"
        case .pending: return "hourglass"
        case .failed: return "exclamationmark.triangle"
        }
    }

    static func tint(_ suggestion: CullSuggestion) -> Color {
        switch suggestion {
        case .best: return .yellow
        case .keep: return .green
        case .nearDuplicate, .stackExtra, .soft, .unusable: return .red
        case .pending, .failed: return .gray
        }
    }

    static func tint(_ mark: CullFrameMark) -> Color {
        switch mark {
        case .keptByYou, .suggestedKeep: return .green
        case .rejectedByYou, .suggestedReject: return .red
        case .suggestedBest: return .yellow
        case .none: return .gray
        }
    }

    static func symbol(_ eye: EyeState) -> String {
        switch eye {
        case .open: return "eye"
        case .closed: return "eye.slash"
        case .uncertain: return "questionmark.circle"
        }
    }

    static func tint(_ eye: EyeState) -> Color {
        switch eye {
        case .open: return .green
        case .closed: return .red
        case .uncertain: return .gray
        }
    }
}

/// A short line over the photo when what is shown is not the full-size image (a smaller copy, or only a
/// small preview is on the device), so a soft look is not taken for a soft photo.
struct CullImageNoteLabel: View {
    let note: String

    var body: some View {
        Label(note, systemImage: "exclamationmark.circle")
            .font(.caption.weight(.semibold))
            .lineLimit(2)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .overPhotoBackground(RoundedRectangle(cornerRadius: 10))
            .foregroundStyle(.white)
            .allowsHitTesting(false)
    }
}

/// Shown instead of an endless spinner when a review image cannot be loaded.
struct CullImageUnavailable: View {
    let reason: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "photo.badge.exclamationmark")
                .font(.largeTitle)
                .accessibilityHidden(true)
            Text("Can't show this photo")
                .font(.headline)
            Text(reason)
                .font(.footnote)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.white)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}
