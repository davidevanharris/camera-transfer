import Foundation
import CoreGraphics

// Video editor: from a project to a render plan (pure, deterministic, unit-tested). The plan says which
// source range goes into which composition track at which time, what the compositor draws in each stretch
// of time (bottom to top), and how loud every piece of sound is over time. `EditorCompositionBuilder` turns
// the plan into AVFoundation objects without making any decisions of its own.
//
// Tracks: storyline clips alternate between two video tracks (A, B) so a transition can overlap them;
// connected video clips and sound items are packed into as few tracks as possible (interval partitioning).
// A base track of black covers the whole project so the composition always has a picture and the right
// length, even when the storyline holds only photos and titles.

enum EditorTrackSlot: Hashable, Sendable, CustomStringConvertible {
    case base
    case primaryA
    case primaryB
    case overlay(Int)
    case primaryAudioA
    case primaryAudioB
    case overlayAudio(Int)
    case audioLane(Int)

    var isVideo: Bool {
        switch self {
        case .base, .primaryA, .primaryB, .overlay: return true
        default: return false
        }
    }

    var description: String {
        switch self {
        case .base: return "base"
        case .primaryA: return "A"
        case .primaryB: return "B"
        case .overlay(let n): return "V\(n)"
        case .primaryAudioA: return "audioA"
        case .primaryAudioB: return "audioB"
        case .overlayAudio(let n): return "overlayAudio\(n)"
        case .audioLane(let n): return "lane\(n)"
        }
    }
}

/// A piece of media placed into a composition track.
struct EditorPlacement: Hashable, Sendable {
    var itemID: UUID
    var media: EditorMediaRef
    var slot: EditorTrackSlot
    var timelineRange: EditorTimeRange
    /// Source time to insert; its duration differs from the timeline duration when the speed is not 1.
    var sourceRange: EditorTimeRange
    /// Take the source from the reversed copy (source times are then counted from the end).
    var reversed = false
}

struct EditorGainPoint: Hashable, Sendable {
    var time: EditorTime
    var gain: Double
}

/// Piecewise-linear gain over timeline time.
struct EditorEnvelope: Hashable, Sendable {
    var points: [EditorGainPoint]

    func value(at time: EditorTime) -> Double {
        guard let first = points.first, let last = points.last else { return 1 }
        if time <= first.time { return first.gain }
        if time >= last.time { return last.gain }
        var low = 0, high = points.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if points[mid].time <= time { low = mid } else { high = mid }
        }
        let a = points[low], b = points[high]
        let span = Double((b.time - a.time).ticks)
        let f = span > 0 ? Double((time - a.time).ticks) / span : 1
        return a.gain + (b.gain - a.gain) * f
    }

    /// Ramps between consecutive points (what goes into the audio mix).
    var ramps: [(range: EditorTimeRange, from: Double, to: Double)] {
        guard points.count > 1 else { return [] }
        return (1..<points.count).compactMap { index in
            let a = points[index - 1], b = points[index]
            guard b.time > a.time else { return nil }
            return (EditorTimeRange(start: a.time, end: b.time), a.gain, b.gain)
        }
    }
}

struct EditorAudioPlacement: Hashable, Sendable {
    var placement: EditorPlacement
    var envelope: EditorEnvelope
}

enum EditorLayerSource: Hashable, Sendable {
    case track(EditorTrackSlot)
    case still(EditorMediaRef)
    case title(EditorTitle)
    /// Gap in the storyline: black.
    case black
}

/// One picture layer in a stretch of time.
struct EditorRenderLayer: Hashable, Sendable {
    var itemID: UUID
    var source: EditorLayerSource
    /// The clip's own start and length on the timeline (keyframes, fades and title animation use them).
    var start: EditorTime
    var duration: EditorTime
    var clip: EditorClip
    /// Connected items only.
    var compositing: EditorCompositing?
    var info: EditorMediaInfo?
}

struct EditorTransitionLayer: Hashable, Sendable {
    var outgoing: EditorRenderLayer
    var incoming: EditorRenderLayer
    var kind: EditorTransitionKind
    var range: EditorTimeRange

    func progress(at time: EditorTime) -> Double {
        guard range.duration.ticks > 0 else { return 1 }
        return min(1, max(0, Double((time - range.start).ticks) / Double(range.duration.ticks)))
    }
}

