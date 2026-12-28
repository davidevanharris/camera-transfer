import Foundation
import AVFoundation
import CoreGraphics

/// How moments meet.
enum StoryTransition: String, CaseIterable, Identifiable, Codable, Sendable {
    case crossfade
    case cut

    var id: String { rawValue }
    var label: String { self == .crossfade ? "Short crossfades" : "Straight cuts" }
}

/// One moment's place on the edit's timeline.
struct StoryTimelineEntry: Hashable, Sendable, Identifiable {
    var itemID: Int
    var start: Double
    var duration: Double
    /// Overlap with the previous moment (crossfade), 0 for a cut.
    var overlapBefore: Double

    var id: Int { itemID }
    var end: Double { start + duration }
}

/// Pure layout maths (unit-tested).
enum StoryTimeline {
    static let crossfade = 0.4
    static let audioFade = 0.12

    /// Start of each moment. Crossfades overlap neighbours by up to `crossfade` (never more than a third
    /// of either moment).
    static func layout(_ durations: [Double], transition: StoryTransition) -> [(start: Double, overlapBefore: Double)] {
        var result: [(start: Double, overlapBefore: Double)] = []
        var cursor = 0.0
        for (index, duration) in durations.enumerated() {
            var overlap = 0.0
            if transition == .crossfade, index > 0 {
                overlap = min(crossfade, durations[index - 1] / 3, duration / 3)
            }
            let start = max(0, cursor - overlap)
            result.append((start: start, overlapBefore: overlap))
            cursor = start + duration
        }
        return result
    }

    static func total(_ durations: [Double], transition: StoryTransition) -> Double {
        let laid = layout(durations, transition: transition)
        guard let last = laid.last, let duration = durations.last else { return 0 }
        return last.start + duration
    }

    /// Output size: the orientation most moments have, the largest such source, at most 4K (3840×2160),
    /// even numbers. Mixed orientations are letterboxed into it, never cropped.
    static func renderSize(_ displaySizes: [CGSize], maxLong: CGFloat = 3840, maxShort: CGFloat = 2160) -> CGSize {
        // A damaged file's transform can make a size infinite: the scale below would then be 0 and the size NaN.
        let sizes = displaySizes.filter { $0.width > 0 && $0.height > 0 && $0.width.isFinite && $0.height.isFinite }
        guard !sizes.isEmpty else { return CGSize(width: 1920, height: 1080) }
        let portrait = sizes.filter { $0.height > $0.width }.count
        let wantPortrait = portrait * 2 > sizes.count
        let matching = sizes.filter { ($0.height > $0.width) == wantPortrait }
        let base = (matching.isEmpty ? sizes : matching).max { $0.width * $0.height < $1.width * $1.height }!
        var long = max(base.width, base.height), short = min(base.width, base.height)
        let scale = min(1, maxLong / long, maxShort / short)
        // At least 2 x 2: a render size of 0 stops the video composition.
        long = max(2, (long * scale / 2).rounded(.down) * 2)
        short = max(2, (short * scale / 2).rounded(.down) * 2)
        return wantPortrait ? CGSize(width: short, height: long) : CGSize(width: long, height: short)
    }

    /// The track's picture, upright (preferred transform), scaled to fit inside `render` and centred.
    static func fitTransform(natural: CGSize, preferred: CGAffineTransform, render: CGSize) -> CGAffineTransform {
        let rect = CGRect(origin: .zero, size: natural).applying(preferred)
        guard rect.width > 0, rect.height > 0 else { return preferred }
        let scale = min(render.width / rect.width, render.height / rect.height)
        let x = (render.width - rect.width * scale) / 2
        let y = (render.height - rect.height * scale) / 2
        return preferred
            .concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: x, y: y))
    }

    static func displaySize(natural: CGSize, preferred: CGAffineTransform) -> CGSize {
        let rect = CGRect(origin: .zero, size: natural).applying(preferred)
        return CGSize(width: abs(rect.width), height: abs(rect.height))
    }
}

