import XCTest
@testable import CameraTransfer

/// Every timeline operation on synthetic projects: layout, ripple maths, split, slip, speed, snapping,
/// ranges, markers, connected items, audio items and attributes.
final class VideoEditorTimelineTests: XCTestCase {
    private func t(_ seconds: Double) -> EditorTime { EditorTime(seconds: seconds) }
    private let frame = EditorFrameRate.fps30.frameDuration

    private func video(_ name: String, _ start: Double, _ end: Double, media: Double = 20) -> EditorClip {
        .video(.file("/tmp/\(name).mov"), range: EditorTimeRange(start: t(start), end: t(end)), mediaDuration: t(media), name: name)
    }

    /// a [0,4) b [4,7) c [7,12)
    private func threeClips() -> EditorProject {
        var project = EditorProject(title: "T")
        project.clips = [video("a", 2, 6), video("b", 0, 3), video("c", 5, 10)]
        return project
    }

    // MARK: Layout

    func testLayoutWithoutAndWithTransitions() {
        var project = threeClips()
        var layout = project.layout
        XCTAssertEqual(layout.starts, [.zero, t(4), t(7)])
        XCTAssertEqual(layout.duration, t(12))
        XCTAssertEqual(layout.index(at: t(3.99)), 0)
        XCTAssertEqual(layout.index(at: t(4)), 1)
        XCTAssertNil(layout.index(at: t(12)))

        project.clips[0].transitionToNext = EditorTransition(kind: .crossDissolve, duration: t(1))
        project.clips[1].transitionToNext = EditorTransition(kind: .crossDissolve, duration: t(5))
        layout = project.layout
        XCTAssertEqual(layout.overlaps, [t(1), t(1.5), .zero], "a transition is at most half of either clip")
        XCTAssertEqual(layout.starts, [.zero, t(3), t(4.5)])
        XCTAssertEqual(layout.duration, t(9.5))
        XCTAssertEqual(layout.editPoints, [t(3.5), t(5.25)])
    }

    // MARK: Arrange

    func testInsertMoveAndDelete() {
        var project = threeClips()
        let ids = project.clips.map(\.id)
        project.moveClip(ids[2], to: 0)
        XCTAssertEqual(project.clips.map(\.name), ["c", "a", "b"])
        project.moveClip(ids[2], to: 3)
        XCTAssertEqual(project.clips.map(\.name), ["a", "b", "c"])
        project.moveClipEarlier(ids[1])
        XCTAssertEqual(project.clips.map(\.name), ["b", "a", "c"])
        project.moveClipLater(ids[1])
        XCTAssertEqual(project.clips.map(\.name), ["a", "b", "c"])

        // Insert at a time inside clip b splits it.
        project.insertClips([video("x", 0, 1)], atTime: t(5))
        XCTAssertEqual(project.clips.map(\.name), ["a", "b", "x", "b", "c"])
        XCTAssertEqual(project.duration, t(13))
        XCTAssertEqual(project.layout.range(at: 2), EditorTimeRange(start: t(5), duration: t(1)))

        let summary = project.deleteClips([project.clips[2].id])
        XCTAssertEqual(summary.clips, 1)
        XCTAssertEqual(project.duration, t(12), "ripple delete closes the gap")
    }

    func testDeleteTakesConnectedItemsMarkersAndCaptions() {
        var project = threeClips()
        let b = project.clips[1].id
        project.connect(video("broll", 0, 1), at: t(5))
        project.addAudio(EditorAudioItem(role: .sound, media: .file("/tmp/s.wav"), sourceRange: EditorTimeRange(start: .zero, duration: t(1)),
                                         anchor: .absolute(.zero)), at: t(4.5))
        project.addMarker(at: t(6))
        project.addMarker(at: t(1))
        project.captions.segments = [EditorCaption(anchor: EditorAnchor(clipID: b, offset: .zero), duration: t(1), text: "hi")]
        let music = project.addAudio(EditorAudioItem(role: .music, media: .file("/tmp/m.m4a"), sourceRange: EditorTimeRange(start: .zero, duration: t(30)),
                                                     anchor: .absolute(.zero)), at: .zero, anchored: false)
        let summary = project.deleteClips([b])
        XCTAssertEqual(summary, EditorDeleteSummary(clips: 1, connected: 1, audio: 1, markers: 1, captions: 1))
        XCTAssertEqual(summary.line, "Deleted 1 clip, 2 connected items, 1 marker, 1 caption")
        XCTAssertEqual(project.markers.count, 1)
        XCTAssertEqual(project.audio.map(\.id), [music], "music not connected to the clip stays")
    }

