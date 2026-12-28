import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision
import simd

// EXPERIMENTAL (off by default, Settings > Culling tuning): the "everyone smiling" group composite.
// Frames are aligned with Vision image registration; a composite is refused unless the frames differ by
// a small, almost pure translation and every face matches (`GroupComposite.plan`). Each chosen face
// region is blended from its source frame onto the base frame with a feathered mask at full
// resolution, and the result is saved as a NEW photo ("<name> Composite of N frames.jpg", caption
// "Composite of N frames"). Originals are never changed, and the composite gets no rating or Favorite.

/// Pure helpers (unit-tested).
enum GroupCompositeMath {
    /// The long edge every frame is decoded at for Save: the camera's size up to about 24 MP.
    /// Up to six frames are held at once; at 45-61 MP that was 1-1.5 GB and the app was killed.
    static let saveEdgeCap = 6048

    static func saveDecodeEdge(pixelEdge: Int) -> Int {
        min(pixelEdge > 0 ? pixelEdge : saveEdgeCap, saveEdgeCap)
    }

    /// Vision's translation (pixels, image coordinates with the origin bottom-left, as Core Image) from
    /// a frame to the base, as a normalised offset with the origin top-left (the convention of face boxes).
    static func normalizedOffset(tx: Double, ty: Double, width: Double, height: Double) -> (dx: Double, dy: Double) {
        guard width > 0, height > 0 else { return (0, 0) }
        return (tx / width, -ty / height)
    }

    /// The Core Image translation (origin bottom-left) for a normalised top-left offset at a given size.
    static func translation(dx: Double, dy: Double, width: Double, height: Double) -> CGAffineTransform {
        CGAffineTransform(translationX: dx * width, y: -dy * height)
    }

    /// A homography (row-major 3×3) that is nearly a pure translation: the linear part within
    /// `tolerance` of identity and almost no perspective over an image of `width` × `height`.
    static func isNearTranslation(_ m: [Double], width: Double, height: Double, tolerance: Double = 0.01) -> Bool {
        guard m.count == 9, abs(m[8]) > 1e-9 else { return false }
        let n = m.map { $0 / m[8] }
        let linear = abs(n[0] - 1) <= tolerance && abs(n[4] - 1) <= tolerance && abs(n[1]) <= tolerance && abs(n[3]) <= tolerance
        let perspective = abs(n[6]) * width + abs(n[7]) * height <= tolerance
        return linear && perspective
    }

    struct MaskGeometry: Equatable {
        /// Blend region in Core Image pixel coordinates (origin bottom-left).
        var outer: CGRect
        /// Fully opaque core.
        var inner: CGRect
        /// Gaussian radius that softens the core's edge into the band between `inner` and `outer`.
        var blurRadius: Double
    }

    /// The feathered mask for a blend region (normalised, top-left): fully the replacement face inside,
    /// fading to the base frame over 20% of the region's smaller side (as `GroupComposite.maskAlpha`).
    static func maskGeometry(region: NormRect, width: Double, height: Double) -> MaskGeometry {
        let outer = CGRect(x: region.x * width, y: (1 - region.y - region.height) * height,
                           width: region.width * width, height: region.height * height)
        let feather = 0.2 * min(outer.width, outer.height)
        let inner = outer.insetBy(dx: feather / 2, dy: feather / 2)
        return MaskGeometry(outer: outer, inner: inner.isNull ? .zero : inner, blurRadius: feather / 4)
    }

    /// Caption written into the new file.
    static func caption(frames: Int) -> String {
        "Composite of \(frames) frames"
    }

    /// The four sign readings of a translation; `GroupCompositeAligner` keeps the one that matches the
    /// images best (the registration's sign convention is checked on the pixels, not assumed).
    static func candidates(tx: Double, ty: Double) -> [(Double, Double)] {
        var result: [(Double, Double)] = []
        for (x, y) in [(tx, ty), (tx, -ty), (-tx, ty), (-tx, -ty)] where !result.contains(where: { $0.0 == x && $0.1 == y }) {
            result.append((x, y))
        }
        return result
    }
}

enum GroupCompositeError: LocalizedError {
    case alignmentFailed(String)
    case unsureAlignment
    case notTranslation
    case renderFailed
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .alignmentFailed(let reason): return "The frames could not be aligned: \(reason)"
        case .unsureAlignment: return "The alignment is not confident enough; no composite is made."
        case .notTranslation: return "The camera moved or turned between frames; no composite is made."
        case .renderFailed: return "The composite could not be rendered."
        case .refused(let reason): return reason
        }
    }
}

/// Vision image registration between two frames of the same size.
enum GroupCompositeAligner {
    struct Alignment {
        /// Normalised, top-left (see `GroupComposite.plan`).
        var dx: Double
        var dy: Double
        /// Mean absolute difference after / before alignment (lower is better).
        var residual: Double
        var identityResidual: Double
    }

