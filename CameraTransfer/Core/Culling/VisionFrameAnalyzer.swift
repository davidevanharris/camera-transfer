import Foundation
import Vision
import CoreGraphics
import CoreVideo

/// Analyses one decoded working image. Injected so tests can use fakes.
protocol FrameAnalyzing: Sendable {
    func analyze(_ image: CullLoadedImage, config: CullConfig) throws -> FrameAnalysis
}

/// The real analyser: Vision for subject, faces, aesthetics and feature print; `FocusMeasure` for focus.
/// Every Vision request is optional: when one fails (e.g. in the Simulator) the analysis falls back.
struct VisionFrameAnalyzer: FrameAnalyzing {
    var detectFaces = true

    func analyze(_ loaded: CullLoadedImage, config: CullConfig) throws -> FrameAnalysis {
        try autoreleasepool {
            try analyzeImage(loaded, config: config)
        }
    }

    private func analyzeImage(_ loaded: CullLoadedImage, config: CullConfig) throws -> FrameAnalysis {
        let image = loaded.image
        guard image.width >= 16, image.height >= 16 else { throw CullImageError.unreadable("image") }
        var analysis = FrameAnalysis()
        analysis.workingLongEdge = max(image.width, image.height)
        analysis.lowConfidence = loaded.lowConfidence

        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])

        // Feature print (grouping, near-duplicates).
        let printRequest = VNGenerateImageFeaturePrintRequest()
        if (try? handler.perform([printRequest])) != nil, let observation = printRequest.results?.first {
            analysis.featurePrint = VisionFrameAnalyzer.quantizedPrint(observation)
        }

        // Subject: foreground instance mask, else objectness saliency, else centre.
        var mask: SubjectMask?
        let maskRequest = VNGenerateForegroundInstanceMaskRequest()
        if (try? handler.perform([maskRequest])) != nil, let observation = maskRequest.results?.first {
            mask = VisionFrameAnalyzer.largestInstanceMask(observation)
        }
        if let found = mask, let box = found.boundingBox, found.areaFraction >= 0.0005 {
            analysis.subjectMethod = .foregroundMask
            analysis.subjectBox = box
            analysis.subjectArea = found.areaFraction
        } else {
            mask = nil
            let saliency = VNGenerateObjectnessBasedSaliencyImageRequest()
            if (try? handler.perform([saliency])) != nil,
               let objects = saliency.results?.first?.salientObjects,
               let largest = objects.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }),
               largest.boundingBox.width * largest.boundingBox.height > 0.0005 {
                let b = largest.boundingBox  // Vision: normalised, origin bottom-left
                let box = NormRect(x: Double(b.minX), y: Double(1 - b.maxY), width: Double(b.width), height: Double(b.height))
                analysis.subjectMethod = .saliency
                analysis.subjectBox = box
                analysis.subjectArea = box.area
                mask = SubjectMask.box(box)
            }
        }
        if mask == nil {
            analysis.subjectMethod = .centre
            analysis.subjectBox = .centre
            analysis.subjectArea = 0
            mask = SubjectMask.centreWeighted()
        }
        analysis.subjectTouchesEdge = analysis.subjectMethod != .centre && analysis.subjectBox.touchesEdge()
        let subjectMask = mask ?? SubjectMask.centreWeighted()

        // Focus inside the subject at working resolution.
        let region = analysis.subjectBox.padded(by: 0.08)
        if let crop = LumaRenderer.render(image, region: region, maxLongEdge: config.workingSize) {
            let weights = subjectMask.weights(width: crop.width, height: crop.height, region: region)
            let measures = FocusMeasure.measure(crop, weights: weights)
            analysis.subjectSharpness = measures.sharpness
            analysis.motionAnisotropy = measures.anisotropy
            analysis.noiseSigma = measures.noiseSigma
            analysis.clippedHighlights = measures.clippedHighlights
            analysis.clippedShadows = measures.clippedShadows
        }

        // Whole frame, and subject vs background at the same (lower) resolution.
        let full = NormRect(x: 0, y: 0, width: 1, height: 1)
        if let frame = LumaRenderer.render(image, region: full, maxLongEdge: config.frameMeasureSize) {
            let whole = FocusMeasure.measure(frame)
            analysis.frameSharpness = whole.sharpness
            analysis.meanLuma = whole.mean
            if analysis.subjectMethod != .centre {
                let inside = FocusMeasure.measure(frame, weights: subjectMask.weights(width: frame.width, height: frame.height))
                let outside = FocusMeasure.measure(frame, weights: subjectMask.weights(width: frame.width, height: frame.height, inverted: true))
                analysis.subjectAtFrameScale = inside.sharpness
                analysis.backgroundSharpness = outside.sharpness
            }
        }

        // Faces (people shots): capture quality of the best face.
        if detectFaces {
            let faces = VNDetectFaceRectanglesRequest()
            if (try? handler.perform([faces])) != nil, let found = faces.results, !found.isEmpty {
                analysis.faceCount = found.count
                let quality = VNDetectFaceCaptureQualityRequest()
                quality.inputFaceObservations = found
                if (try? handler.perform([quality])) != nil, let rated = quality.results {
                    let values = rated.compactMap { $0.faceCaptureQuality }.map(Double.init)
                    analysis.faceQuality = values.max()
                }
            }
        }

        // Overall aesthetics (iOS 18+).
        if #available(iOS 18.0, *) {
            let aesthetics = VNCalculateImageAestheticsScoresRequest()
            if (try? handler.perform([aesthetics])) != nil, let observation = aesthetics.results?.first {
                analysis.aesthetics = Double(observation.overallScore)
                analysis.isUtility = observation.isUtility
            }
        }
        return analysis
    }

    static func quantizedPrint(_ observation: VNFeaturePrintObservation) -> Data? {
        let count = observation.elementCount
        guard count > 0 else { return nil }
        var values = [Float](repeating: 0, count: count)
        let data = observation.data
        switch observation.elementType {
        case .float:
            guard data.count >= count * MemoryLayout<Float>.size else { return nil }
            data.withUnsafeBytes { raw in
                for index in 0..<count {
                    values[index] = raw.load(fromByteOffset: index * MemoryLayout<Float>.size, as: Float.self)
                }
            }
        case .double:
            guard data.count >= count * MemoryLayout<Double>.size else { return nil }
            data.withUnsafeBytes { raw in
                for index in 0..<count {
                    values[index] = Float(raw.load(fromByteOffset: index * MemoryLayout<Double>.size, as: Double.self))
                }
            }
        default:
            return nil
        }
        return FeaturePrintMath.quantize(values)
    }

    /// The largest foreground instance as a low-resolution mask in image coordinates.
    static func largestInstanceMask(_ observation: VNInstanceMaskObservation) -> SubjectMask? {
        let instances = observation.allInstances
        guard !instances.isEmpty else { return nil }
        let buffer = observation.instanceMask
        guard let labels = PixelBufferReader.labels(buffer) else { return nil }
        var counts: [Int: Int] = [:]
        for label in labels.values where label > 0 {
            counts[label, default: 0] += 1
        }
        guard let best = counts.filter({ instances.contains($0.key) }).max(by: { $0.value < $1.value })?.key
                ?? counts.max(by: { $0.value < $1.value })?.key else { return nil }
        let values = labels.values.map { $0 == best ? Float(1) : Float(0) }
        return SubjectMask(width: labels.width, height: labels.height, values: values)
    }
}

