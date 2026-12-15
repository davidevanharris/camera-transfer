import Foundation
import CoreImage
import CoreGraphics
import simd

// Rendering: a pure function of (recipe, original image) -> Core Image recipe of the result.
// Nothing here touches files or Photos; the same function serves the preview (a proxy of the
// original), the 100% view (the full original, only the visible region is computed) and export.
//
// Order (as in raw editors):
//   lens corrections -> retouching -> global adjustments -> masked adjustments -> layers
//   -> turns/flips, perspective, straighten, crop -> vignette and grain.
// Masks, retouching and layers use coordinates of the original, so they stay put when the crop
// changes; vignette and grain are applied to the cropped frame.

struct PhotoEditRenderOptions {
    enum Quality: Sendable { case interactive, final }

    var quality: Quality = .final
    /// Pixel size of the full-resolution original (oriented). Spatial settings (radii, grain) are
    /// defined at this size and scaled to the image actually rendered.
    var fullSize: CGSize
    /// Turns, perspective, straightening and crop.
    var includeGeometry = true
    /// Only the crop (the crop tool shows the whole frame).
    var includeCrop = true
    /// Vignette and grain.
    var includeFinishing = true
    /// Grey masks found by Vision (and the sky estimate), any size; stretched over the original.
    var aiMasks: [PhotoEditAIMaskKind: CIImage] = [:]
    /// Images of image layers, by file name.
    var layerImages: [String: CIImage] = [:]

    init(quality: Quality = .final, fullSize: CGSize) {
        self.quality = quality
        self.fullSize = fullSize
    }

    var lutDimension: Int { quality == .interactive ? PhotoEditLUT.interactiveDimension : PhotoEditLUT.finalDimension }
}

enum PhotoEditRenderer {
    /// The edited photo. `source` is the oriented original (or a smaller proxy of it).
    static func render(_ document: PhotoEditDocument, source: CIImage, options: PhotoEditRenderOptions) -> CIImage {
        let image = renderUntilGeometry(document, source: source, options: options)
        return finish(image, document: document, options: options)
    }

    /// Everything before geometry, in the original's coordinates (for masks overlays and pickers).
    static func renderUntilGeometry(_ document: PhotoEditDocument, source: CIImage, options: PhotoEditRenderOptions) -> CIImage {
        var image = atOrigin(source)
        let extent = image.extent
        let scale = pixelScale(extent.size, options: options)
        let global = document.groups[0]

        if global.isEnabled {
            image = applyOptics(image, group: global, scale: scale)
        }
        image = PhotoEditRetouchRenderer.apply(document.retouch, to: image, scale: scale, options: options)

        if global.isEnabled && !global.isIdentity {
            let adjusted = applyGroup(image, group: global, scale: scale, options: options)
            image = global.opacity < 0.999 ? dissolve(image, adjusted, amount: global.opacity) : adjusted
        }
        // Masks that read colours (luminance and colour ranges) read the photo after the global
        // adjustments and before any local one.
        let reference = image
        for group in document.groups.dropFirst() where group.isEnabled && !group.isIdentity {
            guard let mask = group.mask,
                  let maskImage = PhotoEditMaskRenderer.render(mask, size: extent.size, reference: reference, options: options) else { continue }
            let adjusted = applyGroup(image, group: group, scale: scale, options: options)
            image = blend(adjusted, over: image, mask: scaled(maskImage, by: group.opacity))
        }
        image = PhotoEditLayerRenderer.apply(document.layers, over: image, scale: scale, options: options)
        return image.cropped(to: extent)
    }

    /// Geometry and finishing of an image from `renderUntilGeometry`.
    static func finish(_ input: CIImage, document: PhotoEditDocument, options: PhotoEditRenderOptions) -> CIImage {
        var image = input
        let scale = pixelScale(image.extent.size, options: options)
        if options.includeGeometry {
            image = applyGeometry(image, geometry: document.geometry, includeCrop: options.includeCrop)
        }
        let global = document.groups[0]
        if options.includeFinishing && global.isEnabled {
            image = applyFinishing(image, group: global, scale: scale)
        }
        return image
    }

