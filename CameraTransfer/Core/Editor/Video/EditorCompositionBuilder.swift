import Foundation
import AVFoundation
import CoreImage

// Video editor: turns a render plan into AVMutableComposition + AVVideoComposition (custom compositor) +
// AVAudioMix. Deterministic: the same plan and media always give the same composition. Missing media does
// not stop the build: its clip shows black and the warning names it.

struct EditorBuiltComposition: @unchecked Sendable {
    let composition: AVComposition
    let videoComposition: AVVideoComposition
    let audioMix: AVAudioMix
    let renderer: EditorFrameRenderer
    let trackIDs: [EditorTrackSlot: CMPersistentTrackID]
    let duration: EditorTime
    let renderSize: CGSize
    /// "Beach.mov is no longer available." — one line per problem.
    let warnings: [String]

    func playerItem() -> AVPlayerItem {
        let item = AVPlayerItem(asset: composition)
        item.videoComposition = videoComposition
        item.audioMix = audioMix
        item.audioTimePitchAlgorithm = .spectral
        return item
    }

    func imageGenerator(maximumSize: CGSize) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: composition)
        generator.videoComposition = videoComposition
        generator.maximumSize = maximumSize
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return generator
    }
}

enum EditorCompositionBuilder {
    /// Preview frames are drawn at most this size on their longer side (export uses the project size).
    static let previewLongSide: CGFloat = 1280

    static func previewSize(for size: CGSize) -> CGSize {
        let longest = max(size.width, size.height)
        guard longest > previewLongSide else { return evenSize(size) }
        let scale = previewLongSide / longest
        return evenSize(CGSize(width: size.width * scale, height: size.height * scale))
    }

    /// The long edge photos are decoded at. Every photo is held decoded for the whole composition, so
    /// the preview decodes at the preview's own size (a 40-photo slideshow held ~0.7 GB at 1.25×);
    /// export keeps 1.6× headroom for zoom and crop, up to 4096.
    static func stillPixelSize(renderSize size: CGSize, preview: Bool) -> CGFloat {
        min(4096, max(size.width, size.height) * (preview ? 1.0 : 1.6))
    }

    static func evenSize(_ size: CGSize) -> CGSize {
        CGSize(width: max(16, (size.width / 2).rounded() * 2), height: max(16, (size.height / 2).rounded() * 2))
    }