    func testReplaceWithGapKeepsEverythingAfterInPlace() {
        var project = threeClips()
        let c = project.clips[2].id
        let gapID = project.replaceWithGap(project.clips[1].id)
        XCTAssertEqual(project.clips[1].kind, .gap)
        XCTAssertEqual(project.clips[1].id, gapID)
        XCTAssertEqual(project.layout.start(of: c), t(7))
        XCTAssertEqual(project.duration, t(12))
    }

    func testDuplicate() {
        var project = threeClips()
        let copy = project.duplicateClip(project.clips[0].id)
        XCTAssertEqual(project.clips.count, 4)
        XCTAssertEqual(project.clips[1].id, copy)
        XCTAssertEqual(project.clips[1].sourceRange, project.clips[0].sourceRange)
        XCTAssertEqual(project.duration, t(16))
    }

    // MARK: Ripple trim

    func testRippleTrimStartAndEnd() {
        var project = threeClips()
        let a = project.clips[0].id
        // Shorten the start by 1 s: the source starts later, everything after moves left.
        XCTAssertEqual(project.rippleTrimStart(a, by: t(1)), t(1))
        XCTAssertEqual(project.clips[0].sourceRange, EditorTimeRange(start: t(3), end: t(6)))
        XCTAssertEqual(project.layout.starts, [.zero, t(3), t(6)])
        // Extend the start by 5 s: only 3 s of media exist before it.
        XCTAssertEqual(project.rippleTrimStart(a, by: t(-5)), t(-3))
        XCTAssertEqual(project.clips[0].sourceRange.start, .zero)
        // End: extend past the media end is limited.
        XCTAssertEqual(project.rippleTrimEnd(a, by: t(100)), t(14))
        XCTAssertEqual(project.clips[0].sourceRange.end, t(20))
        // Shorten to less than a frame is limited to one frame.
        let applied = project.rippleTrimEnd(a, by: t(-100))
        XCTAssertEqual(project.clips[0].timelineDuration, frame)
        XCTAssertEqual(applied, -(t(20) - frame))
    }

    func testRippleTrimAtDoubleSpeed() {
        var project = threeClips()
        let a = project.clips[0].id
        project.setSpeed(a, 2)
        XCTAssertEqual(project.clips[0].timelineDuration, t(2))
        XCTAssertEqual(project.duration, t(10))
        // 0.5 s of timeline is 1 s of source.
        project.rippleTrimStart(a, by: t(0.5))
        XCTAssertEqual(project.clips[0].sourceRange, EditorTimeRange(start: t(3), end: t(6)))
        XCTAssertEqual(project.clips[0].timelineDuration, t(1.5))
        project.rippleTrimEnd(a, by: t(1))
        XCTAssertEqual(project.clips[0].sourceRange.end, t(8))
        XCTAssertEqual(project.startTrimLimits(a)?.lowerBound, -t(1.5), "3 s of source before it is 1.5 s at 2x")
    }

    func testRippleTrimOfReversedClip() {
        var project = threeClips()
        let a = project.clips[0].id
        project.clips[0].reversed = true
        // The timeline start shows the source end (6 s); trimming it in removes source from the end.
        project.rippleTrimStart(a, by: t(1))
        XCTAssertEqual(project.clips[0].sourceRange, EditorTimeRange(start: t(2), end: t(5)))
        project.rippleTrimEnd(a, by: t(-1))
        XCTAssertEqual(project.clips[0].sourceRange, EditorTimeRange(start: t(3), end: t(5)))
        XCTAssertEqual(project.clips[0].sourceTime(atLocal: .zero), t(5))
        XCTAssertEqual(project.clips[0].sourceTime(atLocal: t(2)), t(3))
    }

