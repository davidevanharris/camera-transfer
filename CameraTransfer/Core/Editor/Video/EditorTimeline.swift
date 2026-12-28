import Foundation

// Video editor: timeline operations. All pure (value in, value out), so every edit is unit-tested and the
// undo history can hold whole-project snapshots. Times are timeline times unless a name says "source".

/// Where each storyline clip sits.
struct EditorLayout: Equatable, Sendable {
    var starts: [EditorTime] = []
    var durations: [EditorTime] = []
    /// Overlap with the next clip (a transition, already clamped); 0 for the last clip.
    var overlaps: [EditorTime] = []
    var indexByID: [UUID: Int] = [:]
    /// End of the storyline = length of the project.
    var duration: EditorTime = .zero

    func range(at index: Int) -> EditorTimeRange {
        EditorTimeRange(start: starts[index], duration: durations[index])
    }

    func start(of id: UUID) -> EditorTime? { indexByID[id].map { starts[$0] } }

    func range(of id: UUID) -> EditorTimeRange? { indexByID[id].map { range(at: $0) } }

    /// The clip that owns `time`: clip i owns [start i, start i+1). The last clip owns up to the end.
    func index(at time: EditorTime) -> Int? {
        guard !starts.isEmpty, time >= .zero, time < duration else { return nil }
        var low = 0, high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= time { low = mid } else { high = mid - 1 }
        }
        return low
    }

    /// Edit points between clips (cut times; a transition's middle counts as its cut).
    var editPoints: [EditorTime] {
        guard starts.count > 1 else { return [] }
        return (1..<starts.count).map { starts[$0] + EditorTime(ticks: overlaps[$0 - 1].ticks / 2) }
    }
}

enum EditorEditError: LocalizedError, Equatable {
    case noClip
    case tooShort
    case notVideo
    case noMediaLeft
    case outsideClip
    case nearTransition

    var errorDescription: String? {
        switch self {
        case .noClip: return "There is no clip there."
        case .tooShort: return "That would make the clip shorter than one frame."
        case .notVideo: return "Only video clips can do that."
        case .noMediaLeft: return "There is no more video in the original to show."
        case .outsideClip: return "The playhead is not inside a clip."
        case .nearTransition: return "That is too close to a transition: cutting there would shorten it and move everything after it. Move the playhead further from the transition."
        }
    }
}

/// What a delete removed (for the Undo toast).
struct EditorDeleteSummary: Equatable, Sendable {
    var clips = 0
    var connected = 0
    var audio = 0
    var markers = 0
    var captions = 0

    var line: String {
        var parts: [String] = []
        if clips > 0 { parts.append(clips == 1 ? "1 clip" : "\(clips) clips") }
        let attached = connected + audio
        if attached > 0 { parts.append(attached == 1 ? "1 connected item" : "\(attached) connected items") }
        if markers > 0 { parts.append(markers == 1 ? "1 marker" : "\(markers) markers") }
        if captions > 0 { parts.append(captions == 1 ? "1 caption" : "\(captions) captions") }
        return parts.isEmpty ? "Nothing deleted" : "Deleted " + parts.joined(separator: ", ")
    }
}

extension EditorProject {
    // MARK: Layout

    var minimumClipDuration: EditorTime { settings.frameRate.frameDuration }

    static func layout(of clips: [EditorClip]) -> EditorLayout {
        var layout = EditorLayout()
        var time = EditorTime.zero
        for (index, clip) in clips.enumerated() {
            let duration = clip.timelineDuration
            layout.indexByID[clip.id] = index
            layout.starts.append(time)
            layout.durations.append(duration)
            var overlap = EditorTime.zero
            if index + 1 < clips.count, let transition = clip.transitionToNext {
                let next = clips[index + 1].timelineDuration
                let limit = Swift.min(EditorTime(ticks: duration.ticks / 2), EditorTime(ticks: next.ticks / 2))
                overlap = Swift.max(.zero, Swift.min(transition.duration, limit))
            }
            layout.overlaps.append(overlap)
            time = time + duration - overlap
        }
        layout.duration = time
        return layout
    }

    var layout: EditorLayout { Self.layout(of: clips) }

    var duration: EditorTime { layout.duration }

    func time(of anchor: EditorAnchor, in layout: EditorLayout) -> EditorTime {
        if let id = anchor.clipID, let start = layout.start(of: id) { return start + anchor.offset }
        return anchor.offset
    }

    func time(of anchor: EditorAnchor) -> EditorTime { time(of: anchor, in: layout) }

    /// An anchor for `time`: connected to the storyline clip there (or the project when there is none).
    func anchor(at time: EditorTime, in layout: EditorLayout) -> EditorAnchor {
        if let index = layout.index(at: time) {
            return EditorAnchor(clipID: clips[index].id, offset: time - layout.starts[index])
        }
        if let lastIndex = clips.indices.last, time >= layout.duration, !clips.isEmpty {
            return EditorAnchor(clipID: clips[lastIndex].id, offset: time - layout.starts[lastIndex])
        }
        return .absolute(Swift.max(.zero, time))
    }