    static func build(_ plan: EditorRenderPlan, provider: EditorAssetProviding, preview: Bool,
                      renderSize: CGSize? = nil) async throws -> EditorBuiltComposition {
        guard plan.duration.ticks > 0 else { throw EditorBuildError.empty }
        let size = evenSize(renderSize ?? (preview ? previewSize(for: plan.renderSize) : plan.renderSize))
        let composition = AVMutableComposition()
        var warnings: [String] = []
        var trackIDs: [EditorTrackSlot: CMPersistentTrackID] = [:]
        var tracks: [EditorTrackSlot: AVMutableCompositionTrack] = [:]
        for slot in plan.videoSlots {
            guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            tracks[slot] = track
            trackIDs[slot] = track.trackID
        }
        for slot in plan.audioSlots {
            guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            tracks[slot] = track
            trackIDs[slot] = track.trackID
        }

        var assets: [String: AVAsset] = [:]
        var failed: Set<String> = []
        func asset(_ placement: EditorPlacement) async -> AVAsset? {
            let key = placement.media.cacheKey + (placement.reversed ? "#reversed" : "")
            if let cached = assets[key] { return cached }
            if failed.contains(key) { return nil }
            do {
                let loaded: AVAsset
                if placement.slot == .base {
                    loaded = AVURLAsset(url: try await EditorBaseMedia.prepare())
                } else {
                    loaded = try await provider.asset(for: placement.media, reversed: placement.reversed, preview: preview)
                }
                assets[key] = loaded
                return loaded
            } catch {
                failed.insert(key)
                warnings.append("\(placement.media.displayName.isEmpty ? "A clip" : placement.media.displayName): \(error.localizedDescription)")
                return nil
            }
        }

        // Video, in time order per track (each insert lands after the track's current end).
        let videoOrder = plan.videoPlacements.sorted { ($0.slot.description, $0.timelineRange.start) < ($1.slot.description, $1.timelineRange.start) }
        for placement in videoOrder {
            guard let track = tracks[placement.slot], let source = await asset(placement) else { continue }
            guard let sourceTrack = try? await source.loadTracks(withMediaType: .video).first else {
                warnings.append("\(placement.media.displayName): no picture found.")
                continue
            }
            if placement.slot == .base {
                let one = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1))
                try track.insertTimeRange(one, of: sourceTrack, at: .zero)
                track.scaleTimeRange(CMTimeRange(start: .zero, duration: one.duration), toDuration: plan.duration.cmTime)
                continue
            }
            try await insert(placement, from: sourceTrack, asset: source, into: track, warnings: &warnings)
        }
        let audioOrder = plan.audioPlacements.sorted {
            ($0.placement.slot.description, $0.placement.timelineRange.start) < ($1.placement.slot.description, $1.placement.timelineRange.start)
        }
        var inserted: [EditorAudioPlacement] = []
        for item in audioOrder {
            let placement = item.placement
            guard let track = tracks[placement.slot], let source = await asset(placement) else { continue }
            guard let sourceTrack = try? await source.loadTracks(withMediaType: .audio).first else { continue }
            if try await insert(placement, from: sourceTrack, asset: source, into: track, warnings: &warnings) {
                inserted.append(item)
            }
        }
        // Tracks that got nothing (missing media) are removed, so no instruction waits for them.
        for (slot, track) in tracks where track.segments.isEmpty {
            composition.removeTrack(track)
            tracks[slot] = nil
            trackIDs[slot] = nil
            inserted.removeAll { $0.placement.slot == slot }
        }
        // Rounding in speed changes can leave a track a few ticks longer than the project.
        if composition.duration > plan.duration.cmTime {
            composition.removeTimeRange(CMTimeRange(start: plan.duration.cmTime, end: composition.duration))
        }

        // Stills: one at a time, each written to a file at the output's size and released before the next;
        // the renderer decodes them again only for the frames that show them.
        let renderer = EditorFrameRenderer(dynamicRange: plan.dynamicRange)
        let stillSize = stillPixelSize(renderSize: size, preview: preview)
        for ref in plan.stills {
            do {
                renderer.setStill(file: try await EditorStillFiles.file(for: ref, maxPixelSize: stillSize, provider: provider), for: ref)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                warnings.append("\(ref.displayName.isEmpty ? "A photo" : ref.displayName): \(error.localizedDescription)")
            }
        }

        let videoComposition = AVMutableVideoComposition()
        videoComposition.customVideoCompositorClass = plan.dynamicRange == .hdr ? EditorHDRCompositor.self : EditorCompositor.self
        videoComposition.renderSize = size
        videoComposition.frameDuration = plan.frameRate.cmFrameDuration
        videoComposition.instructions = plan.segments.map { EditorCompositionInstruction(segment: $0, trackIDs: trackIDs, renderer: renderer) }
        if plan.dynamicRange == .hdr {
            videoComposition.colorPrimaries = AVVideoColorPrimaries_ITU_R_2020
            videoComposition.colorTransferFunction = AVVideoTransferFunction_ITU_R_2100_HLG
            videoComposition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_2020
        } else {
            videoComposition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
            videoComposition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
            videoComposition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        }

        let mix = AVMutableAudioMix()
        var parameters: [EditorTrackSlot: AVMutableAudioMixInputParameters] = [:]
        for item in inserted {
            guard let track = tracks[item.placement.slot] else { continue }
            let input = parameters[item.placement.slot] ?? AVMutableAudioMixInputParameters(track: track)
            input.audioTimePitchAlgorithm = .spectral
            let ramps = item.envelope.ramps
            if ramps.isEmpty {
                let gain = Float(min(1, max(0, item.envelope.points.first?.gain ?? 1)))
                input.setVolume(gain, at: item.placement.timelineRange.start.cmTime)
            }
            for ramp in ramps {
                input.setVolumeRamp(fromStartVolume: Float(min(1, max(0, ramp.from))), toEndVolume: Float(min(1, max(0, ramp.to))),
                                    timeRange: ramp.range.cmTimeRange)
            }
            parameters[item.placement.slot] = input
        }
        mix.inputParameters = Array(parameters.values)

        return EditorBuiltComposition(composition: composition.copy() as? AVComposition ?? composition, videoComposition: videoComposition,
                                      audioMix: mix, renderer: renderer, trackIDs: trackIDs, duration: plan.duration,
                                      renderSize: size, warnings: warnings)
    }

    /// Inserts one placement (speed change by scaling). Returns false when nothing could be inserted.
    @discardableResult
    private static func insert(_ placement: EditorPlacement, from sourceTrack: AVAssetTrack, asset: AVAsset,
                               into track: AVMutableCompositionTrack, warnings: inout [String]) async throws -> Bool {
        var source = placement.sourceRange
        if placement.reversed {
            let length = EditorTime((try? await asset.load(.duration)) ?? .zero)
            source = EditorReversed.reversedRange(source, mediaDuration: length)
        }
        guard source.duration.ticks > 0 else { return false }
        let available = EditorTime((try? await sourceTrack.load(.timeRange))?.end ?? source.end.cmTime)
        let start = Swift.max(.zero, source.start)
        let end = Swift.min(source.end, available)
        guard end > start else {
            warnings.append("\(placement.media.displayName): the chosen part is past the end of the video.")
            return false
        }
        let ratio = Double(placement.timelineRange.duration.ticks) / Double(source.duration.ticks)
        let headShift = (start - source.start).scaled(by: ratio)
        let target = (end - start).scaled(by: ratio)
        let trackEnd = EditorTime(track.timeRange.end)
        let at = Swift.max(placement.timelineRange.start + headShift, track.segments.isEmpty ? .zero : trackEnd)
        do {
            try track.insertTimeRange(CMTimeRange(start: start.cmTime, end: end.cmTime), of: sourceTrack, at: at.cmTime)
        } catch {
            warnings.append("\(placement.media.displayName): \(error.localizedDescription)")
            return false
        }
        if abs(ratio - 1) > 1e-6 {
            track.scaleTimeRange(CMTimeRange(start: at.cmTime, duration: (end - start).cmTime), toDuration: target.cmTime)
        }
        return true
    }
}

enum EditorBuildError: LocalizedError {
    case empty

    var errorDescription: String? {
        switch self {
        case .empty: return "The project is empty. Add a video or a photo first."
        }
    }
}