    func testTrimMovesConnectedItemsWithTheMedia() {
        var project = threeClips()
        let b = project.clips[1].id
        let item = project.connect(video("broll", 0, 1), at: t(5.5))
        XCTAssertEqual(project.connected[0].anchor, EditorAnchor(clipID: b, offset: t(1.5)))
        project.rippleTrimStart(b, by: t(1))
        let range = project.range(ofConnected: project.connected[0], in: project.layout)
        XCTAssertEqual(range.start, t(4.5), "stays on the same frame of clip b, which now starts 1 s into its media")
        XCTAssertEqual(project.connected[0].id, item)
    }

    func testTrimToPlayhead() {
        var project = threeClips()
        XCTAssertTrue(project.trimStart(toTime: t(5)))
        XCTAssertEqual(project.clips[1].sourceRange, EditorTimeRange(start: t(1), end: t(3)))
        XCTAssertTrue(project.trimEnd(toTime: t(5)))
        XCTAssertEqual(project.clips[1].timelineDuration, t(1))
        XCTAssertFalse(project.trimStart(toTime: t(100)))
    }

    func testPhotoAndTitleDurationsAreFree() {
        var project = EditorProject(title: "P")
        project.clips = [.photo(.file("/tmp/p.jpg"), duration: t(3)), .titleClip(EditorTitle(text: "Hi"), duration: t(2))]
        project.rippleTrimEnd(project.clips[0].id, by: t(10))
        XCTAssertEqual(project.clips[0].timelineDuration, t(13))
        project.rippleTrimStart(project.clips[1].id, by: t(-1))
        XCTAssertEqual(project.clips[1].timelineDuration, t(3))
        XCTAssertEqual(project.duration, t(16))
    }

    // MARK: Blade, slip, speed, freeze

    func testSplitAtPlayhead() throws {
        var project = threeClips()
        var b = project.clips[1]
        b.audio.fadeIn = t(0.5)
        b.audio.fadeOut = t(0.5)
        b.audio.keyframes = [EditorVolumeKeyframe(time: .zero, gain: 1), EditorVolumeKeyframe(time: t(2), gain: 0)]
        b.transitionToNext = EditorTransition(kind: .crossDissolve, duration: t(0.5))
        project.clips[1] = b
        project.connect(video("early", 0, 1), at: t(4.5))
        project.connect(video("late", 0, 1), at: t(6))
        project.addMarker(at: t(6.2))

        let second = try project.split(at: t(5))
        XCTAssertEqual(project.clips.count, 4)
        XCTAssertEqual(project.clips[1].sourceRange, EditorTimeRange(start: .zero, end: t(1)))
        XCTAssertEqual(project.clips[2].sourceRange, EditorTimeRange(start: t(1), end: t(3)))
        XCTAssertEqual(project.clips[2].id, second)
        XCTAssertNil(project.clips[1].transitionToNext, "the transition stays at the old end")
        XCTAssertNotNil(project.clips[2].transitionToNext)
        XCTAssertEqual(project.clips[1].audio.fadeOut, .zero)
        XCTAssertEqual(project.clips[2].audio.fadeIn, .zero)
        XCTAssertEqual(project.clips[1].audio.level(at: t(1)), 0.5, accuracy: 1e-9, "keyframed level kept at the cut")
        XCTAssertEqual(project.clips[2].audio.level(at: .zero), 0.5, accuracy: 1e-9)
        XCTAssertEqual(project.clips[2].audio.level(at: t(1)), 0, accuracy: 1e-9)
        XCTAssertEqual(project.connected[0].anchor.clipID, project.clips[1].id)
        XCTAssertEqual(project.connected[1].anchor, EditorAnchor(clipID: second, offset: t(1)))
        XCTAssertEqual(project.markers[0].anchor.clipID, second)
        XCTAssertEqual(project.duration - t(0), t(12) - t(0.5), "only the transition shortens it")

        XCTAssertThrowsError(try project.split(at: t(5) + EditorTime(ticks: 10)), "too close to the cut")
        XCTAssertThrowsError(try project.split(at: t(50)))
    }