    func range(ofConnected item: EditorConnectedItem, in layout: EditorLayout) -> EditorTimeRange {
        EditorTimeRange(start: time(of: item.anchor, in: layout), duration: item.clip.timelineDuration)
    }

    func range(ofAudio item: EditorAudioItem, in layout: EditorLayout) -> EditorTimeRange {
        EditorTimeRange(start: time(of: item.anchor, in: layout), duration: item.timelineDuration)
    }

    func range(ofCaption caption: EditorCaption, in layout: EditorLayout) -> EditorTimeRange {
        EditorTimeRange(start: time(of: caption.anchor, in: layout), duration: caption.duration)
    }

    func clipIndex(_ id: UUID) -> Int? { clips.firstIndex { $0.id == id } }

    // MARK: Adding and arranging

    /// Inserts clips before `index` (clamped). Returns their ids.
    @discardableResult
    mutating func insertClips(_ new: [EditorClip], at index: Int) -> [UUID] {
        let position = Swift.min(Swift.max(0, index), clips.count)
        clips.insert(contentsOf: new, at: position)
        touch()
        return new.map(\.id)
    }

    @discardableResult
    mutating func appendClips(_ new: [EditorClip]) -> [UUID] { insertClips(new, at: clips.count) }

    /// Inserts at a timeline time, splitting the clip there when the time falls inside it (Insert at Playhead).
    @discardableResult
    mutating func insertClips(_ new: [EditorClip], atTime time: EditorTime) -> [UUID] {
        let current = layout
        guard let index = current.index(at: time) else { return appendClips(new) }
        let local = time - current.starts[index]
        if local < minimumClipDuration { return insertClips(new, at: index) }
        if current.durations[index] - local < minimumClipDuration { return insertClips(new, at: index + 1) }
        _ = try? split(at: time)
        return insertClips(new, at: index + 1)
    }

    /// Moves a storyline clip to a new position (indices as before the move). Connected items go with it.
    mutating func moveClip(_ id: UUID, to destination: Int) {
        guard let from = clipIndex(id) else { return }
        let clip = clips.remove(at: from)
        let target = destination > from ? destination - 1 : destination
        clips.insert(clip, at: Swift.min(Swift.max(0, target), clips.count))
        touch()
    }

    mutating func moveClipEarlier(_ id: UUID) {
        guard let index = clipIndex(id), index > 0 else { return }
        clips.swapAt(index, index - 1)
        touch()
    }

    mutating func moveClipLater(_ id: UUID) {
        guard let index = clipIndex(id), index + 1 < clips.count else { return }
        clips.swapAt(index, index + 1)
        touch()
    }

    /// Ripple delete: the clips go and the storyline closes up. Items connected to them, and their markers
    /// and captions, go with them (as in Final Cut Pro); everything can be undone.
    @discardableResult
    mutating func deleteClips(_ ids: Set<UUID>) -> EditorDeleteSummary {
        var summary = EditorDeleteSummary()
        let before = clips.count
        clips.removeAll { ids.contains($0.id) }
        summary.clips = before - clips.count
        guard summary.clips > 0 else { return summary }
        let c = connected.count, a = audio.count, m = markers.count, s = captions.segments.count
        connected.removeAll { $0.anchor.clipID.map { ids.contains($0) } ?? false }
        audio.removeAll { $0.anchor.clipID.map { ids.contains($0) } ?? false }
        markers.removeAll { $0.anchor.clipID.map { ids.contains($0) } ?? false }
        captions.segments.removeAll { $0.anchor.clipID.map { ids.contains($0) } ?? false }
        summary.connected = c - connected.count
        summary.audio = a - audio.count
        summary.markers = m - markers.count
        summary.captions = s - captions.segments.count
        touch()
        return summary
    }

    /// Replace with Gap: the clip goes but everything after it stays where it is.
    @discardableResult
    mutating func replaceWithGap(_ id: UUID) -> UUID? {
        guard let index = clipIndex(id) else { return nil }
        let old = clips[index]
        var gap = EditorClip.gap(duration: old.timelineDuration)
        gap.id = old.id   // keeps connected items, markers and captions in place
        gap.transitionToNext = old.transitionToNext
        clips[index] = gap
        touch()
        return gap.id
    }

    @discardableResult
    mutating func duplicateClip(_ id: UUID) -> UUID? {
        guard let index = clipIndex(id) else { return nil }
        var copy = clips[index]
        copy.id = UUID()
        clips.insert(copy, at: index + 1)
        touch()
        return copy.id
    }

    // MARK: Trimming