enum StoryComposeError: LocalizedError {
    case nothingToPlay
    case videoUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .nothingToPlay: return "There is nothing to play yet."
        case .videoUnavailable(let name): return "\(name) could not be read on this device."
        }
    }
}

/// A playable edit: the composition plus how to draw and mix it.
struct StoryComposition: @unchecked Sendable {
    var composition: AVMutableComposition
    var videoComposition: AVMutableVideoComposition
    var audioMix: AVMutableAudioMix
    var renderSize: CGSize
    var entries: [StoryTimelineEntry]
    var duration: Double

    func playerItem() -> AVPlayerItem {
        let item = AVPlayerItem(asset: composition)
        item.videoComposition = videoComposition
        item.audioMix = audioMix
        return item
    }
}

/// Builds the edit from the original videos without copying them (instant preview).
enum StoryComposer {
    /// `resolution`: the output's short edge (2160, 1080, 720); nil keeps the sources' size (at most 4K).
    static func build(_ items: [StoryItem], assets: [String: AVAsset], names: [String: String] = [:],
                      transition: StoryTransition, resolution: Int? = nil) async throws -> StoryComposition {
        guard !items.isEmpty else { throw StoryComposeError.nothingToPlay }
        struct Source {
            var item: StoryItem
            var video: AVAssetTrack
            var audio: AVAssetTrack?
            var natural: CGSize
            var preferred: CGAffineTransform
            var range: CMTimeRange
            var fps: Float
        }
        var sources: [Source] = []
        for item in items {
            guard let asset = assets[item.videoID],
                  let video = try await asset.loadTracks(withMediaType: .video).first else {
                throw StoryComposeError.videoUnavailable(names[item.videoID] ?? "A video")
            }
            let (natural, preferred, fps) = try await video.load(.naturalSize, .preferredTransform, .nominalFrameRate)
            let audio = try await asset.loadTracks(withMediaType: .audio).first
            let assetDuration = try await asset.load(.duration).seconds
            let end = min(item.range.end, assetDuration.isFinite ? assetDuration : item.range.end)
            let start = min(max(0, item.range.start), max(0, end - 0.1))
            guard end - start >= 0.1 else { continue }
            let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                    end: CMTime(seconds: end, preferredTimescale: 600))
            sources.append(Source(item: item, video: video, audio: audio, natural: natural, preferred: preferred, range: range, fps: fps))
        }
        guard !sources.isEmpty else { throw StoryComposeError.nothingToPlay }

