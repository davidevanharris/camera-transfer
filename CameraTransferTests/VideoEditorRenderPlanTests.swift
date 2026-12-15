import XCTest
@testable import CameraTransfer

/// The render plan (pure): track layout, segments, transitions, overlays, sound envelopes and ducking.
final class VideoEditorRenderPlanTests: XCTestCase {
    private func t(_ seconds: Double) -> EditorTime { EditorTime(seconds: seconds) }

    private func video(_ name: String, _ start: Double, _ end: Double) -> EditorClip {
        .video(.file("/tmp/\(name).mov"), range: EditorTimeRange(start: t(start), end: t(end)), mediaDuration: t(30), name: name)
    }

    private func project(_ clips: [EditorClip]) -> EditorProject {
        var project = EditorProject(title: "Plan")
        project.clips = clips
        for clip in clips where clip.kind == .video {
            var info = EditorMediaInfo(duration: t(30), naturalWidth: 1920, naturalHeight: 1080)
            info.hasAudio = true
            info.frameRate = 25
            project.analysis.media[clip.media.cacheKey] = info
        }
        return project
    }

    private func assertContiguous(_ plan: EditorRenderPlan, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(plan.segments.first?.range.start, .zero, file: file, line: line)
        XCTAssertEqual(plan.segments.last?.range.end, plan.duration, file: file, line: line)
        for index in plan.segments.indices.dropFirst() {
            XCTAssertEqual(plan.segments[index].range.start, plan.segments[index - 1].range.end, "no gap or overlap", file: file, line: line)
        }
    }

    func testStorylineAlternatesTracksAndMakesTransitionSegments() {
        var a = video("a", 0, 4)
        a.transitionToNext = EditorTransition(kind: .crossDissolve, duration: t(1))
        let plan = EditorRenderPlanner.plan(project([a, video("b", 0, 3), video("c", 0, 2)]))
        XCTAssertEqual(plan.duration, t(8))
        let slots = plan.videoPlacements.map(\.slot)
        XCTAssertEqual(slots, [.base, .primaryA, .primaryB, .primaryA])
        XCTAssertEqual(plan.videoPlacements[0].timelineRange, EditorTimeRange(start: .zero, duration: t(8)), "the base track covers everything")
        XCTAssertEqual(plan.videoPlacements[2].timelineRange, EditorTimeRange(start: t(3), duration: t(3)))
        assertContiguous(plan)
        XCTAssertEqual(plan.segments.count, 4)
        guard case .transition(let transition) = plan.segments[1].primary else { return XCTFail("\(plan.segments[1].primary)") }
        XCTAssertEqual(transition.range, EditorTimeRange(start: t(3), duration: t(1)))
        XCTAssertEqual(transition.outgoing.clip.name, "a")
        XCTAssertEqual(transition.incoming.clip.name, "b")
        XCTAssertEqual(transition.progress(at: t(3.5)), 0.5, accuracy: 1e-9)
        XCTAssertEqual(Set(plan.segments[1].requiredSlots), [.primaryA, .primaryB])
        // Sound: crossfade over the overlap.
        let outgoing = plan.audioPlacements.first { $0.placement.itemID == a.id }!
        XCTAssertEqual(outgoing.placement.slot, .primaryAudioA)
        XCTAssertEqual(outgoing.envelope.value(at: t(3)), 1, accuracy: 1e-9)
        XCTAssertEqual(outgoing.envelope.value(at: t(3.5)), 0.5, accuracy: 1e-9)
        XCTAssertEqual(outgoing.envelope.value(at: t(4)), 0, accuracy: 1e-9)
    }

    func testSpeedFreezePhotoTitleAndGap() {
        var fast = video("fast", 0, 8)
        fast.speed = 4
        var freeze = EditorClip(kind: .freezeFrame, media: .file("/tmp/fast.mov"), sourceRange: EditorTimeRange(start: t(3), duration: t(2)),
                                mediaDuration: t(30), hasAudio: false)
        freeze.name = "freeze"
        let photo = EditorClip.photo(.file("/tmp/p.jpg"), duration: t(2))
        let title = EditorClip.titleClip(EditorTitle(text: "Hello"), duration: t(1))
        let gap = EditorClip.gap(duration: t(1))
        let plan = EditorRenderPlanner.plan(project([fast, freeze, photo, title, gap]))
        XCTAssertEqual(plan.duration, t(8))
        let fastPlacement = plan.videoPlacements.first { $0.itemID == fast.id }!
        XCTAssertEqual(fastPlacement.sourceRange.duration, t(8))
        XCTAssertEqual(fastPlacement.timelineRange.duration, t(2))
        let freezePlacement = plan.videoPlacements.first { $0.itemID == freeze.id }!
        XCTAssertEqual(freezePlacement.sourceRange, EditorTimeRange(start: t(3), duration: t(1.0 / 25)), "one source frame, held")
        XCTAssertEqual(freezePlacement.timelineRange.duration, t(2))
        XCTAssertEqual(plan.stills, [.file("/tmp/p.jpg")])
        XCTAssertNil(plan.videoPlacements.first { $0.itemID == photo.id }, "photos are drawn by the compositor, not inserted")
        XCTAssertEqual(plan.audioPlacements.count, 1, "only the fast clip plays sound")
        let kinds = plan.segments.map { segment -> String in
            guard case .single(let layer) = segment.primary else { return "?" }
            switch layer.source {
            case .track: return "track"
            case .still: return "still"
            case .title: return "title"
            case .black: return "black"
            }
        }
        XCTAssertEqual(kinds, ["track", "track", "still", "title", "black"])
        assertContiguous(plan)
    }