    /// How far the start may move: negative = extend (reveal earlier media), positive = shorten.
    func startTrimLimits(_ id: UUID) -> ClosedRange<EditorTime>? {
        guard let index = clipIndex(id) else { return nil }
        return Self.startTrimLimits(clips[index], minimum: minimumClipDuration)
    }

    func endTrimLimits(_ id: UUID) -> ClosedRange<EditorTime>? {
        guard let index = clipIndex(id) else { return nil }
        return Self.endTrimLimits(clips[index], minimum: minimumClipDuration)
    }

    static func startTrimLimits(_ clip: EditorClip, minimum: EditorTime) -> ClosedRange<EditorTime> {
        let duration = clip.timelineDuration
        let shorten = Swift.max(.zero, duration - minimum)
        let extend: EditorTime
        if clip.kind == .video {
            let available = clip.reversed
                ? (clip.mediaDuration.map { Swift.max(.zero, $0 - clip.sourceRange.end) } ?? .zero)
                : clip.sourceRange.start
            extend = available.scaled(by: 1 / clip.speed)
        } else {
            extend = EditorTime(seconds: 3600)
        }
        return (-extend)...shorten
    }

    static func endTrimLimits(_ clip: EditorClip, minimum: EditorTime) -> ClosedRange<EditorTime> {
        let duration = clip.timelineDuration
        let shorten = Swift.max(.zero, duration - minimum)
        let extend: EditorTime
        if clip.kind == .video {
            let available = clip.reversed
                ? clip.sourceRange.start
                : (clip.mediaDuration.map { Swift.max(.zero, $0 - clip.sourceRange.end) } ?? .zero)
            extend = available.scaled(by: 1 / clip.speed)
        } else {
            extend = EditorTime(seconds: 3600)
        }
        return (-shorten)...extend
    }

    /// Pure: a clip with its start moved by `delta` (timeline time; positive shortens). Returns the clip and
    /// the delta actually applied.
    static func trimmingStart(_ clip: EditorClip, by delta: EditorTime, minimum: EditorTime) -> (EditorClip, EditorTime) {
        let limits = startTrimLimits(clip, minimum: minimum)
        let applied = delta.clamped(limits.lowerBound, limits.upperBound)
        var result = clip
        if clip.kind == .video {
            let sourceDelta = applied.scaled(by: clip.speed)
            if clip.reversed {
                // The timeline start shows the source end.
                let end = Swift.max(clip.sourceRange.start + EditorTime(ticks: 1), clip.sourceRange.end - sourceDelta)
                result.sourceRange = EditorTimeRange(start: clip.sourceRange.start, end: end)
            } else {
                let start = Swift.min(Swift.max(.zero, clip.sourceRange.start + sourceDelta), clip.sourceRange.end - EditorTime(ticks: 1))
                result.sourceRange = EditorTimeRange(start: start, end: clip.sourceRange.end)
            }
        } else {
            result.sourceRange.duration = clip.sourceRange.duration - applied
        }
        result.audio.keyframes = result.audio.keyframes.map { EditorVolumeKeyframe(time: $0.time - applied, gain: $0.gain) }
        result.transform.keyframes = result.transform.keyframes.map {
            var k = $0
            k.time = k.time - applied
            return k
        }
        return (result, applied)
    }

    /// Pure: a clip with its end moved by `delta` (positive lengthens).
    static func trimmingEnd(_ clip: EditorClip, by delta: EditorTime, minimum: EditorTime) -> (EditorClip, EditorTime) {
        let limits = endTrimLimits(clip, minimum: minimum)
        let applied = delta.clamped(limits.lowerBound, limits.upperBound)
        var result = clip
        if clip.kind == .video {
            let sourceDelta = applied.scaled(by: clip.speed)
            if clip.reversed {
                let start = Swift.min(Swift.max(.zero, clip.sourceRange.start - sourceDelta), clip.sourceRange.end - EditorTime(ticks: 1))
                result.sourceRange = EditorTimeRange(start: start, end: clip.sourceRange.end)
            } else {
                var end = Swift.max(clip.sourceRange.start + EditorTime(ticks: 1), clip.sourceRange.end + sourceDelta)
                if let media = clip.mediaDuration, end > media { end = media }
                result.sourceRange = EditorTimeRange(start: clip.sourceRange.start, end: end)
            }
        } else {
            result.sourceRange.duration = clip.sourceRange.duration + applied
        }
        return (result, applied)
    }

    /// Ripple trim of a storyline clip's start. Items connected to it keep their place on its media.
    @discardableResult
    mutating func rippleTrimStart(_ id: UUID, by delta: EditorTime) -> EditorTime {
        guard let index = clipIndex(id) else { return .zero }
        let (clip, applied) = Self.trimmingStart(clips[index], by: delta, minimum: minimumClipDuration)
        guard applied.ticks != 0 else { return .zero }
        clips[index] = clip
        shiftAnchors(of: id, by: -applied)
        touch()
        return applied
    }

