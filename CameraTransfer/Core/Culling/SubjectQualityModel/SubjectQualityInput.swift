import Foundation
import CoreGraphics
import CoreVideo

/// The model's input for one subject, prepared exactly as the training code prepares it
/// (scripts/eval_quality.py `prepare_real`, animalmodel/degrade.py `crop_square`, `extract_crop`,
/// `box_ellipse_mask`):
///
/// - Crop: a square centred on the subject box, side = 1.3 × the box's longer side (box + 30 % context), at
///   least 8 pixels; it may extend past the photo, and pixels outside the photo are grey 128.
/// - Resize: the square is resampled to 224 × 224 (pixel centres map continuously, as in the training
///   generator's grid sampling).
/// - RGB: 8-bit sRGB, red, green, blue. The model normalises inside Core ML (ImageNet mean and standard
///   deviation on 0...255), so the image input is plain pixels.
/// - Mask: one float channel in 0...1. A real subject mask (Vision's foreground instance) when there is one,
///   zero outside the photo; otherwise the soft ellipse inscribed in the subject box, clipped to the photo:
///   `clamp((1.15 - d) / 0.3, 0, 1)` with `d` the normalised elliptical distance of each pixel centre.
struct SubjectQualityInput: Sendable {
    static let side = 224
    /// Context around the box (crop side = margin × longer box side).
    static let margin = 1.3
    static let minimumCropSide = 8.0
    /// Grey for pixels outside the photo (training: 0.5).
    static let padValue: UInt8 = 128
    /// Normalisation the model applies inside Core ML (training: animalmodel/quality_model.py MEAN, STD).
    static let mean: [Float] = [0.485, 0.456, 0.406]
    static let std: [Float] = [0.229, 0.224, 0.225]

    /// `side` × `side` × 3 bytes, rows top first, R G B per pixel.
    let rgb: [UInt8]
    /// `side` × `side` floats in 0...1, rows top first.
    let mask: [Float]
    /// The crop window in photo pixels (top-left origin): x, y, side.
    let cropX: Double
    let cropY: Double
    let cropSide: Double

    /// The square crop window for a box in pixels (x0, y0, x1, y1), as `crop_square`.
    static func cropWindow(x0: Double, y0: Double, x1: Double, y1: Double) -> (x: Double, y: Double, side: Double) {
        let side = max(max(x1 - x0, y1 - y0) * margin, minimumCropSide)
        let cx = (x0 + x1) / 2
        let cy = (y0 + y1) / 2
        return (cx - side / 2, cy - side / 2, side)
    }

    /// Prepares the input for the subject at `box` (normalised, top-left origin, like `FrameAnalysis.subjectBox`)
    /// of `image`. Pass `mask` only when it is a real subject outline (Vision's foreground instance mask); for
    /// boxes from a pose, saliency or nothing, pass nil and the ellipse is used, as in training.
    /// Nil for an empty image or a box with no area.
    static func prepare(image: CGImage, box: NormRect, mask: SubjectMask? = nil) -> SubjectQualityInput? {
        let width = Double(image.width)
        let height = Double(image.height)
        guard width >= 1, height >= 1, box.width > 0, box.height > 0 else { return nil }
        // The visible box: what a detector returns (training clips to the frame the same way).
        let bx0 = max(0, box.x) * width
        let by0 = max(0, box.y) * height
        let bx1 = min(1, box.x + box.width) * width
        let by1 = min(1, box.y + box.height) * height
        guard bx1 > bx0, by1 > by0 else { return nil }
        let window = cropWindow(x0: bx0, y0: by0, x1: bx1, y1: by1)
        guard let rgb = renderCrop(image, x: window.x, y: window.y, side: window.side) else { return nil }
        let scale = Double(side) / window.side
        let channel: [Float]
        if let mask {
            channel = maskChannel(mask, imageWidth: width, imageHeight: height, cropX: window.x, cropY: window.y, scale: scale)
        } else {
            channel = ellipse(x0: (bx0 - window.x) * scale, y0: (by0 - window.y) * scale,
                              x1: (bx1 - window.x) * scale, y1: (by1 - window.y) * scale)
        }
        return SubjectQualityInput(rgb: rgb, mask: channel, cropX: window.x, cropY: window.y, cropSide: window.side)
    }