enum EditorPrimaryLayer: Hashable, Sendable {
    case none
    case single(EditorRenderLayer)
    case transition(EditorTransitionLayer)
}

struct EditorCaptionLayer: Hashable, Sendable {
    var text: String
    var range: EditorTimeRange
    var placement: EditorCaptionPlacement
}

struct EditorRenderSegment: Hashable, Sendable {
    var range: EditorTimeRange
    var primary: EditorPrimaryLayer
    /// Bottom to top.
    var overlays: [EditorRenderLayer]
    var captions: [EditorCaptionLayer]

    /// Video tracks the compositor reads in this segment.
    var requiredSlots: [EditorTrackSlot] {
        var slots: [EditorTrackSlot] = []
        func add(_ layer: EditorRenderLayer) {
            if case .track(let slot) = layer.source, !slots.contains(slot) { slots.append(slot) }
        }
        switch primary {
        case .none: break
        case .single(let layer): add(layer)
        case .transition(let t):
            add(t.outgoing)
            add(t.incoming)
        }
        overlays.forEach(add)
        return slots
    }
}

struct EditorRenderOptions: Hashable, Sendable {
    /// Draw captions into the picture.
    var captions = false
    /// Use the reversed copies for reversed clips (false while they are still being made).
    var reversedAvailable: Set<String> = []
}

struct EditorRenderPlan: Sendable {
    var duration: EditorTime
    var renderSize: CGSize
    var frameRate: EditorFrameRate
    var dynamicRange: EditorDynamicRange
    var videoPlacements: [EditorPlacement]
    var audioPlacements: [EditorAudioPlacement]
    var segments: [EditorRenderSegment]
    /// Stills to load before rendering.
    var stills: [EditorMediaRef]
    /// Reversed clips shown forwards because their reversed copy is not ready.
    var reversedPending: [UUID]

    var videoSlots: [EditorTrackSlot] { orderedUnique(videoPlacements.map(\.slot)) }
    var audioSlots: [EditorTrackSlot] { orderedUnique(audioPlacements.map(\.placement.slot)) }

    private func orderedUnique(_ slots: [EditorTrackSlot]) -> [EditorTrackSlot] {
        var seen = Set<EditorTrackSlot>()
        return slots.filter { seen.insert($0).inserted }
    }
}