    /// The mask of a local group, tinted red and put through the same geometry as the photo, for
    /// showing where the group applies. Nil for the global group or a mask with nothing in it.
    static func maskOverlay(_ document: PhotoEditDocument, groupIndex: Int, source: CIImage, options: PhotoEditRenderOptions) -> CIImage? {
        guard groupIndex > 0, groupIndex < document.groups.count, let mask = document.groups[groupIndex].mask else { return nil }
        var globalOnly = document
        globalOnly.groups = [document.groups[0]]
        globalOnly.layers = []
        let reference = renderUntilGeometry(globalOnly, source: source, options: options)
        guard let m = PhotoEditMaskRenderer.render(mask, size: reference.extent.size, reference: reference, options: options) else { return nil }
        let tinted = m.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0.55, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 1, y: 0.2, z: 0.2, w: 0)
        ]).cropped(to: reference.extent)
        var o = options
        o.includeFinishing = false
        return finish(tinted, document: document, options: o)
    }

    // MARK: Helpers

    static func atOrigin(_ image: CIImage) -> CIImage {
        let e = image.extent
        guard e.origin != .zero, e.origin.x.isFinite, e.origin.y.isFinite else { return image }
        return image.transformed(by: CGAffineTransform(translationX: -e.origin.x, y: -e.origin.y))
    }

    /// Rendered pixels per full-resolution pixel.
    static func pixelScale(_ size: CGSize, options: PhotoEditRenderOptions) -> Double {
        let full = max(Double(options.fullSize.width), Double(options.fullSize.height))
        guard full > 0 else { return 1 }
        return max(Double(size.width), Double(size.height)) / full
    }

    /// a * (1 - amount) + b * amount.
    static func dissolve(_ a: CIImage, _ b: CIImage, amount: Double) -> CIImage {
        return a.applyingFilter("CIDissolveTransition", parameters: [
            "inputTargetImage": b,
            "inputTime": min(max(amount, 0), 1)
        ]).cropped(to: a.extent)
    }

    /// a + b, for opaque images (exact, also with negative values in the extended working space).
    static func add(_ a: CIImage, _ b: CIImage) -> CIImage {
        let average = dissolve(a, b, amount: 0.5)
        return multiply(average, by: 2)
    }

    /// Every colour channel times `factor`, plus `bias` (alpha untouched).
    static func multiply(_ image: CIImage, by factor: Double, bias: Double = 0) -> CIImage {
        image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: CGFloat(factor), y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: CGFloat(factor), z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(factor), w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: CGFloat(bias), y: CGFloat(bias), z: CGFloat(bias), w: 0)
        ])
    }

    /// Per-channel gains (white balance in linear light).
    static func gains(_ image: CIImage, _ g: SIMD3<Double>) -> CIImage {
        image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: CGFloat(g.x), y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: CGFloat(g.y), z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(g.z), w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])
    }

    static func scaled(_ mask: CIImage, by opacity: Double) -> CIImage {
        opacity >= 0.999 ? mask : multiply(mask, by: max(0, opacity))
    }

    /// 1 - mask.
    static func invert(_ mask: CIImage) -> CIImage {
        multiply(mask, by: -1, bias: 1)
    }

    /// `top` where the mask is white, `bottom` where it is black.
    static func blend(_ top: CIImage, over bottom: CIImage, mask: CIImage) -> CIImage {
        top.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: bottom,
            kCIInputMaskImageKey: mask
        ]).cropped(to: bottom.extent)
    }

    static func blur(_ image: CIImage, radius: Double) -> CIImage {
        guard radius > 0.05 else { return image }
        return image.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: image.extent)
    }

    static func ciPoint(_ p: PhotoEditPoint, in extent: CGRect) -> CIVector {
        CIVector(x: extent.minX + CGFloat(p.x) * extent.width, y: extent.minY + CGFloat(1 - p.y) * extent.height)
    }

    // MARK: Lens corrections

    static func applyOptics(_ input: CIImage, group: PhotoEditAdjustmentGroup, scale: Double) -> CIImage {
        var image = input
        let extent = image.extent
        let distortion = group[.distortion] / 100
        if abs(distortion) > 0.001 {
            let centre = CIVector(x: extent.midX, y: extent.midY)
            let radius = (extent.width * extent.width + extent.height * extent.height).squareRoot() / 2
            // Barrel (positive) is corrected by pinching the centre; pincushion by bulging it.
            image = image.clampedToExtent()
                .applyingFilter("CIBumpDistortion", parameters: [
                    kCIInputCenterKey: centre,
                    kCIInputRadiusKey: radius,
                    kCIInputScaleKey: -distortion * 0.25
                ])
                .cropped(to: extent)
        }
        let ca = group[.chromaticAberration] / 100
        if abs(ca) > 0.001 {
            // Lateral chromatic aberration: red and blue are scaled slightly about the centre, in
            // opposite directions, then recombined channel by channel.
            let k = ca * 0.004
            func scaledAboutCentre(_ img: CIImage, _ s: Double) -> CIImage {
                let t = CGAffineTransform(translationX: -extent.midX, y: -extent.midY)
                    .concatenating(CGAffineTransform(scaleX: s, y: s))
                    .concatenating(CGAffineTransform(translationX: extent.midX, y: extent.midY))
                return img.clampedToExtent().transformed(by: t).cropped(to: extent)
            }
            func channel(_ img: CIImage, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CIImage {
                img.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
                ])
            }
            let red = channel(scaledAboutCentre(image, 1 + k), 1, 0, 0)
            let green = channel(image, 0, 1, 0)
            let blue = channel(scaledAboutCentre(image, 1 - k), 0, 0, 1)
            image = red.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: green])
                .applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: blue])
                .cropped(to: extent)
        }
        return image
    }

    // MARK: Adjustment group

    static func applyGroup(_ input: CIImage, group: PhotoEditAdjustmentGroup, scale: Double, options: PhotoEditRenderOptions) -> CIImage {
        var image = input
        let extent = image.extent
        let fullLongEdge = max(Double(options.fullSize.width), Double(options.fullSize.height), 1)

        // White balance (linear gains).
        let temperature = group[.temperature], tint = group[.tint]
        if temperature != 0 || tint != 0 {
            image = gains(image, PhotoEditWhiteBalance.gains(temperature: temperature, tint: tint))
        }
        // Exposure.
        let ev = group[.exposure]
        if ev != 0 {
            image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: ev])
        }
        // Noise reduction.
        let nrLuma = group[.noiseLuminance] / 100
        if nrLuma > 0 {
            image = image.applyingFilter("CINoiseReduction", parameters: [
                "inputNoiseLevel": 0.005 + nrLuma * 0.06,
                "inputSharpness": 0.4 * (1 - nrLuma * 0.7)
            ]).cropped(to: extent)
        }
        let nrColor = group[.noiseColor] / 100
        if nrColor > 0 {
            // Colour from a blurred copy, brightness from the photo itself.
            let radius = max((2 + nrColor * 14) * scale * fullLongEdge / 4000, 1 + 3 * nrColor)
            let blurred = blur(image, radius: radius)
            image = image.applyingFilter("CILuminosityBlendMode", parameters: [kCIInputBackgroundImageKey: blurred]).cropped(to: extent)
        }
        // Dehaze.
        let dehaze = group[.dehaze] / 100
        if abs(dehaze) > 0.001 {
            image = applyDehaze(image, amount: dehaze, scale: scale, fullLongEdge: fullLongEdge)
        }
        // Spatial tone: recovering highlights, lifting shadows, brilliance.
        let h = group[.highlights] / 100, s = group[.shadows] / 100, br = group[.brilliance] / 100
        let highlightAmount = min(max(1 + min(h, 0) * 0.9 - max(br, 0) * 0.3, 0), 1)
        let shadowAmount = min(max(max(s, 0) * 0.9 + br * 0.45, -1), 1)
        if highlightAmount < 0.999 || abs(shadowAmount) > 0.001 {
            image = image.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputHighlightAmount": highlightAmount,
                "inputShadowAmount": shadowAmount
            ]).cropped(to: extent)
        }
        // Local contrast: clarity (mid-size detail) and texture (fine detail).
        let clarity = group[.clarity] / 100
        if abs(clarity) > 0.001 {
            image = localContrast(image, amount: clarity * 0.7, radius: 0.008 * fullLongEdge * scale)
        }
        let texture = group[.texture] / 100
        if abs(texture) > 0.001 {
            image = localContrast(image, amount: texture * 0.9, radius: max(0.0012 * fullLongEdge * scale, 0.6))
        }
        // Colour (one lookup table for tone sliders, curves, HSL, grading, B&W and levels).
        if let cube = PhotoEditLUT.colorCube(for: group, dimension: options.lutDimension) {
            image = PhotoEditLUT.apply(cube, dimension: options.lutDimension, to: image).cropped(to: extent)
        }
        // Sharpening last.
        let sharpen = group[.sharpenAmount] / 100
        if sharpen > 0.001 {
            image = applySharpening(image, amount: sharpen, radius: group[.sharpenRadius], masking: group[.sharpenMasking] / 100, scale: scale)
        }
        return image.cropped(to: extent)
    }

    static func localContrast(_ image: CIImage, amount: Double, radius: Double) -> CIImage {
        let extent = image.extent
        if amount > 0 {
            return image.clampedToExtent()
                .applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: max(radius, 0.5), kCIInputIntensityKey: amount])
                .cropped(to: extent)
        }
        // Negative: towards a blurred copy.
        return dissolve(image, blur(image, radius: max(radius, 0.5)), amount: min(-amount, 1))
    }

    static func applySharpening(_ image: CIImage, amount: Double, radius: Double, masking: Double, scale: Double) -> CIImage {
        let extent = image.extent
        let sharpened = image.clampedToExtent()
            .applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: max(radius * scale, 0.3), kCIInputIntensityKey: amount])
            .cropped(to: extent)
        guard masking > 0.001 else { return sharpened }
        // Edge mask: strong edges sharpened, flat areas left; higher masking keeps only stronger edges.
        let edges = image.applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 4.0])
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.0])
            .cropped(to: extent)
        let soft = blur(edges, radius: max(1.5 * scale, 0.5))
        let gain = 1 + masking * 8
        let mask = multiply(soft, by: gain, bias: -masking * 0.4)
        return blend(sharpened, over: image, mask: mask)
    }

    static func applyDehaze(_ image: CIImage, amount: Double, scale: Double, fullLongEdge: Double) -> CIImage {
        let extent = image.extent
        if amount < 0 {
            // Adds a uniform veil.
            let k = -amount * 0.45
            return multiply(image, by: 1 - k, bias: k * 0.75)
        }
        // A haze map from the dark channel (the darkest colour channel, eroded and blurred): hazy
        // areas have no dark channel. Where it is high, a veil of atmospheric light is removed.
        let dark = image.applyingFilter("CIMinimumComponent")
            .clampedToExtent()
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: max(0.004 * fullLongEdge * scale, 1)])
            .cropped(to: extent)
        let hazeMap = blur(dark, radius: max(0.01 * fullLongEdge * scale, 1))
        let k = amount * 0.55
        let atmosphere = 0.9
        let dehazed = multiply(image, by: 1 / (1 - k), bias: -k * atmosphere / (1 - k))
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1 + amount * 0.25])
            .cropped(to: extent)
        return blend(dehazed, over: image, mask: hazeMap)
    }

    // MARK: Geometry

    static func applyGeometry(_ input: CIImage, geometry: PhotoEditGeometry, includeCrop: Bool) -> CIImage {
        guard !geometry.isIdentity || !includeCrop else { return input }
        let size = input.extent.size
        var image = input.transformed(by: PhotoEditGeometryMath.orientTransform(size: size, geometry: geometry))
        let frame = PhotoEditGeometryMath.turnedSize(size, quarterTurns: geometry.quarterTurns)
        let frameRect = CGRect(origin: .zero, size: frame)
        image = atOrigin(image).cropped(to: frameRect)
        if geometry.perspectiveVertical != 0 || geometry.perspectiveHorizontal != 0 {
            let q = PhotoEditGeometryMath.perspectiveQuad(frame: frame, geometry: geometry)
            image = image.applyingFilter("CIPerspectiveTransform", parameters: [
                "inputTopLeft": CIVector(cgPoint: q[0]),
                "inputTopRight": CIVector(cgPoint: q[1]),
                "inputBottomRight": CIVector(cgPoint: q[2]),
                "inputBottomLeft": CIVector(cgPoint: q[3])
            ])
        }
        if abs(geometry.straighten) > 1e-6 {
            image = image.clampedToExtent()
                .transformed(by: PhotoEditGeometryMath.straightenTransform(frame: frame, degrees: geometry.straighten))
        }
        image = image.cropped(to: frameRect)
        if includeCrop && !geometry.crop.isFull {
            let crop = PhotoEditGeometryMath.cropRect(frame: frame, crop: geometry.crop).integral.intersection(frameRect)
            image = image.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
        }
        return image
    }

    // MARK: Vignette and grain

    static func applyFinishing(_ input: CIImage, group: PhotoEditAdjustmentGroup, scale: Double) -> CIImage {
        var image = input
        let extent = image.extent
        let vignette = group[.vignetteAmount] / 100
        if abs(vignette) > 0.001 {
            let midpoint = group[.vignetteMidpoint] / 100
            let feather = group[.vignetteFeather] / 100
            let halfDiagonal = (extent.width * extent.width + extent.height * extent.height).squareRoot() / 2
            image = image.applyingFilter("CIVignetteEffect", parameters: [
                kCIInputCenterKey: CIVector(x: extent.midX, y: extent.midY),
                kCIInputRadiusKey: halfDiagonal * CGFloat(0.35 + 0.6 * midpoint),
                kCIInputIntensityKey: -vignette,
                "inputFalloff": 0.15 + 0.85 * feather
            ]).cropped(to: extent)
        }
        let grain = group[.grainAmount] / 100
        if grain > 0.001 {
            let size = 1 + group[.grainSize] / 100 * 3
            let pixel = max(size * scale, 0.5)
            // A fixed random pattern (the same grain on every render and export), alpha set to 1.
            let noiseRect = CGRect(x: 0, y: 0, width: ceil(extent.width / pixel) + 2, height: ceil(extent.height / pixel) + 2)
            let random = (CIFilter(name: "CIRandomGenerator")?.outputImage ?? CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)))
                .cropped(to: noiseRect)
                .settingAlphaOne(in: noiseRect)
            let mono = random
                .transformed(by: CGAffineTransform(scaleX: pixel, y: pixel))
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: CGFloat(grain * 0.5), y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: CGFloat(grain * 0.5), y: 0, z: 0, w: 0),
                    "inputBVector": CIVector(x: CGFloat(grain * 0.5), y: 0, z: 0, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputBiasVector": CIVector(x: CGFloat(0.5 - grain * 0.25), y: CGFloat(0.5 - grain * 0.25), z: CGFloat(0.5 - grain * 0.25), w: 1)
                ])
                .cropped(to: extent)
            image = mono.applyingFilter("CIOverlayBlendMode", parameters: [kCIInputBackgroundImageKey: image]).cropped(to: extent)
        }
        return image
    }
}