/// Reads instance labels from a Vision mask buffer (8-bit labels, or float).
enum PixelBufferReader {
    struct Labels {
        let width: Int
        let height: Int
        let values: [Int]
    }

    static func labels(_ buffer: CVPixelBuffer) -> Labels? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        guard width > 0, height > 0, let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let format = CVPixelBufferGetPixelFormatType(buffer)
        var values = [Int](repeating: 0, count: width * height)
        switch format {
        case kCVPixelFormatType_OneComponent8:
            for y in 0..<height {
                let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
                for x in 0..<width { values[y * width + x] = Int(row[x]) }
            }
        case kCVPixelFormatType_OneComponent32Float:
            for y in 0..<height {
                let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float.self)
                for x in 0..<width { values[y * width + x] = Int(row[x].rounded()) }
            }
        case kCVPixelFormatType_OneComponent16Half:
            return nil
        default:
            return nil
        }
        return Labels(width: width, height: height, values: values)
    }
}

/// Renders a region of an image to 8-bit grey and converts it to `LumaImage`.
enum LumaRenderer {
    static func render(_ image: CGImage, region: NormRect, maxLongEdge: Int) -> LumaImage? {
        let cropRect = CGRect(x: (region.x * Double(image.width)).rounded(.down),
                              y: (region.y * Double(image.height)).rounded(.down),
                              width: (region.width * Double(image.width)).rounded(.down),
                              height: (region.height * Double(image.height)).rounded(.down))
        guard cropRect.width >= 8, cropRect.height >= 8, let cropped = image.cropping(to: cropRect) else { return nil }
        let longEdge = max(cropped.width, cropped.height)
        let scale = longEdge > maxLongEdge ? Double(maxLongEdge) / Double(longEdge) : 1
        let width = max(8, Int((Double(cropped.width) * scale).rounded()))
        let height = max(8, Int((Double(cropped.height) * scale).rounded()))
        var bytes = [UInt8](repeating: 0, count: width * height)
        let drawn: Bool = bytes.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress,
                                          width: width,
                                          height: height,
                                          bitsPerComponent: 8,
                                          bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        let scaleFactor: Float = 1.0 / 255.0
        return LumaImage(width: width, height: height, pixels: bytes.map { Float($0) * scaleFactor })
    }
}