enum EditorRenderPlanner {
    static func plan(_ project: EditorProject, options: EditorRenderOptions = EditorRenderOptions()) -> EditorRenderPlan {
        let layout = project.layout
        let duration = layout.duration
        let infos = project.analysis.media
        var video: [EditorPlacement] = []
        var audio: [EditorAudioPlacement] = []
        var stills: [EditorMediaRef] = []
        var reversedPending: [UUID] = []

        func info(_ ref: EditorMediaRef) -> EditorMediaInfo? { infos[ref.cacheKey] }

        func sourceFrame(_ clip: EditorClip) -> EditorTime {
            let fps = info(clip.media)?.frameRate ?? 30
            return EditorTime(seconds: 1 / max(1, fps))
        }

        func usesReversed(_ clip: EditorClip) -> Bool {
            guard clip.reversed, clip.kind == .video else { return false }
            if options.reversedAvailable.contains(clip.media.cacheKey) { return true }
            reversedPending.append(clip.id)
            return false
        }

        /// Source range to insert for a clip (freeze frames insert one frame).
        func insertRange(_ clip: EditorClip) -> EditorTimeRange {
            if clip.kind == .freezeFrame {
                let frame = sourceFrame(clip)
                var start = clip.sourceRange.start
                if let media = clip.mediaDuration, start + frame > media { start = Swift.max(.zero, media - frame) }
                return EditorTimeRange(start: start, duration: frame)
            }
            return clip.sourceRange
        }

        // Storyline.
        var primaryLayers: [EditorRenderLayer] = []
        for (index, clip) in project.clips.enumerated() {
            let range = layout.range(at: index)
            let videoSlot: EditorTrackSlot = index % 2 == 0 ? .primaryA : .primaryB
            let audioSlot: EditorTrackSlot = index % 2 == 0 ? .primaryAudioA : .primaryAudioB
            var source: EditorLayerSource
            switch clip.kind {
            case .video, .freezeFrame:
                let reversed = usesReversed(clip)
                video.append(EditorPlacement(itemID: clip.id, media: clip.media, slot: videoSlot, timelineRange: range,
                                             sourceRange: insertRange(clip), reversed: reversed))
                source = .track(videoSlot)
                if clip.kind == .video, clip.playsOwnAudio, info(clip.media)?.hasAudio ?? true {
                    let fadeIn = index > 0 ? layout.overlaps[index - 1] : .zero
                    let fadeOut = layout.overlaps[index]
                    let envelope = clipEnvelope(clip.audio, start: range.start, duration: range.duration,
                                                crossfadeIn: fadeIn, crossfadeOut: fadeOut)
                    audio.append(EditorAudioPlacement(placement: EditorPlacement(itemID: clip.id, media: clip.media, slot: audioSlot,
                                                                                 timelineRange: range, sourceRange: clip.sourceRange),
                                                      envelope: envelope))
                }
            case .photo:
                source = .still(clip.media)
                if !stills.contains(clip.media) { stills.append(clip.media) }
            case .title:
                source = .title(clip.title ?? EditorTitle())
            case .gap:
                source = .black
            }
            primaryLayers.append(EditorRenderLayer(itemID: clip.id, source: source, start: range.start, duration: range.duration,
                                                   clip: clip, compositing: nil, info: info(clip.media)))
        }

        // Connected items: interval partitioning into overlay tracks.
        var overlayTrackEnds: [EditorTime] = []
        var overlayAudioEnds: [EditorTime] = []
        var overlayLayers: [(lane: Int, order: Int, range: EditorTimeRange, layer: EditorRenderLayer)] = []
        let connectedSorted = project.connected.enumerated().map { ($0.offset, $0.element, project.range(ofConnected: $0.element, in: layout)) }
            .sorted { $0.2.start < $1.2.start }
        for (order, item, rawRange) in connectedSorted {
            guard let range = rawRange.intersection(EditorTimeRange(start: .zero, duration: duration)) else { continue }
            let clip = item.clip
            var source: EditorLayerSource
            switch clip.kind {
            case .video, .freezeFrame:
                let trackIndex = firstFree(&overlayTrackEnds, start: range.start, end: range.end)
                let slot = EditorTrackSlot.overlay(trackIndex)
                // A connected clip that starts before 0 (or after the end) is cut: insert only what shows.
                let clipped = clippedSource(clip, full: rawRange, shown: range)
                let reversed = usesReversed(clip)
                video.append(EditorPlacement(itemID: item.id, media: clip.media, slot: slot, timelineRange: range,
                                             sourceRange: clip.kind == .freezeFrame ? insertRange(clip) : clipped, reversed: reversed))
                source = .track(slot)
                if clip.kind == .video, clip.playsOwnAudio, info(clip.media)?.hasAudio ?? true {
                    let audioIndex = firstFree(&overlayAudioEnds, start: range.start, end: range.end)
                    let envelope = clipEnvelope(clip.audio, start: rawRange.start, duration: rawRange.duration, crossfadeIn: .zero, crossfadeOut: .zero)
                    audio.append(EditorAudioPlacement(placement: EditorPlacement(itemID: item.id, media: clip.media, slot: .overlayAudio(audioIndex),
                                                                                 timelineRange: range, sourceRange: clipped),
                                                      envelope: envelope))
                }
            case .photo:
                source = .still(clip.media)
                if !stills.contains(clip.media) { stills.append(clip.media) }
            case .title:
                source = .title(clip.title ?? EditorTitle())
            case .gap:
                continue
            }
            overlayLayers.append((item.lane, order, range,
                                  EditorRenderLayer(itemID: item.id, source: source, start: rawRange.start, duration: rawRange.duration,
                                                    clip: clip, compositing: item.compositing, info: info(clip.media))))
        }

        // Speech on the timeline (for ducking): storyline and connected clips that play their sound, detached
        // clip sound, and every voice-over.
        let speech = speechOnTimeline(project, layout: layout)

        // Sound items: interval partitioning into lanes.
        var laneEnds: [EditorTime] = []
        let audioSorted = project.audio.map { ($0, project.range(ofAudio: $0, in: layout)) }.sorted { $0.1.start < $1.1.start }
        for (item, rawRange) in audioSorted {
            guard let range = rawRange.intersection(EditorTimeRange(start: .zero, duration: duration)) else { continue }
            guard !item.audio.muted else { continue }
            let lane = firstFree(&laneEnds, start: range.start, end: range.end)
            var asClip = EditorClip.video(item.media, range: item.sourceRange, mediaDuration: item.mediaDuration)
            asClip.speed = item.speed
            let clipped = clippedSource(asClip, full: rawRange, shown: range)
            var envelope = clipEnvelope(item.audio, start: rawRange.start, duration: rawRange.duration, crossfadeIn: .zero, crossfadeOut: .zero)
            if item.duckUnderSpeech {
                let duck = EditorDuckingPlanner.envelope(speech: speech, over: range, settings: project.ducking)
                envelope = multiply(envelope, duck, over: range)
            }
            audio.append(EditorAudioPlacement(placement: EditorPlacement(itemID: item.id, media: item.media, slot: .audioLane(lane),
                                                                         timelineRange: range, sourceRange: clipped),
                                              envelope: envelope))
        }

        // Segments: one per stretch where the set of layers does not change.
        var cuts = Set<EditorTime>([.zero, duration])
        for index in project.clips.indices {
            let r = layout.range(at: index)
            cuts.insert(r.start)
            cuts.insert(r.end)
        }
        for entry in overlayLayers {
            cuts.insert(entry.range.start)
            cuts.insert(entry.range.end)
        }
        var captionLayers: [EditorCaptionLayer] = []
        if options.captions {
            for (caption, range) in project.sortedCaptions() {
                guard let shown = range.intersection(EditorTimeRange(start: .zero, duration: duration)),
                      !caption.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                captionLayers.append(EditorCaptionLayer(text: caption.text, range: shown, placement: project.captions.placement))
                cuts.insert(shown.start)
                cuts.insert(shown.end)
            }
        }
        let boundaries = cuts.filter { $0 >= .zero && $0 <= duration }.sorted()
        var segments: [EditorRenderSegment] = []
        let sortedOverlays = overlayLayers.sorted { ($0.lane, $0.order) < ($1.lane, $1.order) }
        if boundaries.count > 1 {
            for index in 1..<boundaries.count {
                let range = EditorTimeRange(start: boundaries[index - 1], end: boundaries[index])
                guard !range.isEmpty else { continue }
                let probe = range.start + EditorTime(ticks: range.duration.ticks / 2)
                let primary = primaryLayer(at: probe, layers: primaryLayers, layout: layout, clips: project.clips)
                let overlays = sortedOverlays.filter { $0.range.contains(probe) }.map(\.layer)
                let captions = captionLayers.filter { $0.range.contains(probe) }
                segments.append(EditorRenderSegment(range: range, primary: primary, overlays: overlays, captions: captions))
            }
        }
        // Neighbouring segments with the same content are merged (fewer instructions).
        var merged: [EditorRenderSegment] = []
        for segment in segments {
            if var last = merged.last, last.primary == segment.primary, last.overlays == segment.overlays,
               last.captions == segment.captions, last.range.end == segment.range.start {
                last.range = EditorTimeRange(start: last.range.start, end: segment.range.end)
                merged[merged.count - 1] = last
            } else {
                merged.append(segment)
            }
        }

        if duration.ticks > 0 {
            video.insert(EditorPlacement(itemID: project.id, media: .none, slot: .base, timelineRange: EditorTimeRange(start: .zero, duration: duration),
                                         sourceRange: EditorTimeRange(start: .zero, duration: EditorTime(seconds: 1))), at: 0)
        }
        let size = CGSize(width: max(16, project.settings.renderWidth), height: max(16, project.settings.renderHeight))
        return EditorRenderPlan(duration: duration, renderSize: size, frameRate: project.settings.frameRate,
                                dynamicRange: project.settings.dynamicRange, videoPlacements: video, audioPlacements: audio,
                                segments: merged, stills: stills, reversedPending: reversedPending)
    }

