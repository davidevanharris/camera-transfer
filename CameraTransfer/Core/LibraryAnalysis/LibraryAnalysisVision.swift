import Foundation
import Vision
import CoreGraphics

// What the pixels of a small copy say. Apple does not publish the model behind its wallpaper suggestions; the
// closest public thing is Vision's image aesthetics request (VNCalculateImageAestheticsScoresRequest, iOS 18 and
// later: an overall score from -1 to 1 and an "is utility" flag for documents, receipts and screenshots). On
// iOS 17 the bundled NIMA aesthetic model (1 to 10) stands in; it has no utility flag. Both are scaled to 0...1.
// Slide backgrounds use Vision's attention and objectness saliency plus NegativeSpace's grid measure.
// Vision runs CPU-only while the app is in the background (`performBackgroundSafe`).

final class LAPixelAnalyzer: @unchecked Sendable {
    private let lock = NSLock()
    /// The NIMA model, loaded on first use on iOS 17 and dropped after a memory warning.
    private var nima: AssessmentModel?
    /// Width of the grey copy NegativeSpace measures.
    static let lumaWidth = 192

    func releaseMemory() {
        lock.lock()
        nima = nil
        lock.unlock()
    }

    /// Vision's score (-1...1) to 0...1.
    static func visionScore(_ overall: Float) -> Double {
        min(1, max(0, (Double(overall) + 1) / 2))
    }

    /// NIMA's mean rating (1...10) to 0...1.
    static func nimaScore(_ rating: Double) -> Double {
        min(1, max(0, (rating - 1) / 9))
    }

    func analyze(_ image: CGImage, measureSlide: Bool) -> LAPixelResult {
        autoreleasepool {
            var result = LAPixelResult()
            let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
            if #available(iOS 18.0, *) {
                let aesthetics = VNCalculateImageAestheticsScoresRequest()
                if (try? handler.performBackgroundSafe([aesthetics])) != nil, let observation = aesthetics.results?.first {
                    result.aesthetics = Self.visionScore(observation.overallScore)
                    result.isUtility = observation.isUtility
                    result.source = .vision
                }
            } else {
                lock.lock()
                if nima == nil { nima = AssessmentModel(info: .nimaAesthetic) }
                let model = nima
                lock.unlock()
                if let rating = model?.score(image) {
                    result.aesthetics = Self.nimaScore(rating)
                    result.source = .nima
                }
            }
            if measureSlide, !result.isUtility {
                let boxes = salientBoxes(handler)
                if let luma = Self.luma(image, width: Self.lumaWidth) {
                    result.slide = NegativeSpace.measure(luma, salient: boxes)
                }
            }
            return result
        }
    }

    /// Salient objects from attention and objectness saliency, top-left origin.
    private func salientBoxes(_ handler: VNImageRequestHandler) -> [NegativeSpace.Box] {
        let attention = VNGenerateAttentionBasedSaliencyImageRequest()
        let objectness = VNGenerateObjectnessBasedSaliencyImageRequest()
        guard (try? handler.performBackgroundSafe([attention, objectness])) != nil else { return [] }
        var boxes: [NegativeSpace.Box] = []
        for observation in (attention.results ?? []) + (objectness.results ?? []) {
            for object in observation.salientObjects ?? [] where object.confidence > 0.2 {
                let box = object.boundingBox
                boxes.append(NegativeSpace.Box(x: Double(box.minX), y: Double(1 - box.maxY),
                                               width: Double(box.width), height: Double(box.height)))
            }
        }
        return boxes
    }

    /// A grey copy `width` pixels wide, values 0...1.
    static func luma(_ image: CGImage, width: Int) -> NegativeSpace.Luma? {
        guard image.width > 0, image.height > 0 else { return nil }
        let w = max(16, min(width, image.width))
        let h = max(8, Int((Double(image.height) * Double(w) / Double(image.width)).rounded()))
        var bytes = [UInt8](repeating: 0, count: w * h)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        return NegativeSpace.Luma(width: w, height: h, pixels: bytes.map { Float($0) / 255 })
    }
}
