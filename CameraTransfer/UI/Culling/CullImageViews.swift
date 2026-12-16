import SwiftUI
import UIKit

/// In-memory thumbnails and the few large review images, loaded from the session's source.
@MainActor
final class CullImageCache {
    /// Long edge of review images. "100%" in the review means one pixel of this image per screen point;
    /// larger originals (e.g. the A7CR's 9504 px) are shown at this size to keep memory bounded.
    static let displaySize = 5000
    static let thumbnailSize = 320

    private let thumbnails = NSCache<NSString, UIImage>()
    private let large = NSCache<NSString, CullDisplayImage>()
    private let peaking = NSCache<NSString, UIImage>()

    private var memoryWarning: NSObjectProtocol?

    init() {
        thumbnails.countLimit = 800
        thumbnails.totalCostLimit = CullImageCost.thumbnailLimit
        // Up to four compare panes plus the prefetched next frame, within the byte limit.
        large.countLimit = 6
        large.totalCostLimit = CullImageCost.largeLimit
        peaking.countLimit = 6
        peaking.totalCostLimit = CullImageCost.peakingLimit
        // iOS asks for memory back: drop the big images. A view keeps the image it is showing, and
        // anything else loads again when it is needed.
        memoryWarning = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.large.removeAllObjects()
                self?.peaking.removeAllObjects()
            }
        }
    }

    deinit {
        if let memoryWarning { NotificationCenter.default.removeObserver(memoryWarning) }
    }

    func cachedPeaking(_ id: CullContentID) -> UIImage? {
        peaking.object(forKey: id.rawValue as NSString)
    }

    /// Focus-peaking overlay for a display image (computed off the main thread, cached).
    func peaking(for id: CullContentID, display: CullDisplayImage) async -> UIImage? {
        if let cached = cachedPeaking(id) { return cached }
        guard let source = display.image.cgImage else { return nil }
        let overlay = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            FocusPeaking.overlay(for: source).map { UIImage(cgImage: $0) }
        }.value
        if let overlay { peaking.setObject(overlay, forKey: id.rawValue as NSString, cost: CullImageCost.bytes(overlay)) }
        return overlay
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
        thumbnails.setObject(image, forKey: item.id.rawValue as NSString, cost: CullImageCost.bytes(image))
        return image
    }

    func cachedDisplay(_ id: CullContentID) -> CullDisplayImage? {
        large.object(forKey: id.rawValue as NSString)
    }

    func display(for item: CullItem, source: CullSource) async -> CullDisplayImage? {
        if let cached = cachedDisplay(item.id) { return cached }
        do {
            let loaded = try await source.image(for: item, maxPixelSize: CullImageCache.displaySize, purpose: .display)
            let result = CullDisplayImage(image: UIImage(cgImage: loaded.image), lowConfidence: loaded.lowConfidence, note: loaded.note)
            large.setObject(result, forKey: item.id.rawValue as NSString, cost: CullImageCost.bytes(result.image))
            return result
        } catch {
            failures[item.id] = (error as? LocalizedError)?.errorDescription ?? "\(item.name) could not be shown."
            return nil
        }
    }

    /// Why a review image could not be shown (so the review shows a message, not an endless spinner).
    private(set) var failures: [CullContentID: String] = [:]

    func failure(_ id: CullContentID) -> String? { failures[id] }

    func removeAll() {
        thumbnails.removeAllObjects()
        large.removeAllObjects()
        peaking.removeAllObjects()
    }
}

/// Decoded size of cached Cull images, so the caches are bounded in bytes and not only in count.
enum CullImageCost {
    /// Four full review images (5000 px long edge, about 75 MB each) fit; more are evicted.
    static let largeLimit = 320 * 1024 * 1024
    static let peakingLimit = 120 * 1024 * 1024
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
        .frame(width: size, height: size)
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