    // MARK: Helpers (internal for tests)

    /// The first track whose last item ends at or before `start`; a new one when none is free.
    static func firstFree(_ ends: inout [EditorTime], start: EditorTime, end: EditorTime) -> Int {
        if let index = ends.firstIndex(where: { $0 <= start }) {
            ends[index] = end
            return index
        }
        ends.append(end)
        return ends.count - 1
    }

    /// The source part of `clip` that shows when its timeline range `full` is cut to `shown`.
    static func clippedSource(_ clip: EditorClip, full: EditorTimeRange, shown: EditorTimeRange) -> EditorTimeRange {
        guard clip.kind == .video, shown != full else { return clip.sourceRange }
        let headCut = shown.start - full.start
        let a = clip.sourceTime(atLocal: headCut)
        let b = clip.sourceTime(atLocal: headCut + shown.duration)
        return EditorTimeRange(start: Swift.min(a, b), end: Swift.max(a, b))
    }

    private static func primaryLayer(at time: EditorTime, layers: [EditorRenderLayer], layout: EditorLayout, clips: [EditorClip]) -> EditorPrimaryLayer {
        guard let index = layout.index(at: time) else { return .none }
        // Inside the overlap between `index` and the next clip: a transition.
        if index + 1 < clips.count, layout.overlaps[index].ticks > 0 {
            let overlapStart = layout.starts[index + 1]
            let overlap = EditorTimeRange(start: overlapStart, duration: layout.overlaps[index])
            if overlap.contains(time), let transition = clips[index].transitionToNext {
                return .transition(EditorTransitionLayer(outgoing: layers[index], incoming: layers[index + 1], kind: transition.kind, range: overlap))
            }
        }
        // `index(at:)` gives the later clip inside an overlap; look back for the transition from the previous one.
        if index > 0, layout.overlaps[index - 1].ticks > 0 {
            let overlap = EditorTimeRange(start: layout.starts[index], duration: layout.overlaps[index - 1])
            if overlap.contains(time), let transition = clips[index - 1].transitionToNext {
                return .transition(EditorTransitionLayer(outgoing: layers[index - 1], incoming: layers[index], kind: transition.kind, range: overlap))
            }
        }
        return .single(layers[index])
    }