    /// The square window resampled to `side` × `side` sRGB bytes, grey outside the photo.
    static func renderCrop(_ image: CGImage, x: Double, y: Double, side: Double) -> [UInt8]? {
        let n = Self.side
        guard side > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var rgba = [UInt8](repeating: padValue, count: n * n * 4)
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8,
                                          bytesPerRow: n * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .high
            let scale = Double(n) / side
            // Core Graphics has its origin at the bottom left; the window's top edge is y in photo pixels.
            let rect = CGRect(x: -x * scale, y: Double(n) - (Double(image.height) - y) * scale,
                              width: Double(image.width) * scale, height: Double(image.height) * scale)
            context.draw(image, in: rect)
            return true
        }
        guard drawn else { return nil }
        var rgb = [UInt8](repeating: 0, count: n * n * 3)
        for index in 0..<(n * n) {
            rgb[index * 3] = rgba[index * 4]
            rgb[index * 3 + 1] = rgba[index * 4 + 1]
            rgb[index * 3 + 2] = rgba[index * 4 + 2]
        }
        return rgb
    }

    /// The soft ellipse inscribed in a box given in crop pixels, as `box_ellipse_mask`.
    static func ellipse(x0: Double, y0: Double, x1: Double, y1: Double) -> [Float] {
        let n = Self.side
        let cx = (x0 + x1) / 2
        let cy = (y0 + y1) / 2
        let ax = max(1, (x1 - x0) / 2)
        let ay = max(1, (y1 - y0) / 2)
        var values = [Float](repeating: 0, count: n * n)
        for row in 0..<n {
            let dy = (Double(row) + 0.5 - cy) / ay
            for column in 0..<n {
                let dx = (Double(column) + 0.5 - cx) / ax
                let d = dx * dx + dy * dy
                values[row * n + column] = Float(min(1, max(0, (1.15 - d) / 0.3)))
            }
        }
        return values
    }

    /// A real subject mask resampled into the crop: the mean of 2 × 2 samples per pixel (a small area filter,
    /// as training's area resize), zero outside the photo.
    static func maskChannel(_ mask: SubjectMask, imageWidth: Double, imageHeight: Double, cropX: Double, cropY: Double,
                            scale: Double) -> [Float] {
        let n = Self.side
        var values = [Float](repeating: 0, count: n * n)
        let offsets = [0.25, 0.75]
        for row in 0..<n {
            for column in 0..<n {
                var sum: Float = 0
                for oy in offsets {
                    let py = cropY + (Double(row) + oy) / scale
                    guard py >= 0, py < imageHeight else { continue }
                    for ox in offsets {
                        let px = cropX + (Double(column) + ox) / scale
                        guard px >= 0, px < imageWidth else { continue }
                        sum += min(1, max(0, mask.value(atX: px / imageWidth, y: py / imageHeight)))
                    }
                }
                values[row * n + column] = sum / 4
            }
        }
        return values
    }

    /// The tensor the network itself sees after the model's built-in normalisation: 4 × 224 × 224, channels
    /// first (normalised R, G, B, then the mask). For tests against the training code; the Core ML model takes
    /// `rgb` and `mask` directly.
    var normalisedTensor: [Float] {
        let n = Self.side
        var tensor = [Float](repeating: 0, count: 4 * n * n)
        for index in 0..<(n * n) {
            for channel in 0..<3 {
                let value = Float(rgb[index * 3 + channel]) / 255
                tensor[channel * n * n + index] = (value - Self.mean[channel]) / Self.std[channel]
            }
            tensor[3 * n * n + index] = mask[index]
        }
        return tensor
    }

    /// The RGB bytes as a 32BGRA pixel buffer for Core ML's image input.
    func pixelBuffer() -> CVPixelBuffer? {
        let n = Self.side
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferCGImageCompatibilityKey: true,
                                           kCVPixelBufferCGBitmapContextCompatibilityKey: true]
        guard CVPixelBufferCreate(kCFAllocatorDefault, n, n, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer)
                == kCVReturnSuccess, let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        for row in 0..<n {
            for column in 0..<n {
                let source = (row * n + column) * 3
                let target = row * bytesPerRow + column * 4
                pixels[target] = rgb[source + 2]
                pixels[target + 1] = rgb[source + 1]
                pixels[target + 2] = rgb[source]
                pixels[target + 3] = 255
            }
        }
        return buffer
    }
}