    /// A Core Image context that renders on the CPU when the app is not on screen: GPU work from a background
    /// app ends it at once (a save under way when the person leaves).
    static func makeContext() -> CIContext {
        BackgroundCompute.cpuOnly ? CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: true])
                                  : CIContext(options: [.cacheIntermediates: false])
    }

    static func align(base: CGImage, other: CGImage, context: CIContext) throws -> Alignment {
        guard base.width == other.width, base.height == other.height else {
            throw GroupCompositeError.alignmentFailed("the frames have different sizes")
        }
        let handler = VNImageRequestHandler(cgImage: base, orientation: .up, options: [:])
        let translational = VNTranslationalImageRegistrationRequest(targetedCGImage: other, orientation: .up, options: [:])
        let homographic = VNHomographicImageRegistrationRequest(targetedCGImage: other, orientation: .up, options: [:])
        do {
            try handler.performBackgroundSafe([translational, homographic])
        } catch {
            throw GroupCompositeError.alignmentFailed(error.localizedDescription)
        }
        guard let shift = (translational.results as? [VNImageTranslationAlignmentObservation])?.first else {
            throw GroupCompositeError.alignmentFailed("no result")
        }
        if let warp = (homographic.results as? [VNImageHomographicAlignmentObservation])?.first {
            let m = warp.warpTransform
            // simd matrices are column-major: m[column][row].
            let rowMajor: [Double] = [Double(m[0][0]), Double(m[1][0]), Double(m[2][0]),
                                      Double(m[0][1]), Double(m[1][1]), Double(m[2][1]),
                                      Double(m[0][2]), Double(m[1][2]), Double(m[2][2])]
            if !GroupCompositeMath.isNearTranslation(rowMajor, width: Double(base.width), height: Double(base.height)) {
                throw GroupCompositeError.notTranslation
            }
        }
        let width = Double(base.width)
        let height = Double(base.height)
        let baseImage = CIImage(cgImage: base)
        let otherImage = CIImage(cgImage: other)
        let tx = Double(shift.alignmentTransform.tx)
        let ty = Double(shift.alignmentTransform.ty)
        let margin = max(abs(tx), abs(ty)) + 2
        let crop = baseImage.extent.insetBy(dx: margin, dy: margin)
        guard crop.width > 16, crop.height > 16 else { throw GroupCompositeError.unsureAlignment }
        let identity = residual(baseImage, otherImage, transform: .identity, crop: crop, context: context)
        var best: (tx: Double, ty: Double, residual: Double) = (0, 0, identity)
        for (x, y) in GroupCompositeMath.candidates(tx: tx, ty: ty) {
            let value = residual(baseImage, otherImage, transform: CGAffineTransform(translationX: x, y: y), crop: crop, context: context)
            if value < best.residual { best = (x, y, value) }
        }
        // A real shift must make the frames match better than not moving them at all.
        if (abs(tx) > 1 || abs(ty) > 1) && best.residual >= identity {
            throw GroupCompositeError.unsureAlignment
        }
        let offset = GroupCompositeMath.normalizedOffset(tx: best.tx, ty: best.ty, width: width, height: height)
        return Alignment(dx: offset.dx, dy: offset.dy, residual: best.residual, identityResidual: identity)
    }

    /// Mean absolute RGB difference of `base` and the moved `other` inside `crop` (0...1).
    static func residual(_ base: CIImage, _ other: CIImage, transform: CGAffineTransform, crop: CGRect, context: CIContext) -> Double {
        let moved = other.transformed(by: transform)
        let difference = moved.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: base])
            .cropped(to: crop)
        let average = difference.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: crop)])
        var pixel = [Float](repeating: 0, count: 4)
        context.render(average, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBAf, colorSpace: nil)
        return Double(pixel[0] + pixel[1] + pixel[2]) / 3
    }
}

/// Blends and writes the composite.
enum GroupCompositeRenderer {
    /// The base frame with each replacement's face region taken from its (aligned) source frame.
    /// `images` holds every frame of the plan at the same size; offsets are normalised (see `plan`).
    static func render(plan: GroupComposite.Plan,
                       images: [CullContentID: CGImage],
                       offsets: [CullContentID: (dx: Double, dy: Double)],
                       context: CIContext) throws -> CGImage {
        guard let baseCG = images[plan.base] else { throw GroupCompositeError.renderFailed }
        let base = CIImage(cgImage: baseCG)
        let extent = base.extent
        let width = Double(extent.width)
        let height = Double(extent.height)
        var result = base
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: extent)
        for replacement in plan.replacements {
            guard let sourceCG = images[replacement.sourceFrame], sourceCG.width == baseCG.width, sourceCG.height == baseCG.height,
                  let offset = offsets[replacement.sourceFrame] else {
                throw GroupCompositeError.renderFailed
            }
            let moved = CIImage(cgImage: sourceCG)
                .transformed(by: GroupCompositeMath.translation(dx: offset.dx, dy: offset.dy, width: width, height: height))
            let geometry = GroupCompositeMath.maskGeometry(region: replacement.region, width: width, height: height)
            guard geometry.inner.width > 0, geometry.inner.height > 0 else { continue }
            let core = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: geometry.inner)
            let mask = core.composited(over: black)
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: geometry.blurRadius])
                .cropped(to: geometry.outer)
                .composited(over: black)
                .cropped(to: extent)
            result = moved.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: result,
                                                                          kCIInputMaskImageKey: mask])
                .cropped(to: extent)
        }
        let colorSpace = baseCG.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)
        guard let output = context.createCGImage(result, from: extent, format: .RGBA8, colorSpace: colorSpace) else {
            throw GroupCompositeError.renderFailed
        }
        return output
    }

    /// JPEG data with the composite caption (TIFF ImageDescription and IPTC Caption) and the base frame's
    /// capture time, so it sorts next to the originals. No rating is written.
    static func jpeg(_ image: CGImage, frames: Int, captureDate: Date?) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw GroupCompositeError.renderFailed
        }
        let caption = GroupCompositeMath.caption(frames: frames)
        var properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.92,
            kCGImagePropertyOrientation: 1,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFImageDescription: caption,
                                            kCGImagePropertyTIFFSoftware: "Photo Super App (experimental composite)"],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCaptionAbstract: caption]
        ]
        if let captureDate {
            properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: ClockAlignment.exifString(captureDate),
                                                          kCGImagePropertyExifUserComment: caption]
        }
        properties = CreatorCreditMetadata.merged(into: properties, credit: .current)
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw GroupCompositeError.renderFailed }
        return data as Data
    }
}