    func testOverlaysArePackedAndOrderedByLane() {
        var p = project([video("a", 0, 10)])
        let one = p.connect(video("one", 0, 4), at: t(1))
        let two = p.connect(EditorClip.titleClip(EditorTitle(text: "T", style: .lowerThird), duration: t(2)), at: t(2))
        let three = p.connect(video("three", 0, 2), at: t(6))
        p.connected[0].clip.audio.muted = true
        let plan = EditorRenderPlanner.plan(p)
        let overlayVideo = plan.videoPlacements.filter { if case .overlay = $0.slot { return true } else { return false } }
        XCTAssertEqual(overlayVideo.map(\.slot), [.overlay(0), .overlay(0)], "the two video overlays do not overlap: one track")
        let segment = plan.segments.first { $0.range.contains(t(2.5)) }!
        XCTAssertEqual(segment.overlays.map(\.itemID), [one, two], "lane 1 under lane 2")
        XCTAssertTrue(plan.segments.first { $0.range.contains(t(6.5)) }!.overlays.map(\.itemID) == [three])
        XCTAssertNil(plan.audioPlacements.first { $0.placement.itemID == one }, "muted overlay sound is left out")
        XCTAssertNotNil(plan.audioPlacements.first { $0.placement.itemID == three })
        assertContiguous(plan)
    }

    func testConnectedItemPastTheEndIsCut() {
        var p = project([video("a", 0, 3)])
        let id = p.connect(video("long", 0, 5), at: t(2))
        let plan = EditorRenderPlanner.plan(p)
        let placement = plan.videoPlacements.first { $0.itemID == id }!
        XCTAssertEqual(placement.timelineRange, EditorTimeRange(start: t(2), end: t(3)))
        XCTAssertEqual(placement.sourceRange, EditorTimeRange(start: .zero, end: t(1)))
    }

    func testReversedClipsWaitForTheirCopy() {
        var a = video("a", 2, 6)
        a.reversed = true
        let p = project([a])
        let waiting = EditorRenderPlanner.plan(p)
        XCTAssertEqual(waiting.reversedPending, [a.id])
        XCTAssertFalse(waiting.videoPlacements[1].reversed)
        XCTAssertTrue(waiting.audioPlacements.isEmpty, "backwards clips are silent")
        let ready = EditorRenderPlanner.plan(p, options: EditorRenderOptions(captions: false, reversedAvailable: [a.media.cacheKey]))
        XCTAssertTrue(ready.reversedPending.isEmpty)
        XCTAssertTrue(ready.videoPlacements[1].reversed)
        XCTAssertEqual(EditorReversed.reversedRange(EditorTimeRange(start: t(2), end: t(6)), mediaDuration: t(30)),
                       EditorTimeRange(start: t(24), end: t(28)))
    }

    func testCaptionsAddSegmentsOnlyWhenDrawn() {
        var p = project([video("a", 0, 6)])
        p.captions.segments = [EditorCaption(anchor: EditorAnchor(clipID: p.clips[0].id, offset: t(1)), duration: t(2), text: "Hello there")]
        XCTAssertEqual(EditorRenderPlanner.plan(p).segments.count, 1)
        let drawn = EditorRenderPlanner.plan(p, options: EditorRenderOptions(captions: true))
        XCTAssertEqual(drawn.segments.count, 3)
        XCTAssertEqual(drawn.segments[1].captions.map(\.text), ["Hello there"])
        assertContiguous(drawn)
    }

