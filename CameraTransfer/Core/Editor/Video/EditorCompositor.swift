import Foundation
import AVFoundation
import CoreImage

// Video editor: the custom video compositor. AVFoundation hands it the source frames of each composition
// track at a time; it draws the frame with `EditorFrameRenderer` from the instruction for that stretch of
// time. Used by AVPlayer (preview), AVAssetReader (export) and AVAssetImageGenerator (frame grabs), so all
// three show the same picture.
//
// Two classes because the pixel formats are fixed per class: `EditorCompositor` works in 8-bit SDR
// (AVFoundation converts HDR sources to SDR before they arrive); `EditorHDRCompositor` receives 10-bit
// sources and renders half-float frames tagged HLG.

final class EditorCompositionInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid

    let segment: EditorRenderSegment
    /// The tracks this segment reads.
    let sources: [(slot: EditorTrackSlot, trackID: CMPersistentTrackID)]
    let renderer: EditorFrameRenderer

    init(segment: EditorRenderSegment, trackIDs: [EditorTrackSlot: CMPersistentTrackID], renderer: EditorFrameRenderer) {
        self.segment = segment
        self.timeRange = segment.range.cmTimeRange
        self.renderer = renderer
        let needed = segment.requiredSlots.compactMap { slot in trackIDs[slot].map { (slot: slot, trackID: $0) } }
        self.sources = needed
        self.requiredSourceTrackIDs = needed.isEmpty ? nil : needed.map { NSNumber(value: $0.trackID) }
        super.init()
    }
}

class EditorCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    class var isHDR: Bool { false }

    private let queue = DispatchQueue(label: "VideoEditor.compositor", qos: .userInitiated)
    private var cancelled = false

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        let formats: [OSType] = type(of: self).isHDR
            ? [kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_64RGBAHalf]
            : [kCVPixelFormatType_32BGRA]
        return [kCVPixelBufferPixelFormatTypeKey as String: formats]
    }

    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        let format: OSType = type(of: self).isHDR ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA
        return [kCVPixelBufferPixelFormatTypeKey as String: [format]]
    }

    var supportsWideColorSourceFrames: Bool { true }
    var supportsHDRSourceFrames: Bool { type(of: self).isHDR }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async {
            if self.cancelled {
                request.finishCancelledRequest()
                return
            }
            guard let instruction = request.videoCompositionInstruction as? EditorCompositionInstruction else {
                request.finish(with: NSError(domain: "VideoEditor", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unexpected instruction."]))
                return
            }
            guard let output = request.renderContext.newPixelBuffer() else {
                request.finish(with: NSError(domain: "VideoEditor", code: 2, userInfo: [NSLocalizedDescriptionKey: "No frame buffer."]))
                return
            }
            var sources: [EditorTrackSlot: CIImage] = [:]
            for source in instruction.sources {
                if let buffer = request.sourceFrame(byTrackID: source.trackID) {
                    sources[source.slot] = CIImage(cvPixelBuffer: buffer)
                }
            }
            let size = request.renderContext.size
            let image = instruction.renderer.compose(instruction.segment, at: EditorTime(request.compositionTime), sources: sources, size: size)
            instruction.renderer.render(image, to: output)
            request.finish(withComposedVideoFrame: output)
        }
    }

    func cancelAllPendingVideoCompositionRequests() {
        queue.sync { cancelled = true }
        queue.async { self.cancelled = false }
    }
}

final class EditorHDRCompositor: EditorCompositor, @unchecked Sendable {
    override class var isHDR: Bool { true }
}