    func testSplitReversedAndAtSpeed() {
        var clip = video("r", 2, 6)
        clip.reversed = true
        let (first, second) = EditorProject.splitting(clip, atLocal: t(1))
        XCTAssertEqual(first.sourceRange, EditorTimeRange(start: t(5), end: t(6)))
        XCTAssertEqual(second.sourceRange, EditorTimeRange(start: t(2), end: t(5)))
        var fast = video("f", 0, 8)
        fast.speed = 4
        let (a, b) = EditorProject.splitting(fast, atLocal: t(0.5))
        XCTAssertEqual(a.sourceRange, EditorTimeRange(start: .zero, end: t(2)))
        XCTAssertEqual(b.timelineDuration, t(1.5))
    }

    func testSlipKeepsTheTimelineAndStaysInsideTheMedia() throws {
        var project = threeClips()
        let a = project.clips[0].id
        XCTAssertEqual(try project.slip(a, by: t(1)), t(1))
        XCTAssertEqual(project.clips[0].sourceRange, EditorTimeRange(start: t(3), end: t(7)))
        XCTAssertEqual(try project.slip(a, by: t(100)), t(13))
        XCTAssertEqual(project.clips[0].sourceRange.end, t(20))
        XCTAssertEqual(try project.slip(a, by: t(-100)), -t(16))
        XCTAssertEqual(project.clips[0].sourceRange.start, .zero)
        XCTAssertEqual(project.duration, t(12))
        project.clips.append(.photo(.file("/tmp/p.jpg"), duration: t(2)))
        XCTAssertThrowsError(try project.slip(project.clips[3].id, by: t(1)))
    }

    func testSpeedIsClamped() {
        var project = threeClips()
        project.setSpeed(project.clips[0].id, 50)
        XCTAssertEqual(project.clips[0].speed, 10)
        project.setSpeed(project.clips[0].id, 0.01)
        XCTAssertEqual(project.clips[0].speed, 0.1)
        XCTAssertEqual(project.clips[0].timelineDuration, t(40))
    }

    func testFreezeFrame() throws {
        var project = threeClips()
        let id = try project.insertFreezeFrame(at: t(5), duration: t(2))
        XCTAssertEqual(project.clips.map(\.kind), [.video, .video, .freezeFrame, .video, .video])
        XCTAssertEqual(project.clips[2].id, id)
        XCTAssertEqual(project.clips[2].sourceRange.start, t(1), "the frame shown at the playhead")
        XCTAssertEqual(project.duration, t(14))
        XCTAssertFalse(project.clips[2].playsOwnAudio)
    }

    // MARK: Ranges, snapping, markers

    func testRippleDeleteOfARange() {
        var project = threeClips()
        let summary = project.rippleDelete(range: EditorTimeRange(start: t(3), end: t(8)))
        XCTAssertEqual(summary.clips, 3, "the tail of a, all of b and the head of c")
        XCTAssertEqual(project.clips.map(\.name), ["a", "c"])
        XCTAssertEqual(project.clips[0].sourceRange, EditorTimeRange(start: t(2), end: t(5)))
        XCTAssertEqual(project.clips[1].sourceRange, EditorTimeRange(start: t(6), end: t(10)))
        XCTAssertEqual(project.duration, t(7))
        XCTAssertEqual(project.clipIDs(in: EditorTimeRange(start: t(2), end: t(4))).count, 2)
    }

    func testSnapping() {
        var project = threeClips()
        project.addMarker(at: t(9))
        let points = project.snapPoints(extra: [t(5.5)])
        XCTAssertEqual(points, [.zero, t(4), t(5.5), t(7), t(9), t(12)])
        let near = EditorSnapping.snap(t(4.1), to: points, tolerance: t(0.2))
        XCTAssertEqual(near.time, t(4))
        XCTAssertTrue(near.snapped)
        let far = EditorSnapping.snap(t(4.5), to: points, tolerance: t(0.2))
        XCTAssertFalse(far.snapped)
        XCTAssertEqual(far.time, t(4.5))
        // A dragged 2 s range whose end is near 7 snaps by its end.
        let range = EditorSnapping.snapRange(EditorTimeRange(start: t(5.05 - 0.2), duration: t(2)), to: [t(7)], tolerance: t(0.3))
        XCTAssertEqual(range.start, t(5))
        XCTAssertTrue(range.snapped)
        // Excluding a connected item removes its edges.
        let item = project.connect(video("x", 0, 1), at: t(1))
        XCTAssertTrue(project.snapPoints().contains(t(2)))
        XCTAssertFalse(project.snapPoints(excluding: [item]).contains(t(2)))
    }

