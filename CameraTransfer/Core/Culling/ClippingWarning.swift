import Foundation
import CoreGraphics

/// Blown-highlight warning for the photo on screen while culling: which parts of a small downsampled copy
/// are clipped white or blocked black, and whether the clipped white falls on the subject.
///
/// Uses the same test as the editor's histogram (`PhotoEditHistogram`: a channel at the top for
/// highlights, at the bottom for shadows), with a small tolerance because a downsampled JPEG preview
/// rarely keeps an exact 255 or 0. Nothing here runs Vision or Core ML: the subject box is the cached one.
enum ClippingWarning {
    /// Levels (0...255) at or beyond which a pixel counts as clipped.
    struct Thresholds: Equatable, Sendable {
        /// A pixel whose brightest channel is at or above this is a clipped highlight.
        var highlight: UInt8 = 250
        /// A pixel whose brightest channel is at or below this is a blocked shadow (all channels near black).
        var shadow: UInt8 = 4

        static let standard = Thresholds()
    }

    /// One cell per pixel of the downsampled copy, row-major, top row first.
    struct Mask: Equatable, Sendable {
        static let clear: UInt8 = 0
        static let highlight: UInt8 = 1
        static let shadow: UInt8 = 2

        let width: Int
        let height: Int
        let cells: [UInt8]

        static let empty = Mask(width: 0, height: 0, cells: [])

        var highlightCount: Int { cells.reduce(0) { $0 + ($1 == Self.highlight ? 1 : 0) } }
        var shadowCount: Int { cells.reduce(0) { $0 + ($1 == Self.shadow ? 1 : 0) } }
        /// Share of the frame clipped white (0...1).
        var highlightShare: Double { cells.isEmpty ? 0 : Double(highlightCount) / Double(cells.count) }
        /// Share of the frame blocked black (0...1).
        var shadowShare: Double { cells.isEmpty ? 0 : Double(shadowCount) / Double(cells.count) }
        var isClear: Bool { !cells.contains { $0 != Self.clear } }
    }

    /// Clipped highlights inside a box: how many cells it covers and how many of them are clipped.
    struct BoxOverlap: Equatable, Sendable {
        let cellsInBox: Int
        let clippedInBox: Int
        /// Share of the box clipped white (0 when the box covers no cells).
        var fraction: Double { cellsInBox > 0 ? Double(clippedInBox) / Double(cellsInBox) : 0 }
    }

    /// What the review shows for one photo.
    struct Result: @unchecked Sendable {
        let mask: Mask
        let overlay: CGImage?
        let subjectClipped: Bool
    }

    /// Long edge of the downsampled copy the mask is made from.
    static let workingLongEdge = 640
    /// The badge shows when at least this share of the subject box is clipped white...
    static let subjectBadgeShare = 0.03
    /// ...and that is at least this many cells (a tiny box with two white pixels is not a warning).
    static let subjectBadgeMinimumCells = 8
    /// Wording of the badge.
    static let subjectBadgeText = "Highlights clipped on the subject"
    /// Overlay colours (RGB): clipped highlights red, blocked shadows blue, like zebras in a camera.
    static let highlightColour: (UInt8, UInt8, UInt8) = (255, 40, 40)
    static let shadowColour: (UInt8, UInt8, UInt8) = (40, 120, 255)

    // MARK: Mask

    /// The mask of RGBA8 pixels (any alpha; the first three bytes of each pixel are R, G, B).
    static func mask(rgba pixels: UnsafeRawBufferPointer, width: Int, height: Int, bytesPerRow: Int,
                     thresholds: Thresholds = .standard) -> Mask {
        guard width > 0, height > 0, bytesPerRow >= width * 4, pixels.count >= bytesPerRow * (height - 1) + width * 4 else {
            return .empty
        }
        var cells = [UInt8](repeating: Mask.clear, count: width * height)
        for y in 0..<height {
            let row = y * bytesPerRow
            for x in 0..<width {
                let i = row + x * 4
                let brightest = max(pixels[i], pixels[i + 1], pixels[i + 2])
                if brightest >= thresholds.highlight {
                    cells[y * width + x] = Mask.highlight
                } else if brightest <= thresholds.shadow {
                    cells[y * width + x] = Mask.shadow
                }
            }
        }
        return Mask(width: width, height: height, cells: cells)
    }

    /// Convenience for tightly packed RGBA8 pixels.
    static func mask(rgba pixels: [UInt8], width: Int, height: Int, thresholds: Thresholds = .standard) -> Mask {
        pixels.withUnsafeBytes { mask(rgba: $0, width: width, height: height, bytesPerRow: width * 4, thresholds: thresholds) }
    }

    // MARK: Subject overlap