    @discardableResult
    mutating func rippleTrimEnd(_ id: UUID, by delta: EditorTime) -> EditorTime {
        guard let index = clipIndex(id) else { return .zero }
        let (clip, applied) = Self.trimmingEnd(clips[index], by: delta, minimum: minimumClipDuration)
        guard applied.ticks != 0 else { return .zero }
        clips[index] = clip
        touch()
        return applied
    }

    /// Sets the start (In) of the clip under `time` to `time` (I key / Trim Start to Playhead).
    @discardableResult
    mutating func trimStart(toTime time: EditorTime) -> Bool {
        let current = layout
        guard let index = current.index(at: time) else { return false }
        let delta = time - current.starts[index]
        return rippleTrimStart(clips[index].id, by: delta).ticks != 0
    }

    /// Sets the end (Out) of the clip under `time` to `time` (O key / Trim End to Playhead).
    @discardableResult
    mutating func trimEnd(toTime time: EditorTime) -> Bool {
        let current = layout
        guard let index = current.index(at: time) else { return false }
        let end = current.starts[index] + current.durations[index]
        return rippleTrimEnd(clips[index].id, by: time - end).ticks != 0
    }

    private mutating func shiftAnchors(of clipID: UUID, by delta: EditorTime) {
        for index in connected.indices where connected[index].anchor.clipID == clipID { connected[index].anchor.offset += delta }
        for index in audio.indices where audio[index].anchor.clipID == clipID { audio[index].anchor.offset += delta }
        for index in markers.indices where markers[index].anchor.clipID == clipID { markers[index].anchor.offset += delta }
        for index in captions.segments.indices where captions.segments[index].anchor.clipID == clipID {
            captions.segments[index].anchor.offset += delta
        }
    }

    // MARK: Blade, slip, speed

    /// Pure: splits a clip at clip-local time `local` into two. The second part gets `newID`.
    static func splitting(_ clip: EditorClip, atLocal local: EditorTime, newID: UUID = UUID()) -> (EditorClip, EditorClip) {
        var first = clip
        var second = clip
        second.id = newID
        let total = clip.timelineDuration
        if clip.kind == .video {
            let firstSource = local.scaled(by: clip.speed)
            if clip.reversed {
                first.sourceRange = EditorTimeRange(start: clip.sourceRange.end - firstSource, end: clip.sourceRange.end)
                second.sourceRange = EditorTimeRange(start: clip.sourceRange.start, end: clip.sourceRange.end - firstSource)
            } else {
                first.sourceRange = EditorTimeRange(start: clip.sourceRange.start, duration: firstSource)
                second.sourceRange = EditorTimeRange(start: clip.sourceRange.start + firstSource, end: clip.sourceRange.end)
            }
        } else {
            first.sourceRange.duration = local
            second.sourceRange.duration = total - local
        }
        first.transitionToNext = nil
        first.audio.fadeOut = .zero
        second.audio.fadeIn = .zero
        // Keyframes: each part keeps the values it shows (a point is added at the cut).
        let cutLevel = clip.audio.level(at: local)
        if !clip.audio.keyframes.isEmpty {
            first.audio.keyframes = clip.audio.keyframes.filter { $0.time < local } + [EditorVolumeKeyframe(time: local, gain: cutLevel)]
            second.audio.keyframes = [EditorVolumeKeyframe(time: .zero, gain: cutLevel)]
                + clip.audio.keyframes.filter { $0.time > local }.map { EditorVolumeKeyframe(time: $0.time - local, gain: $0.gain) }
        }
        if !clip.transform.keyframes.isEmpty {
            var cut = clip.transform.state(at: local)
            cut.time = local
            first.transform.keyframes = clip.transform.keyframes.filter { $0.time < local } + [cut]
            var start = cut
            start.time = .zero
            second.transform.keyframes = [start] + clip.transform.keyframes.filter { $0.time > local }.map {
                var k = $0
                k.time = k.time - local
                return k
            }
        }
        return (first, second)
    }

    /// Blade: splits the storyline clip under `time`. Returns the new (second) clip's id.
    @discardableResult
    mutating func split(at time: EditorTime) throws -> UUID {
        let unsplit = self
        let current = layout
        guard let index = current.index(at: time) else { throw EditorEditError.outsideClip }
        let local = time - current.starts[index]
        guard local >= minimumClipDuration, current.durations[index] - local >= minimumClipDuration else { throw EditorEditError.tooShort }
        let clip = clips[index]
        let (first, second) = Self.splitting(clip, atLocal: local)
        clips[index] = first
        clips.insert(second, at: index + 1)
        // Items connected after the cut follow the second part.
        for i in connected.indices where connected[i].anchor.clipID == clip.id && connected[i].anchor.offset >= local {
            connected[i].anchor = EditorAnchor(clipID: second.id, offset: connected[i].anchor.offset - local)
        }
        for i in audio.indices where audio[i].anchor.clipID == clip.id && audio[i].anchor.offset >= local {
            audio[i].anchor = EditorAnchor(clipID: second.id, offset: audio[i].anchor.offset - local)
        }
        for i in markers.indices where markers[i].anchor.clipID == clip.id && markers[i].anchor.offset >= local {
            markers[i].anchor = EditorAnchor(clipID: second.id, offset: markers[i].anchor.offset - local)
        }
        for i in captions.segments.indices where captions.segments[i].anchor.clipID == clip.id && captions.segments[i].anchor.offset >= local {
            captions.segments[i].anchor = EditorAnchor(clipID: second.id, offset: captions.segments[i].anchor.offset - local)
        }
        // A transition is at most half as long as either clip it joins: a piece cut too short beside one
        // would shorten the transition and move everything after the cut. Such a cut is refused.
        if layout.duration != current.duration {
            self = unsplit
            throw EditorEditError.nearTransition
        }
        touch()
        return second.id
    }