        let composition = AVMutableComposition()
        let videoTracks = (0..<2).compactMap { _ in composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) }
        let audioTracks = (0..<2).compactMap { _ in composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) }
        guard videoTracks.count == 2, audioTracks.count == 2 else { throw StoryComposeError.nothingToPlay }

        let durations = sources.map { $0.range.duration.seconds }
        let layout = StoryTimeline.layout(durations, transition: transition)
        let short = CGFloat(min(2160, resolution ?? 2160))
        let renderSize = StoryTimeline.renderSize(sources.map { StoryTimeline.displaySize(natural: $0.natural, preferred: $0.preferred) },
                                                  maxLong: (short * 16 / 9).rounded(), maxShort: short)
        var entries: [StoryTimelineEntry] = []
        let mixA = AVMutableAudioMixInputParameters(track: audioTracks[0])
        let mixB = AVMutableAudioMixInputParameters(track: audioTracks[1])
        let mixes = [mixA, mixB]
        func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }

        for (index, source) in sources.enumerated() {
            let lane = index % 2
            let at = time(layout[index].start)
            try videoTracks[lane].insertTimeRange(source.range, of: source.video, at: at)
            if let audio = source.audio {
                try? audioTracks[lane].insertTimeRange(source.range, of: audio, at: at)
                // Short fades at every cut (longer across a crossfade) so cuts never click.
                let duration = durations[index]
                let fadeIn = max(StoryTimeline.audioFade, layout[index].overlapBefore)
                let fadeOut = index + 1 < layout.count ? max(StoryTimeline.audioFade, layout[index + 1].overlapBefore) : StoryTimeline.audioFade
                let start = layout[index].start
                mixes[lane].setVolumeRamp(fromStartVolume: 0, toEndVolume: 1,
                                          timeRange: CMTimeRange(start: time(start), duration: time(min(fadeIn, duration / 2))))
                mixes[lane].setVolumeRamp(fromStartVolume: 1, toEndVolume: 0,
                                          timeRange: CMTimeRange(start: time(start + duration - min(fadeOut, duration / 2)),
                                                                 duration: time(min(fadeOut, duration / 2))))
            }
            entries.append(StoryTimelineEntry(itemID: source.item.candidateID, start: layout[index].start,
                                              duration: durations[index], overlapBefore: layout[index].overlapBefore))
        }

        // Drawing: each moment alone, then both during a crossfade (the outgoing one fades out on top).
        var instructions: [AVMutableVideoCompositionInstruction] = []
        func layer(_ index: Int) -> AVMutableVideoCompositionLayerInstruction {
            let instruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTracks[index % 2])
            instruction.setTransform(StoryTimeline.fitTransform(natural: sources[index].natural, preferred: sources[index].preferred,
                                                                render: renderSize), at: .zero)
            return instruction
        }
        let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        for index in sources.indices {
            let soloStart = layout[index].start + layout[index].overlapBefore
            let nextOverlap = index + 1 < layout.count ? layout[index + 1].overlapBefore : 0
            let soloEnd = layout[index].start + durations[index] - nextOverlap
            if soloEnd > soloStart {
                let solo = AVMutableVideoCompositionInstruction()
                solo.timeRange = CMTimeRange(start: time(soloStart), end: time(soloEnd))
                solo.layerInstructions = [layer(index)]
                solo.backgroundColor = black
                instructions.append(solo)
            }
            if nextOverlap > 0 {
                let blend = AVMutableVideoCompositionInstruction()
                let range = CMTimeRange(start: time(soloEnd), end: time(soloEnd + nextOverlap))
                blend.timeRange = range
                let outgoing = layer(index)
                outgoing.setOpacityRamp(fromStartOpacity: 1, toEndOpacity: 0, timeRange: range)
                blend.layerInstructions = [outgoing, layer(index + 1)]
                blend.backgroundColor = black
                instructions.append(blend)
            }
        }
        // Make the ranges exactly contiguous (CMTime rounding) and end at the composition's end.
        for index in instructions.indices.dropFirst() {
            let previous = instructions[index - 1].timeRange
            let current = instructions[index].timeRange
            instructions[index].timeRange = CMTimeRange(start: previous.end, end: CMTimeMaximum(previous.end, current.end))
        }
        let total = composition.duration
        if let last = instructions.last, CMTimeCompare(last.timeRange.end, total) != 0 {
            last.timeRange = CMTimeRange(start: last.timeRange.start, end: total)
        }

        let videoComposition = AVMutableVideoComposition()
        videoComposition.instructions = instructions
        videoComposition.renderSize = renderSize
        let fps = max(24, min(60, Int(saturating: Double(sources.map(\.fps).max() ?? 30).rounded())))
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
        // Tracks left empty (one moment only, or no sound anywhere) are removed.
        for track in videoTracks + audioTracks where track.segments.isEmpty {
            composition.removeTrack(track)
        }
        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = zip(audioTracks, mixes).filter { !$0.0.segments.isEmpty }.map { $0.1 }
        return StoryComposition(composition: composition, videoComposition: videoComposition, audioMix: audioMix,
                                renderSize: renderSize, entries: entries, duration: total.seconds)
    }
}
