import CoreGraphics
import Foundation

/// What a review image is needed for. Only the images on screen are held at full size; everything else is
/// shown from a reduced copy, so the full-size count stays at about three (current, compare partner, one
/// being loaded).
enum CullImageRole: Equatable, Sendable {
    /// The photo being looked at (or one of the two compare panes): zoom and 100% need every pixel.
    case current
    /// The previous / next frame, only ever seen sliding in during a swipe.
    case neighbour
    /// The frame a Keep or Reject moves to, seen flying in after the decision.
    case afterDecision
    /// The 320 px filmstrip thumbnail.
    case thumbnail
}

enum CullImageSizing {
    /// Long edge of the full review image (the same limit `CullImageCache.displaySize` loads at).
    static let fullLongEdge = 5000
    /// Long edge of a neighbour's reduced copy: more than twice what a phone shows at Fit.
    static let neighbourLongEdge = 2048
    static let thumbnailLongEdge = 320
    /// Peaking is judged at Fit on a mask of at least this long edge (so it looks as it always did).
    static let peakingFitFloor = 1536
    /// Zoomed in, the peaking mask is the app's usual 2048 px one.
    static let peakingZoomedEdge = 2048

    /// Largest number of full-size images alive at once: the panes on screen plus the one being loaded.
    static func fullImageBudget(comparing: Bool) -> Int {
        (comparing ? 2 : 1) + 1
    }

    /// Long edge to load or keep for `role`. `fullLongEdge` is what the full image would be (never
    /// upscaled). Zoom does not change the size of a role: the current frame is always full size, the
    /// others never are.
    static func longEdge(for role: CullImageRole, zoomed: Bool = false, available: Int = fullLongEdge) -> Int {
        let wanted: Int
        switch role {
        case .current: wanted = fullLongEdge
        case .neighbour, .afterDecision: wanted = neighbourLongEdge
        case .thumbnail: wanted = thumbnailLongEdge
        }
        return max(1, min(wanted, available))
    }

    /// Whether a role is kept at full size.
    static func isFullSize(_ role: CullImageRole) -> Bool { role == .current }

    /// Long edge of the focus-peaking mask: the viewport (in pixels, clamped) at Fit, the full 2048 px
    /// one when zoomed in.
    static func peakingEdge(zoomed: Bool, viewportLongEdgePixels: Int) -> Int {
        if zoomed { return peakingZoomedEdge }
        return min(peakingZoomedEdge, max(peakingFitFloor, viewportLongEdgePixels))
    }

    /// Size that fits `maxLongEdge` and keeps the aspect ratio; never larger than the original.
    static func reducedSize(width: Int, height: Int, maxLongEdge: Int) -> (width: Int, height: Int) {
        guard width > 0, height > 0, maxLongEdge > 0 else { return (max(0, width), max(0, height)) }
        let longEdge = max(width, height)
        guard longEdge > maxLongEdge else { return (width, height) }
        let ratio = Double(maxLongEdge) / Double(longEdge)
        return (max(1, Int((Double(width) * ratio).rounded())), max(1, Int((Double(height) * ratio).rounded())))
    }

    /// Decoded bytes of an RGBA image of this size.
    static func bytes(width: Int, height: Int) -> Int {
        max(0, width) * max(0, height) * 4
    }
}

/// Reduced copies of decoded images (new bitmaps that do not keep the original alive).
enum CullImageResize {
    /// `image` scaled to at most `maxLongEdge` on its long edge; the image itself when it is already small
    /// enough. Nil when no bitmap could be made.
    static func downsample(_ image: CGImage, maxLongEdge: Int) -> CGImage? {
        let target = CullImageSizing.reducedSize(width: image.width, height: image.height, maxLongEdge: maxLongEdge)
        guard target.width != image.width || target.height != image.height else { return image }
        return redraw(image, from: CGRect(x: 0, y: 0, width: image.width, height: image.height),
                      width: target.width, height: target.height)
    }

    /// A copy of the part `rect` (pixels) of `image` in its own bitmap, so the full image is not kept
    /// alive by a small crop (`CGImage.cropping` shares the original's memory).
    static func copyCrop(_ image: CGImage, rect: CGRect) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let clipped = rect.integral.intersection(bounds)
        guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else { return nil }
        return redraw(image, from: clipped, width: Int(clipped.width), height: Int(clipped.height))
    }

    private static func redraw(_ image: CGImage, from source: CGRect, width: Int, height: Int) -> CGImage? {
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)
        guard let space,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        // Draw the whole image so that `source` fills the context.
        let scaleX = CGFloat(width) / source.width
        let scaleY = CGFloat(height) / source.height
        let drawRect = CGRect(x: -source.minX * scaleX,
                              y: -(CGFloat(image.height) - source.maxY) * scaleY,
                              width: CGFloat(image.width) * scaleX,
                              height: CGFloat(image.height) * scaleY)
        context.draw(image, in: drawRect)
        return context.makeImage()
    }
}