    /// Slip: shows a different part of the source in the same timeline slot. `delta` is in source time;
    /// positive shows later media. Returns the delta applied.
    @discardableResult
    mutating func slip(_ id: UUID, by delta: EditorTime) throws -> EditorTime {
        guard let index = clipIndex(id) else { throw EditorEditError.noClip }
        let clip = clips[index]
        guard clip.kind == .video else { throw EditorEditError.notVideo }
        let low = -clip.sourceRange.start
        let high = clip.mediaDuration.map { $0 - clip.sourceRange.end } ?? .zero
        let applied = delta.clamped(low, Swift.max(low, high))
        guard applied.ticks != 0 else { return .zero }
        clips[index].sourceRange = clip.sourceRange.offset(by: applied)
        touch()
        return applied
    }

    /// Changes speed; the source range stays, so the clip gets longer or shorter on the timeline.
    mutating func setSpeed(_ id: UUID, _ speed: Double) {
        guard let index = clipIndex(id), clips[index].kind == .video else { return }
        clips[index].speed = Swift.min(Swift.max(speed, EditorClip.speedRange.lowerBound), EditorClip.speedRange.upperBound)
        touch()
    }

    /// Freeze Frame: inserts a held frame of the video at `time` (splitting the clip there).
    @discardableResult
    mutating func insertFreezeFrame(at time: EditorTime, duration: EditorTime) throws -> UUID {
        let current = layout
        guard let index = current.index(at: time) else { throw EditorEditError.outsideClip }
        let clip = clips[index]
        guard clip.kind == .video else { throw EditorEditError.notVideo }
        let local = time - current.starts[index]
        var freeze = EditorClip(kind: .freezeFrame, media: clip.media,
                                sourceRange: EditorTimeRange(start: clip.sourceTime(atLocal: local), duration: duration),
                                mediaDuration: clip.mediaDuration, name: "Freeze Frame", hasAudio: false)
        freeze.transform = clip.transform
        freeze.transform.keyframes = []
        freeze.color = clip.color
        if local < minimumClipDuration {
            clips.insert(freeze, at: index)
        } else if current.durations[index] - local < minimumClipDuration {
            clips.insert(freeze, at: index + 1)
        } else {
            _ = try split(at: time)
            clips.insert(freeze, at: index + 1)
        }
        touch()
        return freeze.id
    }

    // MARK: Ranges

    /// Storyline clips that overlap `range`.
    func clipIDs(in range: EditorTimeRange) -> [UUID] {
        let current = layout
        return clips.indices.filter { current.range(at: $0).overlaps(range) }.map { clips[$0].id }
    }

    /// Deletes exactly the part of the storyline inside `range` (splitting at both ends) and closes the gap.
    @discardableResult
    mutating func rippleDelete(range: EditorTimeRange) -> EditorDeleteSummary {
        let end = Swift.min(range.end, duration)
        guard end > range.start else { return EditorDeleteSummary() }
        _ = try? split(at: end)
        _ = try? split(at: range.start)
        let current = layout
        let inside = clips.indices.filter {
            let r = current.range(at: $0)
            return r.start >= range.start && r.end <= end + EditorTime(ticks: current.overlaps[$0].ticks)
        }.map { clips[$0].id }
        return deleteClips(Set(inside))
    }

    // MARK: Snapping

    /// Times worth snapping to: edit points, the ends of connected items, markers, the project ends and extras
    /// (the playhead, a range).
    func snapPoints(excluding excluded: Set<UUID> = [], extra: [EditorTime] = []) -> [EditorTime] {
        let current = layout
        var points: [EditorTime] = [.zero, current.duration] + extra
        for index in clips.indices where !excluded.contains(clips[index].id) {
            points.append(current.starts[index])
            points.append(current.starts[index] + current.durations[index])
        }
        for item in connected where !excluded.contains(item.id) {
            let r = range(ofConnected: item, in: current)
            points.append(r.start)
            points.append(r.end)
        }
        for item in audio where !excluded.contains(item.id) {
            let r = range(ofAudio: item, in: current)
            points.append(r.start)
            points.append(r.end)
        }
        for marker in markers { points.append(time(of: marker.anchor, in: current)) }
        return Array(Set(points)).sorted()
    }