    /// Clipped highlights inside a normalised box (origin top-left, 0...1). A cell is inside when its
    /// centre is; a box smaller than one cell still covers the cell under its centre.
    static func overlap(_ mask: Mask, box: NormRect) -> BoxOverlap {
        guard mask.width > 0, mask.height > 0, box.width > 0, box.height > 0,
              box.x.isFinite, box.y.isFinite, box.width.isFinite, box.height.isFinite else {
            return BoxOverlap(cellsInBox: 0, clippedInBox: 0)
        }
        let w = Double(mask.width), h = Double(mask.height)
        func range(_ start: Double, _ length: Double, _ size: Double, _ count: Int) -> Range<Int> {
            let lo = max(0, min(1, start)), hi = max(0, min(1, start + length))
            guard hi > lo else { return 0..<0 }
            // Cells whose centre (index + 0.5) lies in [lo, hi) of the size.
            var first = Int((lo * size - 0.5).rounded(.up))
            var last = Int((hi * size - 0.5).rounded(.up)) - 1
            first = max(0, first)
            last = min(count - 1, last)
            if last < first {
                let centre = min(count - 1, max(0, Int((lo + hi) / 2 * size)))
                return centre..<(centre + 1)
            }
            return first..<(last + 1)
        }
        let xs = range(box.x, box.width, w, mask.width)
        let ys = range(box.y, box.height, h, mask.height)
        guard !xs.isEmpty, !ys.isEmpty else { return BoxOverlap(cellsInBox: 0, clippedInBox: 0) }
        var clipped = 0
        for y in ys {
            let row = y * mask.width
            for x in xs where mask.cells[row + x] == Mask.highlight { clipped += 1 }
        }
        return BoxOverlap(cellsInBox: xs.count * ys.count, clippedInBox: clipped)
    }

    /// The badge rule: enough of the subject clipped white, by share and by count.
    static func showsSubjectBadge(_ overlap: BoxOverlap) -> Bool {
        overlap.cellsInBox > 0
            && overlap.clippedInBox >= subjectBadgeMinimumCells
            && overlap.fraction >= subjectBadgeShare
    }

    /// The cached subject box worth checking: none when the analysis found no subject (it fell back to
    /// the centre of the frame) or the photo is not analysed yet.
    static func subjectBox(from analysis: FrameAnalysis?) -> NormRect? {
        guard let analysis, analysis.subjectMethod != .centre, analysis.subjectBox.area > 0 else { return nil }
        return analysis.subjectBox
    }

    // MARK: Image

    /// A transparent RGBA image the size of the mask: highlights and shadows in their colours.
    static func overlayImage(_ mask: Mask) -> CGImage? {
        guard mask.width > 0, mask.height > 0, mask.cells.count == mask.width * mask.height, !mask.isClear else { return nil }
        var bytes = [UInt8](repeating: 0, count: mask.cells.count * 4)
        for index in 0..<mask.cells.count {
            let colour: (UInt8, UInt8, UInt8)
            switch mask.cells[index] {
            case Mask.highlight: colour = highlightColour
            case Mask.shadow: colour = shadowColour
            default: continue
            }
            bytes[index * 4] = colour.0
            bytes[index * 4 + 1] = colour.1
            bytes[index * 4 + 2] = colour.2
            bytes[index * 4 + 3] = 255
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: mask.width, height: mask.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: mask.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Size of the downsampled copy: the long edge at most `maxLongEdge`, never upscaled.
    static func workingSize(width: Int, height: Int, maxLongEdge: Int = workingLongEdge) -> (width: Int, height: Int)? {
        guard width > 0, height > 0, maxLongEdge > 0 else { return nil }
        let scale = min(1, Double(maxLongEdge) / Double(max(width, height)))
        return (max(1, Int((Double(width) * scale).rounded())), max(1, Int((Double(height) * scale).rounded())))
    }

    /// Mask, overlay and badge for a decoded image, measured on a small sRGB copy. Synchronous and
    /// slow-ish (a few milliseconds): call it off the main thread.
    static func analyse(_ image: CGImage, subjectBox: NormRect?, maxLongEdge: Int = workingLongEdge,
                        thresholds: Thresholds = .standard) -> Result? {
        guard let size = workingSize(width: image.width, height: image.height, maxLongEdge: maxLongEdge) else { return nil }
        let bytesPerRow = size.width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * size.height)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let base = buffer.baseAddress,
                  let context = CGContext(data: base, width: size.width, height: size.height, bitsPerComponent: 8,
                                          bytesPerRow: bytesPerRow, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
            return true
        }
        guard drawn else { return nil }
        let found = pixels.withUnsafeBytes {
            mask(rgba: $0, width: size.width, height: size.height, bytesPerRow: bytesPerRow, thresholds: thresholds)
        }
        let subjectClipped = subjectBox.map { showsSubjectBadge(overlap(found, box: $0)) } ?? false
        return Result(mask: found, overlay: overlayImage(found), subjectClipped: subjectClipped)
    }
}