    func testClipEnvelopeFadesAndVolume() {
        var settings = EditorClipAudio()
        settings.volume = 0.8
        settings.fadeIn = t(1)
        settings.fadeOut = t(1)
        let envelope = EditorRenderPlanner.clipEnvelope(settings, start: t(10), duration: t(4), crossfadeIn: .zero, crossfadeOut: .zero)
        XCTAssertEqual(envelope.points.map(\.time), [t(10), t(11), t(13), t(14)])
        XCTAssertEqual(envelope.value(at: t(10.5)), 0.4, accuracy: 1e-9)
        XCTAssertEqual(envelope.value(at: t(12)), 0.8, accuracy: 1e-9)
        XCTAssertEqual(envelope.ramps.count, 3)
    }

    func testDuckingEnvelope() {
        let settings = EditorDucking(duckedGain: 0.25, attack: t(0.5), release: t(1), holdGap: t(0.8))
        let speech = [EditorTimeRange(start: t(2), end: t(3)), EditorTimeRange(start: t(3.5), end: t(4)), EditorTimeRange(start: t(8), end: t(9))]
        let envelope = EditorDuckingPlanner.envelope(speech: speech, over: EditorTimeRange(start: .zero, end: t(12)), settings: settings)
        XCTAssertEqual(envelope.value(at: t(1)), 1, accuracy: 1e-9)
        XCTAssertEqual(envelope.value(at: t(1.75)), 0.625, accuracy: 1e-9, "half-way down the attack")
        XCTAssertEqual(envelope.value(at: t(3.25)), 0.25, accuracy: 1e-9, "a short pause stays ducked")
        XCTAssertEqual(envelope.value(at: t(4.5)), 0.625, accuracy: 1e-9, "half-way up the release")
        XCTAssertEqual(envelope.value(at: t(6)), 1, accuracy: 1e-9)
        XCTAssertEqual(envelope.value(at: t(8.5)), 0.25, accuracy: 1e-9)
        XCTAssertEqual(envelope.value(at: t(12)), 1, accuracy: 1e-9)
        XCTAssertEqual(EditorDuckingPlanner.merge(speech, gap: t(0.8)).count, 2)
    }

    func testMusicDucksUnderSpeechAndVoiceOver() {
        var p = project([video("talk", 10, 20)])
        p.analysis.speech[p.clips[0].media.cacheKey] = [EditorTimeRange(start: t(12), end: t(14))]
        p.addAudio(EditorAudioItem(role: .music, media: .file("/tmp/m.m4a"), sourceRange: EditorTimeRange(start: .zero, duration: t(30)),
                                   anchor: .absolute(.zero), duckUnderSpeech: true), at: .zero, anchored: false)
        p.addAudio(EditorAudioItem(role: .voiceOver, media: .file("/tmp/vo.m4a"), sourceRange: EditorTimeRange(start: .zero, duration: t(1)),
                                   anchor: .absolute(.zero)), at: t(7))
        let speech = EditorRenderPlanner.speechOnTimeline(p, layout: p.layout)
        XCTAssertEqual(speech, [EditorTimeRange(start: t(2), end: t(4)), EditorTimeRange(start: t(7), end: t(8))])
        let plan = EditorRenderPlanner.plan(p)
        let music = plan.audioPlacements.first { $0.placement.slot == .audioLane(0) }!
        XCTAssertEqual(music.placement.timelineRange, EditorTimeRange(start: .zero, duration: t(10)), "cut at the end of the project")
        XCTAssertEqual(music.envelope.value(at: t(3)), 0.25, accuracy: 1e-9)
        XCTAssertEqual(music.envelope.value(at: t(7.5)), 0.25, accuracy: 1e-9)
        XCTAssertEqual(music.envelope.value(at: t(5.5)), 1, accuracy: 1e-9)
        XCTAssertEqual(plan.audioSlots, [.primaryAudioA, .audioLane(0), .audioLane(1)])
    }

    func testIntervalPartitioning() {
        var ends: [EditorTime] = []
        XCTAssertEqual(EditorRenderPlanner.firstFree(&ends, start: .zero, end: t(5)), 0)
        XCTAssertEqual(EditorRenderPlanner.firstFree(&ends, start: t(1), end: t(2)), 1)
        XCTAssertEqual(EditorRenderPlanner.firstFree(&ends, start: t(2), end: t(3)), 1)
        XCTAssertEqual(EditorRenderPlanner.firstFree(&ends, start: t(5), end: t(6)), 0)
    }

    func testPreviewSizes() {
        XCTAssertEqual(EditorCompositionBuilder.previewSize(for: CGSize(width: 3840, height: 2160)), CGSize(width: 1280, height: 720))
        XCTAssertEqual(EditorCompositionBuilder.previewSize(for: CGSize(width: 1080, height: 1920)), CGSize(width: 720, height: 1280))
        XCTAssertEqual(EditorCompositionBuilder.previewSize(for: CGSize(width: 641, height: 359)), CGSize(width: 642, height: 360))
    }
}