    // MARK: Markers

    @discardableResult
    mutating func addMarker(at time: EditorTime, name: String = "", kind: EditorMarkerKind = .standard) -> UUID {
        let marker = EditorMarker(anchor: anchor(at: time, in: layout), name: name, kind: kind)
        markers.append(marker)
        touch()
        return marker.id
    }

    mutating func moveMarker(_ id: UUID, to time: EditorTime) {
        guard let index = markers.firstIndex(where: { $0.id == id }) else { return }
        markers[index].anchor = anchor(at: time, in: layout)
        touch()
    }

    mutating func removeMarker(_ id: UUID) {
        markers.removeAll { $0.id == id }
        touch()
    }

    /// Markers in timeline order with their times.
    func sortedMarkers() -> [(marker: EditorMarker, time: EditorTime)] {
        let current = layout
        return markers.map { ($0, time(of: $0.anchor, in: current)) }.sorted { $0.1 < $1.1 }
    }

    // MARK: Connected items (B-roll, picture in picture, titles)

    /// The lowest lane at or above `preferred` where `range` fits.
    func freeLane(for range: EditorTimeRange, preferred: Int = 1, excluding: UUID? = nil) -> Int {
        let current = layout
        var lane = Swift.max(1, preferred)
        while connected.contains(where: { $0.id != excluding && $0.lane == lane && self.range(ofConnected: $0, in: current).overlaps(range) }) {
            lane += 1
        }
        return lane
    }

    func freeAudioLane(for range: EditorTimeRange, preferred: Int = 1, excluding: UUID? = nil) -> Int {
        let current = layout
        var lane = Swift.max(1, preferred)
        while audio.contains(where: { $0.id != excluding && $0.lane == lane && self.range(ofAudio: $0, in: current).overlaps(range) }) {
            lane += 1
        }
        return lane
    }

    /// Connects a clip above the storyline at `time`.
    @discardableResult
    mutating func connect(_ clip: EditorClip, at time: EditorTime, lane: Int = 1, compositing: EditorCompositing = EditorCompositing()) -> UUID {
        let range = EditorTimeRange(start: time, duration: clip.timelineDuration)
        let item = EditorConnectedItem(clip: clip, anchor: anchor(at: time, in: layout),
                                       lane: freeLane(for: range, preferred: lane), compositing: compositing)
        connected.append(item)
        touch()
        return item.id
    }

    mutating func moveConnected(_ id: UUID, to time: EditorTime, lane: Int? = nil) {
        guard let index = connected.firstIndex(where: { $0.id == id }) else { return }
        let start = Swift.max(.zero, time)
        connected[index].anchor = anchor(at: start, in: layout)
        let range = EditorTimeRange(start: start, duration: connected[index].clip.timelineDuration)
        connected[index].lane = freeLane(for: range, preferred: lane ?? connected[index].lane, excluding: id)
        touch()
    }

    @discardableResult
    mutating func trimConnectedStart(_ id: UUID, by delta: EditorTime) -> EditorTime {
        guard let index = connected.firstIndex(where: { $0.id == id }) else { return .zero }
        let (clip, applied) = Self.trimmingStart(connected[index].clip, by: delta, minimum: minimumClipDuration)
        connected[index].clip = clip
        connected[index].anchor.offset += applied
        touch()
        return applied
    }

    @discardableResult
    mutating func trimConnectedEnd(_ id: UUID, by delta: EditorTime) -> EditorTime {
        guard let index = connected.firstIndex(where: { $0.id == id }) else { return .zero }
        let (clip, applied) = Self.trimmingEnd(connected[index].clip, by: delta, minimum: minimumClipDuration)
        connected[index].clip = clip
        touch()
        return applied
    }

    @discardableResult
    mutating func splitConnected(_ id: UUID, at time: EditorTime) throws -> UUID {
        guard let index = connected.firstIndex(where: { $0.id == id }) else { throw EditorEditError.noClip }
        let item = connected[index]
        let span = range(ofConnected: item, in: layout)
        let local = time - span.start
        guard local >= minimumClipDuration, span.duration - local >= minimumClipDuration else { throw EditorEditError.tooShort }
        let (first, second) = Self.splitting(item.clip, atLocal: local)
        connected[index].clip = first
        var newItem = item
        newItem.id = UUID()
        newItem.clip = second
        newItem.anchor.offset = item.anchor.offset + local
        connected.insert(newItem, at: index + 1)
        touch()
        return newItem.id
    }

    @discardableResult
    mutating func removeConnected(_ ids: Set<UUID>) -> Int {
        let before = connected.count
        connected.removeAll { ids.contains($0.id) }
        if before != connected.count { touch() }
        return before - connected.count
    }