    func testZoomMaths() {
        var zoom = EditorTimelineZoom(pointsPerSecond: 100)
        XCTAssertEqual(zoom.x(for: t(2)), 200)
        XCTAssertEqual(zoom.time(forX: 50), t(0.5))
        zoom.zoom(by: 1000)
        XCTAssertEqual(zoom.pointsPerSecond, EditorTimelineZoom.maximum)
        zoom.zoom(by: 0)
        XCTAssertEqual(zoom.pointsPerSecond, EditorTimelineZoom.minimum)
        XCTAssertEqual(EditorTimelineZoom.fitting(t(10), width: 500).pointsPerSecond, 50)
        XCTAssertEqual(EditorTimelineZoom(pointsPerSecond: 100).snapTolerance, t(0.1))
    }

    func testMarkers() {
        var project = threeClips()
        let id = project.addMarker(at: t(5), name: "Cut here", kind: .toDo)
        XCTAssertEqual(project.markers[0].anchor, EditorAnchor(clipID: project.clips[1].id, offset: t(1)))
        project.rippleTrimStart(project.clips[0].id, by: t(1))
        XCTAssertEqual(project.sortedMarkers().first?.time, t(4), "a marker moves with its clip")
        project.moveMarker(id, to: t(10))
        XCTAssertEqual(project.sortedMarkers().first?.time, t(10))
        XCTAssertEqual(project.markers[0].anchor.clipID, project.clips[2].id)
        project.removeMarker(id)
        XCTAssertTrue(project.markers.isEmpty)
    }

    // MARK: Connected and audio items

    func testConnectedLanesAndMoves() throws {
        var project = threeClips()
        let one = project.connect(video("one", 0, 2), at: t(1))
        let two = project.connect(video("two", 0, 2), at: t(2))
        let three = project.connect(video("three", 0, 1), at: t(5))
        XCTAssertEqual(project.connected.map(\.lane), [1, 2, 1], "overlapping items stack; free time reuses lane 1")
        project.moveConnected(two, to: t(8), lane: 1)
        XCTAssertEqual(project.connected[1].lane, 1)
        XCTAssertEqual(project.range(ofConnected: project.connected[1], in: project.layout).start, t(8))
        XCTAssertEqual(project.connected[1].anchor.clipID, project.clips[2].id)

        XCTAssertEqual(project.trimConnectedStart(one, by: t(0.5)), t(0.5))
        XCTAssertEqual(project.range(ofConnected: project.connected[0], in: project.layout), EditorTimeRange(start: t(1.5), duration: t(1.5)))
        XCTAssertEqual(project.trimConnectedEnd(one, by: t(1)), t(1))
        let split = try project.splitConnected(three, at: t(5.5))
        XCTAssertEqual(project.connected.count, 4)
        XCTAssertEqual(project.range(ofConnected: project.connected.first { $0.id == split }!, in: project.layout).start, t(5.5))
        XCTAssertEqual(project.removeConnected([one, split]), 2)
    }

    func testAudioItemsAndDetach() {
        var project = threeClips()
        let music = project.addAudio(EditorAudioItem(role: .music, media: .file("/tmp/m.m4a"), sourceRange: EditorTimeRange(start: .zero, duration: t(30)),
                                                     mediaDuration: t(30), anchor: .absolute(.zero)), at: .zero, anchored: false)
        XCTAssertEqual(project.audio[0].anchor, .absolute(.zero))
        project.trimAudioStart(music, by: t(2))
        XCTAssertEqual(project.audio[0].sourceRange.start, t(2))
        XCTAssertEqual(project.range(ofAudio: project.audio[0], in: project.layout).start, t(2))
        project.trimAudioEnd(music, by: t(5))
        XCTAssertEqual(project.audio[0].sourceRange.end, t(30), "limited by the music's length")
        project.moveAudio(music, to: t(1))
        XCTAssertEqual(project.range(ofAudio: project.audio[0], in: project.layout).start, t(1))

        let b = project.clips[1].id
        project.setSpeed(b, 2)
        let detached = project.detachAudio(b)
        XCTAssertNotNil(detached)
        XCTAssertTrue(project.clips[1].audio.detached)
        XCTAssertFalse(project.clips[1].playsOwnAudio)
        let item = project.audio.first { $0.id == detached }!
        XCTAssertEqual(item.role, .detached)
        XCTAssertEqual(item.speed, 2)
        XCTAssertEqual(item.timelineDuration, project.clips[1].timelineDuration)
        XCTAssertNil(project.detachAudio(b), "only once")
        XCTAssertEqual(project.removeAudio([music]), 1)
    }