    /// The gain of a clip's sound over the timeline: its own volume, keyframes and fades, times crossfades.
    static func clipEnvelope(_ settings: EditorClipAudio, start: EditorTime, duration: EditorTime,
                             crossfadeIn: EditorTime, crossfadeOut: EditorTime) -> EditorEnvelope {
        var locals = Set<EditorTime>([.zero, duration])
        if settings.fadeIn.ticks > 0 { locals.insert(Swift.min(settings.fadeIn, duration)) }
        if settings.fadeOut.ticks > 0 { locals.insert(Swift.max(.zero, duration - settings.fadeOut)) }
        if crossfadeIn.ticks > 0 { locals.insert(Swift.min(crossfadeIn, duration)) }
        if crossfadeOut.ticks > 0 { locals.insert(Swift.max(.zero, duration - crossfadeOut)) }
        for key in settings.keyframes where key.time > .zero && key.time < duration { locals.insert(key.time) }
        let points = locals.filter { $0 >= .zero && $0 <= duration }.sorted().map { local -> EditorGainPoint in
            var gain = settings.gain(at: local, duration: duration)
            if crossfadeIn.ticks > 0, local < crossfadeIn { gain *= Double(local.ticks) / Double(crossfadeIn.ticks) }
            let left = duration - local
            if crossfadeOut.ticks > 0, left < crossfadeOut { gain *= Double(left.ticks) / Double(crossfadeOut.ticks) }
            return EditorGainPoint(time: start + local, gain: gain)
        }
        return EditorEnvelope(points: points)
    }

    /// Product of two envelopes, sampled at both sets of points inside `range`.
    static func multiply(_ a: EditorEnvelope, _ b: EditorEnvelope, over range: EditorTimeRange) -> EditorEnvelope {
        var times = Set<EditorTime>([range.start, range.end])
        for point in a.points + b.points where point.time >= range.start && point.time <= range.end { times.insert(point.time) }
        return EditorEnvelope(points: times.sorted().map { EditorGainPoint(time: $0, gain: a.value(at: $0) * b.value(at: $0)) })
    }