    // MARK: Audio items

    @discardableResult
    mutating func addAudio(_ item: EditorAudioItem, at time: EditorTime, anchored: Bool = true) -> UUID {
        var placed = item
        placed.anchor = anchored ? anchor(at: time, in: layout) : .absolute(time)
        let range = EditorTimeRange(start: time, duration: item.timelineDuration)
        placed.lane = freeAudioLane(for: range, preferred: item.lane)
        audio.append(placed)
        touch()
        return placed.id
    }

    mutating func moveAudio(_ id: UUID, to time: EditorTime, lane: Int? = nil) {
        guard let index = audio.firstIndex(where: { $0.id == id }) else { return }
        let start = Swift.max(.zero, time)
        audio[index].anchor = audio[index].anchor.clipID == nil ? .absolute(start) : anchor(at: start, in: layout)
        let range = EditorTimeRange(start: start, duration: audio[index].timelineDuration)
        audio[index].lane = freeAudioLane(for: range, preferred: lane ?? audio[index].lane, excluding: id)
        touch()
    }

    @discardableResult
    mutating func trimAudioStart(_ id: UUID, by delta: EditorTime) -> EditorTime {
        guard let index = audio.firstIndex(where: { $0.id == id }) else { return .zero }
        let item = audio[index]
        var asClip = EditorClip.video(item.media, range: item.sourceRange, mediaDuration: item.mediaDuration)
        asClip.speed = item.speed
        let (trimmed, applied) = Self.trimmingStart(asClip, by: delta, minimum: minimumClipDuration)
        audio[index].sourceRange = trimmed.sourceRange
        audio[index].anchor.offset += applied
        audio[index].audio.keyframes = audio[index].audio.keyframes.map { EditorVolumeKeyframe(time: $0.time - applied, gain: $0.gain) }
        touch()
        return applied
    }

    @discardableResult
    mutating func trimAudioEnd(_ id: UUID, by delta: EditorTime) -> EditorTime {
        guard let index = audio.firstIndex(where: { $0.id == id }) else { return .zero }
        let item = audio[index]
        var asClip = EditorClip.video(item.media, range: item.sourceRange, mediaDuration: item.mediaDuration)
        asClip.speed = item.speed
        let (trimmed, applied) = Self.trimmingEnd(asClip, by: delta, minimum: minimumClipDuration)
        audio[index].sourceRange = trimmed.sourceRange
        touch()
        return applied
    }

    @discardableResult
    mutating func removeAudio(_ ids: Set<UUID>) -> Int {
        let before = audio.count
        audio.removeAll { ids.contains($0.id) }
        if before != audio.count { touch() }
        return before - audio.count
    }

    /// Detach Audio: the clip's sound becomes its own item below the storyline, connected to the clip.
    @discardableResult
    mutating func detachAudio(_ clipID: UUID) -> UUID? {
        guard let index = clipIndex(clipID) else { return nil }
        let clip = clips[index]
        guard clip.kind == .video, clip.hasAudio, !clip.audio.detached, !clip.reversed else { return nil }
        var audioSettings = clip.audio
        audioSettings.detached = false
        var item = EditorAudioItem(role: .detached, media: clip.media, sourceRange: clip.sourceRange,
                                   mediaDuration: clip.mediaDuration, speed: clip.speed,
                                   anchor: EditorAnchor(clipID: clip.id, offset: .zero), lane: 1, audio: audioSettings,
                                   duckUnderSpeech: false, name: clip.displayName)
        let range = EditorTimeRange(start: layout.starts[index], duration: item.timelineDuration)
        item.lane = freeAudioLane(for: range)
        audio.append(item)
        clips[index].audio.detached = true
        touch()
        return item.id
    }

    // MARK: Captions

    mutating func setCaptions(_ segments: [EditorCaption]) {
        captions.segments = segments
        touch()
    }

    /// Captions in timeline order with their ranges.
    func sortedCaptions() -> [(caption: EditorCaption, range: EditorTimeRange)] {
        let current = layout
        return captions.segments.map { ($0, range(ofCaption: $0, in: current)) }.sorted { $0.1.start < $1.1.start }
    }

    // MARK: Attributes

    /// Copy and paste of clip attributes (as in Final Cut Pro's Paste Attributes).
    struct AttributeSet: OptionSet, Hashable, Sendable {
        let rawValue: Int
        static let color = AttributeSet(rawValue: 1)
        static let transform = AttributeSet(rawValue: 2)
        static let audio = AttributeSet(rawValue: 4)
        static let speed = AttributeSet(rawValue: 8)
        static let stabilization = AttributeSet(rawValue: 16)
        static let all: AttributeSet = [.color, .transform, .audio, .speed, .stabilization]
    }

