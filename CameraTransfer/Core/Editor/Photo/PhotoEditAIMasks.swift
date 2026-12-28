import Foundation
import CoreImage
import CoreGraphics
import Vision

// On-device AI masks. Subject and People come from Vision on this device; Sky is not a Vision
// feature, so it is the app's own estimate (bright blue or grey areas near the top that are not
// the subject) and is labelled as one. Masks are found on the editing proxy (about 2,500 pixels on
// the long side) and stretched to the full photo, so their edges are softer at full resolution.

enum PhotoEditAIMaskFinder {
    enum Outcome: Sendable {
        case found(CIImage)
        case nothingFound
        case unavailable(String)
    }

    /// One grey image from a Vision mask buffer (red copied to all channels, opaque).
    static func greyMask(_ buffer: CVPixelBuffer) -> CIImage {
        CIImage(cvPixelBuffer: buffer).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 1, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 1, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])
    }

    /// Every instance of Vision's instance map (0 = background, 1...n = an instance, one byte each) as one grey
    /// mask (white where any instance is), stretched to `size`. No GPU work: only Core Image steps that are
    /// drawn later by whichever context renders the mask.
    static func instancesMask(_ labels: CVPixelBuffer, size: CGSize) -> CIImage {
        let map = CIImage(cvPixelBuffer: labels)
        let extent = map.extent
        // Any label above 0 (at least 1/255) becomes 1: x255 then clamped.
        let mask = map.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 255, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 255, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 255, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ]).applyingFilter("CIColorClamp").cropped(to: extent)
        guard extent.width > 0, extent.height > 0 else { return mask }
        return mask.transformed(by: CGAffineTransform(scaleX: size.width / extent.width, y: size.height / extent.height))
    }

    /// Everything Vision finds in front: people, animals, objects (all instances together).
    static func subject(in image: CGImage) -> Outcome {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.performBackgroundSafe([request])
            guard let observation = request.results?.first, !observation.allInstances.isEmpty else { return .nothingFound }
            // Vision scales the mask up with the GPU, which iOS refuses to an app that is not on screen (a mask
            // asked for just before leaving): there the low-resolution instance map is stretched here instead,
            // drawn later by the CPU context the editor uses in the background.
            if BackgroundCompute.cpuOnly {
                return .found(instancesMask(observation.instanceMask, size: CGSize(width: image.width, height: image.height)))
            }
            let buffer = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)
            return .found(greyMask(buffer))
        } catch {
            return .unavailable(PlainError.line("Couldn't find a subject in this photo. Draw the mask by hand with the brush.", detail: error.localizedDescription))
        }
    }

    /// People (Vision person segmentation, accurate quality).
    static func people(in image: CGImage) -> Outcome {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.performBackgroundSafe([request])
            guard let buffer = request.results?.first?.pixelBuffer else { return .nothingFound }
            let mask = greyMask(buffer)
            return .found(mask)
        } catch {
            return .unavailable(PlainError.line("Couldn't find people in this photo. Draw the mask by hand with the brush.", detail: error.localizedDescription))
        }
    }

    /// Whether Vision's scene classification mentions sky (a hint shown with the sky estimate).
    static func classifiesSky(_ image: CGImage) -> Bool? {
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.performBackgroundSafe([request])
        } catch {
            return nil
        }
        guard let results = request.results else { return nil }
        return results.contains { $0.identifier.lowercased().contains("sky") && $0.confidence > 0.1 }
    }

    /// The colour part of the sky estimate: bright, and blue or nearly grey (0...1, pure, for tests).
    static func skyColorWeight(_ c: SIMD3<Float>) -> Float {
        let luma = PhotoEditColorMath.luma(c)
        let chroma = max(c.x, max(c.y, c.z)) - min(c.x, min(c.y, c.z))
        let brightness = PhotoEditColorMath.smoothstep((luma - 0.3) / 0.25)
        let hue = PhotoEditColorMath.rgbToHSL(c).h
        // Blue to cyan skies, or overcast (low chroma). Greens, reds and yellows are not sky.
        let blueish: Float = (hue >= 170 && hue <= 260) ? 1 : 0
        let greyish = 1 - PhotoEditColorMath.smoothstep((chroma - 0.08) / 0.12)
        let warmPenalty: Float = c.z >= c.x - 0.02 ? 1 : 0.3
        let colourWeight: Float = max(blueish, greyish)
        return brightness * colourWeight * warmPenalty
    }

    /// The sky estimate over `image` (the proxy, before adjustments): colour weight x a fall-off
    /// from the top (full in the upper 35%, none below 75%) x not the subject.
    static func sky(in image: CIImage, subject: CIImage?) -> CIImage {
        let extent = image.extent
        let cube = PhotoEditLUT.cached(key: "sky-v1", dimension: 33) {
            PhotoEditLUT.cubeData(dimension: 33) { SIMD3(repeating: skyColorWeight($0)) }
        }
        let colour = PhotoEditLUT.apply(cube, dimension: 33, to: image).cropped(to: extent)
        let fromTop = CIFilter(name: "CISmoothLinearGradient", parameters: [
            "inputPoint0": CIVector(x: extent.midX, y: extent.minY + extent.height * 0.65),
            "inputPoint1": CIVector(x: extent.midX, y: extent.minY + extent.height * 0.25),
            "inputColor0": CIColor(red: 1, green: 1, blue: 1),
            "inputColor1": CIColor(red: 0, green: 0, blue: 0)
        ])?.outputImage?.cropped(to: extent) ?? CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: extent)
        var mask = colour.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: fromTop])
        if let subject {
            let s = PhotoEditRenderer.atOrigin(subject)
            let scaled = s.transformed(by: CGAffineTransform(scaleX: extent.width / max(s.extent.width, 1), y: extent.height / max(s.extent.height, 1)))
                .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
            mask = PhotoEditRenderer.invert(scaled).applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: mask])
        }
        return PhotoEditRenderer.blur(mask.cropped(to: extent), radius: max(extent.width, extent.height) / 400)
    }
}