    func testPasteAttributes() {
        var project = threeClips()
        var source = project.clips[0]
        source.color.saturation = 0
        source.transform.scale = 1.3
        source.audio.volume = 0.2
        source.speed = 0.5
        source.transform.keyframes = [EditorTransformKeyframe(time: .zero), EditorTransformKeyframe(time: t(10), scale: 2)]
        project.pasteAttributes(from: source, to: [project.clips[1].id], [.color, .transform])
        XCTAssertEqual(project.clips[1].color.saturation, 0)
        XCTAssertEqual(project.clips[1].transform.scale, 1.3)
        XCTAssertEqual(project.clips[1].transform.keyframes.count, 1, "keyframes past the clip's end are dropped")
        XCTAssertEqual(project.clips[1].audio.volume, 1, "audio not chosen")
        project.pasteAttributes(from: source, to: [project.clips[2].id], .all)
        XCTAssertEqual(project.clips[2].audio.volume, 0.2)
        XCTAssertEqual(project.clips[2].speed, 0.5)
    }

    func testAudioGainFadesKeyframesAndMute() {
        var audio = EditorClipAudio()
        audio.fadeIn = t(1)
        audio.fadeOut = t(2)
        audio.keyframes = [EditorVolumeKeyframe(time: t(4), gain: 1), EditorVolumeKeyframe(time: t(6), gain: 0.5)]
        XCTAssertEqual(audio.gain(at: .zero, duration: t(10)), 0)
        XCTAssertEqual(audio.gain(at: t(0.5), duration: t(10)), 0.5, accuracy: 1e-9)
        XCTAssertEqual(audio.gain(at: t(5), duration: t(10)), 0.75, accuracy: 1e-9)
        XCTAssertEqual(audio.gain(at: t(9), duration: t(10)), 0.25, accuracy: 1e-9)
        audio.normalizeGain = 0.5
        XCTAssertEqual(audio.gain(at: t(2), duration: t(10)), 0.5, accuracy: 1e-9)
        audio.muted = true
        XCTAssertEqual(audio.gain(at: t(5), duration: t(10)), 0)
    }

    func testTransformKeyframesEase() {
        var transform = EditorTransform()
        transform.keyframes = [EditorTransformKeyframe(time: .zero, scale: 1), EditorTransformKeyframe(time: t(2), scale: 2, positionX: 0.2)]
        XCTAssertEqual(transform.state(at: t(-1)).scale, 1)
        XCTAssertEqual(transform.state(at: t(1)).scale, 1.5, accuracy: 1e-9)
        XCTAssertLessThan(transform.state(at: t(0.5)).scale, 1.25, "eased")
        XCTAssertEqual(transform.state(at: t(3)).positionX, 0.2)
        XCTAssertFalse(transform.isIdentity)
    }

    func testNormalizedKeepsValuesInRange() {
        var project = threeClips()
        project.clips[0].speed = 100
        project.clips[0].audio.volume = 5
        project.clips[0].transform.quarterTurns = -1
        project.clips[0].sourceRange = EditorTimeRange(start: t(18), duration: t(5))
        let fixed = project.normalized()
        XCTAssertEqual(fixed.clips[0].speed, 10)
        XCTAssertEqual(fixed.clips[0].audio.volume, 1)
        XCTAssertEqual(fixed.clips[0].transform.quarterTurns, 3)
        XCTAssertEqual(fixed.clips[0].sourceRange, EditorTimeRange(start: t(15), end: t(20)))
    }
}