    /// Where someone speaks, in timeline time.
    static func speechOnTimeline(_ project: EditorProject, layout: EditorLayout) -> [EditorTimeRange] {
        var result: [EditorTimeRange] = []
        func add(media: EditorMediaRef, clip: EditorClip, timelineStart: EditorTime) {
            guard let ranges = project.analysis.speech[media.cacheKey] else { return }
            for range in ranges {
                guard let inside = range.intersection(clip.sourceRange) else { continue }
                let a = clip.localTime(atSource: inside.start), b = clip.localTime(atSource: inside.end)
                result.append(EditorTimeRange(start: timelineStart + Swift.min(a, b), end: timelineStart + Swift.max(a, b)))
            }
        }
        for (index, clip) in project.clips.enumerated() where clip.playsOwnAudio {
            add(media: clip.media, clip: clip, timelineStart: layout.starts[index])
        }
        for item in project.connected where item.clip.playsOwnAudio {
            add(media: item.clip.media, clip: item.clip, timelineStart: project.time(of: item.anchor, in: layout))
        }
        for item in project.audio where !item.audio.muted {
            let start = project.time(of: item.anchor, in: layout)
            if item.role == .voiceOver {
                result.append(EditorTimeRange(start: start, duration: item.timelineDuration))
            } else if item.role == .detached {
                var asClip = EditorClip.video(item.media, range: item.sourceRange, mediaDuration: item.mediaDuration)
                asClip.speed = item.speed
                add(media: item.media, clip: asClip, timelineStart: start)
            }
        }
        return EditorDuckingPlanner.merge(result, gap: .zero)
    }
}

/// Ducking: music goes down while someone speaks (pure).
enum EditorDuckingPlanner {
    /// Sorted, overlapping or nearly touching ranges (closer than `gap`) joined.
    static func merge(_ ranges: [EditorTimeRange], gap: EditorTime) -> [EditorTimeRange] {
        let sorted = ranges.filter { !$0.isEmpty }.sorted { $0.start < $1.start }
        var result: [EditorTimeRange] = []
        for range in sorted {
            if let last = result.last, range.start <= last.end + gap {
                result[result.count - 1] = EditorTimeRange(start: last.start, end: Swift.max(last.end, range.end))
            } else {
                result.append(range)
            }
        }
        return result
    }

    /// Gain over `range`: 1 away from speech, `duckedGain` during it, ramping down over `attack` before speech
    /// and back up over `release` after it.
    static func envelope(speech: [EditorTimeRange], over range: EditorTimeRange, settings: EditorDucking) -> EditorEnvelope {
        let low = min(1, max(0, settings.duckedGain))
        let merged = merge(speech, gap: settings.holdGap)
        var points: [EditorGainPoint] = [EditorGainPoint(time: range.start, gain: 1)]
        for span in merged {
            let downStart = span.start - settings.attack
            let upEnd = span.end + settings.release
            guard upEnd > range.start, downStart < range.end else { continue }
            points.append(EditorGainPoint(time: downStart, gain: 1))
            points.append(EditorGainPoint(time: span.start, gain: low))
            points.append(EditorGainPoint(time: span.end, gain: low))
            points.append(EditorGainPoint(time: upEnd, gain: 1))
        }
        points.append(EditorGainPoint(time: range.end, gain: 1))
        // Where ramps of neighbouring speech overlap, the lower value wins; resample on the union of times.
        let raw = points.sorted { $0.time < $1.time }
        let times = Array(Set(raw.map(\.time))).sorted().filter { $0 >= range.start && $0 <= range.end }
        let value: (EditorTime) -> Double = { time in
            var gain = 1.0
            for span in merged {
                let downStart = span.start - settings.attack
                let upEnd = span.end + settings.release
                if time >= span.start && time <= span.end {
                    gain = min(gain, low)
                } else if time >= downStart && time < span.start {
                    let f = settings.attack.ticks > 0 ? Double((span.start - time).ticks) / Double(settings.attack.ticks) : 0
                    gain = min(gain, low + (1 - low) * f)
                } else if time > span.end && time <= upEnd {
                    let f = settings.release.ticks > 0 ? Double((time - span.end).ticks) / Double(settings.release.ticks) : 1
                    gain = min(gain, low + (1 - low) * f)
                }
            }
            return gain
        }
        return EditorEnvelope(points: times.map { EditorGainPoint(time: $0, gain: value($0)) })
    }
}