    mutating func pasteAttributes(from source: EditorClip, to ids: Set<UUID>, _ attributes: AttributeSet) {
        for index in clips.indices where ids.contains(clips[index].id) {
            if attributes.contains(.color) { clips[index].color = source.color }
            if attributes.contains(.transform) {
                clips[index].transform = source.transform
                let length = clips[index].timelineDuration
                clips[index].transform.keyframes = source.transform.keyframes.filter { $0.time <= length }
            }
            if attributes.contains(.audio) {
                let detached = clips[index].audio.detached
                clips[index].audio = source.audio
                clips[index].audio.detached = detached
                clips[index].audio.normalizeGain = nil
                let length = clips[index].timelineDuration
                clips[index].audio.keyframes = source.audio.keyframes.filter { $0.time <= length }
            }
            if attributes.contains(.speed), clips[index].kind == .video, source.kind == .video { clips[index].speed = source.speed }
            if attributes.contains(.stabilization), clips[index].media == source.media { clips[index].stabilization = source.stabilization }
        }
        touch()
    }

    // MARK: Housekeeping

    mutating func touch() { modified = Date() }

    /// Values kept in range (after import from another feature or a hand-edited file).
    func normalized() -> EditorProject {
        var copy = self
        func fix(_ clip: inout EditorClip) {
            clip.speed = Swift.min(Swift.max(clip.speed, EditorClip.speedRange.lowerBound), EditorClip.speedRange.upperBound)
            clip.audio.volume = Swift.min(Swift.max(0, clip.audio.volume), EditorClipAudio.maximumGain)
            if clip.sourceRange.start < .zero { clip.sourceRange.start = .zero }
            if clip.sourceRange.duration < minimumClipDuration { clip.sourceRange.duration = minimumClipDuration }
            if let media = clip.mediaDuration, clip.kind == .video, clip.sourceRange.end > media {
                clip.sourceRange = EditorTimeRange(start: Swift.max(.zero, media - clip.sourceRange.duration), end: media)
            }
            clip.transform.quarterTurns = ((clip.transform.quarterTurns % 4) + 4) % 4
            clip.transform.crop = clip.transform.crop.clamped
        }
        for index in copy.clips.indices { fix(&copy.clips[index]) }
        for index in copy.connected.indices {
            fix(&copy.connected[index].clip)
            copy.connected[index].lane = Swift.max(1, copy.connected[index].lane)
        }
        for index in copy.audio.indices { copy.audio[index].lane = Swift.max(1, copy.audio[index].lane) }
        return copy
    }
}

/// Snapping (pure): the nearest point within `tolerance`.
enum EditorSnapping {
    static func snap(_ time: EditorTime, to points: [EditorTime], tolerance: EditorTime) -> (time: EditorTime, snapped: Bool) {
        var best: EditorTime?
        var bestDistance = Int64.max
        for point in points {
            let distance = abs((point - time).ticks)
            if distance <= tolerance.ticks && distance < bestDistance {
                best = point
                bestDistance = distance
            }
        }
        if let best { return (best, true) }
        return (time, false)
    }

    /// Snapping a moving range (a dragged clip): whichever of its two ends is closer to a point wins.
    static func snapRange(_ range: EditorTimeRange, to points: [EditorTime], tolerance: EditorTime) -> (start: EditorTime, snapped: Bool) {
        let startSnap = snap(range.start, to: points, tolerance: tolerance)
        let endSnap = snap(range.end, to: points, tolerance: tolerance)
        switch (startSnap.snapped, endSnap.snapped) {
        case (true, true):
            let a = abs((startSnap.time - range.start).ticks), b = abs((endSnap.time - range.end).ticks)
            return a <= b ? (startSnap.time, true) : (endSnap.time - range.duration, true)
        case (true, false): return (startSnap.time, true)
        case (false, true): return (endSnap.time - range.duration, true)
        default: return (range.start, false)
        }
    }
}

/// Zoom for the timeline: points per second, kept in range.
struct EditorTimelineZoom: Equatable, Sendable {
    static let minimum: Double = 2
    static let maximum: Double = 2_400

    var pointsPerSecond: Double = 60

    mutating func zoom(by factor: Double) {
        pointsPerSecond = Swift.min(Self.maximum, Swift.max(Self.minimum, pointsPerSecond * factor))
    }

    func x(for time: EditorTime) -> Double { time.seconds * pointsPerSecond }
    func time(forX x: Double) -> EditorTime { EditorTime(seconds: x / pointsPerSecond) }

    /// Zoom that fits `duration` into `width` points.
    static func fitting(_ duration: EditorTime, width: Double) -> EditorTimelineZoom {
        guard duration.seconds > 0, width > 0 else { return EditorTimelineZoom() }
        return EditorTimelineZoom(pointsPerSecond: Swift.min(maximum, Swift.max(minimum, width / duration.seconds)))
    }

    /// Snap tolerance: 10 points on screen.
    var snapTolerance: EditorTime { EditorTime(seconds: 10 / pointsPerSecond) }
}
