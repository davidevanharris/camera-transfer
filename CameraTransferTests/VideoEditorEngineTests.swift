import XCTest
import AVFoundation
import CoreImage
@testable import CameraTransfer

/// The picture: Core Image rendering (transitions, colour, keying, fitting, titles) checked pixel by pixel.
final class VideoEditorRendererTests: XCTestCase {
    private let context = CIContext()
    private let size = CGSize(width: 100, height: 100)

    private func px(_ image: CIImage, _ x: CGFloat, _ y: CGFloat) -> (r: Int, g: Int, b: Int, a: Int) {
        VideoEditorTestMedia.pixel(image, x: x, y: y, context: context)
    }

    func testTransitions() {
        let red = VideoEditorTestMedia.solid(1, 0, 0), blue = VideoEditorTestMedia.solid(0, 0, 1)
        let mid = EditorFrameRenderer.transition(from: red, to: blue, kind: .crossDissolve, progress: 0.5, size: size)
        let m = px(mid, 50, 50)
        XCTAssertGreaterThan(m.r, 90)
        XCTAssertGreaterThan(m.b, 90)
        XCTAssertLessThan(abs(m.r - m.b), 12, "an even mix half-way")
        XCTAssertGreaterThan(px(EditorFrameRenderer.transition(from: red, to: blue, kind: .crossDissolve, progress: 0, size: size), 50, 50).r, 240)

        let black = px(EditorFrameRenderer.transition(from: red, to: blue, kind: .fadeThroughBlack, progress: 0.5, size: size), 50, 50)
        XCTAssertLessThan(black.r + black.g + black.b, 10, "black in the middle of Fade Through Black")

        let wipe = EditorFrameRenderer.transition(from: red, to: blue, kind: .wipeRight, progress: 0.5, size: size)
        XCTAssertGreaterThan(px(wipe, 10, 50).b, 240, "the new clip comes in from the left")
        XCTAssertGreaterThan(px(wipe, 90, 50).r, 240)
        let up = EditorFrameRenderer.transition(from: red, to: blue, kind: .wipeUp, progress: 0.25, size: size)
        XCTAssertGreaterThan(px(up, 50, 10).b, 240, "Core Image y is up: the bottom shows first")
        XCTAssertGreaterThan(px(up, 50, 90).r, 240)

        let slide = EditorFrameRenderer.transition(from: red, to: blue, kind: .slideLeft, progress: 0.5, size: size)
        XCTAssertGreaterThan(px(slide, 25, 50).r, 240)
        XCTAssertGreaterThan(px(slide, 75, 50).b, 240, "the new clip slides in from the right")
    }

    func testColourAdjustments() {
        let grey = VideoEditorTestMedia.solid(0.4, 0.4, 0.4)
        var warm = EditorColor()
        warm.temperature = 1
        let w = px(EditorFrameRenderer.colorAdjusted(grey, warm, cubes: nil), 50, 50)
        XCTAssertGreaterThan(w.r, w.b + 10, "warmer means more red than blue: \(w)")
        var cool = EditorColor()
        cool.temperature = -1
        let c = px(EditorFrameRenderer.colorAdjusted(grey, cool, cubes: nil), 50, 50)
        XCTAssertGreaterThan(c.b, c.r + 10, "cooler means more blue: \(c)")

        var brighter = EditorColor()
        brighter.exposure = 1
        XCTAssertGreaterThan(px(EditorFrameRenderer.colorAdjusted(grey, brighter, cubes: nil), 50, 50).g, px(grey, 50, 50).g + 20)

        var mono = EditorColor()
        mono.saturation = 0
        let m = px(EditorFrameRenderer.colorAdjusted(VideoEditorTestMedia.solid(1, 0, 0), mono, cubes: nil), 50, 50)
        XCTAssertLessThan(abs(m.r - m.g), 4)

        var curve = EditorColor()
        curve.curve = [0, 0.1, 0.2, 0.3, 0.4]
        XCTAssertLessThan(px(EditorFrameRenderer.colorAdjusted(VideoEditorTestMedia.solid(1, 1, 1), curve, cubes: nil), 50, 50).r, 200)

        let renderer = EditorFrameRenderer()
        for look in EditorLook.allCases where look != .none {
            var color = EditorColor()
            color.look = look
            let out = px(EditorFrameRenderer.colorAdjusted(VideoEditorTestMedia.solid(0.2, 0.6, 0.3), color, cubes: renderer), 50, 50)
            XCTAssertEqual(out.a, 255, "\(look) keeps the picture opaque")
        }
        var half = EditorColor()
        half.look = .mono
        half.lookAmount = 0.5
        let mixed = px(EditorFrameRenderer.colorAdjusted(VideoEditorTestMedia.solid(1, 0, 0), half, cubes: renderer), 50, 50)
        XCTAssertGreaterThan(mixed.r, mixed.g + 30, "half a look keeps some colour")
        XCTAssertTrue(EditorColor().isNeutral)
    }

    func testChromaKeyRemovesGreenOnly() {
        let renderer = EditorFrameRenderer()
        let key = EditorChromaKey()
        XCTAssertLessThan(px(renderer.chromaKeyed(VideoEditorTestMedia.solid(0.1, 0.9, 0.15), key), 50, 50).a, 20)
        XCTAssertGreaterThan(px(renderer.chromaKeyed(VideoEditorTestMedia.solid(0.9, 0.2, 0.2), key), 50, 50).a, 240)
        XCTAssertGreaterThan(px(renderer.chromaKeyed(VideoEditorTestMedia.solid(0.5, 0.5, 0.5), key), 50, 50).a, 240, "grey is never keyed")
        XCTAssertEqual(EditorColorCubes.keyAlpha(r: 0, g: 1, b: 0, key: key), 0)
        XCTAssertEqual(EditorColorCubes.keyAlpha(r: 0, g: 0, b: 1, key: key), 1)
        var blue = EditorChromaKey()
        blue.hue = 240
        XCTAssertEqual(EditorColorCubes.keyAlpha(r: 0, g: 0, b: 1, key: blue), 0)
    }

    func testFitFillCropAndTransform() {
        let wide = VideoEditorTestMedia.solid(0, 1, 0, size: CGSize(width: 200, height: 100))
        var clip = EditorClip.photo(.file("/tmp/x.png"), duration: EditorTime(seconds: 2))
        clip.transform.fill = false
        let fitted = EditorFrameRenderer.place(wide, clip: clip, compositing: nil, local: .zero, size: size, cubes: nil)
        XCTAssertEqual(fitted.extent.integral, CGRect(x: 0, y: 25, width: 100, height: 50))
        clip.transform.fill = true
        XCTAssertEqual(EditorFrameRenderer.place(wide, clip: clip, compositing: nil, local: .zero, size: size, cubes: nil).extent.integral,
                       CGRect(x: 0, y: 0, width: 100, height: 100), "fill crops to the frame")
        clip.transform.fill = false
        clip.transform.quarterTurns = 1
        XCTAssertEqual(EditorFrameRenderer.place(wide, clip: clip, compositing: nil, local: .zero, size: size, cubes: nil).extent.integral,
                       CGRect(x: 25, y: 0, width: 50, height: 100), "turned to portrait")
        clip.transform.quarterTurns = 0
        clip.transform.crop = EditorRect(x: 0, y: 0, width: 0.5, height: 1)
        XCTAssertEqual(EditorFrameRenderer.place(wide, clip: clip, compositing: nil, local: .zero, size: size, cubes: nil).extent.integral,
                       CGRect(x: 0, y: 0, width: 100, height: 100), "a square crop fills the square frame")
        // Picture in picture: half size, moved right; connected items may leave the frame.
        var pip = EditorClip.photo(.file("/tmp/x.png"), duration: EditorTime(seconds: 2))
        pip.transform.scale = 0.5
        pip.transform.positionX = 0.25
        pip.transform.positionY = 0.25
        let placed = EditorFrameRenderer.place(VideoEditorTestMedia.solid(1, 1, 1), clip: pip, compositing: EditorCompositing(), local: .zero, size: size, cubes: nil)
        XCTAssertEqual(placed.extent.integral, CGRect(x: 50, y: 0, width: 50, height: 50), "y down in the project is y up in Core Image")
        // Keyframes move it over time.
        pip.transform.keyframes = [EditorTransformKeyframe(time: .zero, scale: 0.5), EditorTransformKeyframe(time: EditorTime(seconds: 2), scale: 1)]
        XCTAssertEqual(EditorFrameRenderer.place(VideoEditorTestMedia.solid(1, 1, 1), clip: pip, compositing: EditorCompositing(),
                                                 local: EditorTime(seconds: 2), size: size, cubes: nil).extent.integral,
                       CGRect(x: 0, y: 0, width: 100, height: 100))
    }

    func testBlendAndOpacity() {
        let red = VideoEditorTestMedia.solid(1, 0, 0), white = VideoEditorTestMedia.solid(1, 1, 1)
        let half = px(EditorFrameRenderer.blend(VideoEditorTestMedia.solid(0, 0, 1), over: red, mode: .normal, opacity: 0.5), 50, 50)
        XCTAssertGreaterThan(half.r, 90)
        XCTAssertGreaterThan(half.b, 90)
        let multiplied = px(EditorFrameRenderer.blend(red, over: white, mode: .multiply, opacity: 1), 50, 50)
        XCTAssertGreaterThan(multiplied.r, 240)
        XCTAssertLessThan(multiplied.g, 15)
        XCTAssertEqual(px(EditorFrameRenderer.blend(red, over: white, mode: .screen, opacity: 0), 50, 50).g, 255, "no opacity, no change")
    }

    func testStabilisationMovesAndZooms() {
        let half = VideoEditorTestMedia.solid(1, 1, 1, size: CGSize(width: 50, height: 100))
            .composited(over: VideoEditorTestMedia.solid(0, 0, 0))
        let moved = EditorFrameRenderer.stabilized(half, correction: (x: 0.2, y: 0), zoom: 1)
        XCTAssertGreaterThan(px(moved, 65, 50).r, 240, "moved right by 20 %")
        XCTAssertEqual(moved.extent, half.extent, "never larger than the frame")
    }

    func testTitlesAndCaptions() {
        let frame = CGSize(width: 640, height: 360)
        let block = EditorTitleDrawing.block(for: EditorTitle(text: "Lake Tahoe", style: .lowerThird), size: frame)
        XCTAssertNotNil(block)
        XCTAssertLessThanOrEqual(block!.image.extent.width, frame.width * 0.9 + 1)
        XCTAssertEqual(block!.origin.x, frame.width * EditorTitleDrawing.safeMargin, accuracy: 0.5, "inside the title-safe area")
        XCTAssertNil(EditorTitleDrawing.block(for: EditorTitle(text: "  ", style: .centered), size: frame))
        let caption = EditorTitleDrawing.caption("Hello there", placement: .bottom, size: frame)
        XCTAssertNotNil(caption)
        XCTAssertLessThan(caption!.origin.y, frame.height / 3)

        var title = EditorTitle(text: "Fade", style: .centered)
        title.animationIn = .fade
        title.animationDuration = EditorTime(seconds: 1)
        let image = block!.image
        let start = EditorTitleDrawing.animated(image, origin: .zero, title: title, local: .zero, duration: EditorTime(seconds: 4), size: frame)
        let middle = EditorTitleDrawing.animated(image, origin: .zero, title: title, local: EditorTime(seconds: 2), duration: EditorTime(seconds: 4), size: frame)
        XCTAssertNotEqual(start, middle)
        let renderer = EditorFrameRenderer()
        XCTAssertNotNil(renderer.titleImage(title, local: EditorTime(seconds: 2), duration: EditorTime(seconds: 4), size: frame))
    }

    func testOrientationFromTransforms() {
        XCTAssertEqual(EditorMediaProbe.orientation(.identity), .up)
        XCTAssertEqual(EditorMediaProbe.orientation(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)), .right)
        XCTAssertEqual(EditorMediaProbe.orientation(CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 1920)), .left)
        XCTAssertEqual(EditorMediaProbe.orientation(CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 1920, ty: 1080)), .down)
        let info = EditorMediaInfo(duration: .zero, naturalWidth: 1920, naturalHeight: 1080, transform: [0, 1, -1, 0, 1080, 0])
        XCTAssertEqual(info.displaySize, CGSize(width: 1080, height: 1920))
        XCTAssertFalse(info.isLargerThanHD)
        XCTAssertTrue(EditorMediaInfo(duration: .zero, naturalWidth: 3840, naturalHeight: 2160).isLargerThanHD)
    }

    func testComposeDrawsOverlaysOverTheStoryline() {
        let renderer = EditorFrameRenderer()
        let ref = EditorMediaRef.file("/tmp/still.png")
        let cg = context.createCGImage(VideoEditorTestMedia.solid(1, 0, 0), from: CGRect(x: 0, y: 0, width: 100, height: 100))!
        renderer.setStill(cg, for: ref)
        XCTAssertTrue(renderer.hasStill(ref))
        var base = EditorClip.photo(ref, duration: EditorTime(seconds: 2))
        base.transform.fill = true
        let layer = EditorRenderLayer(itemID: base.id, source: .still(ref), start: .zero, duration: EditorTime(seconds: 2), clip: base)
        var pip = EditorClip.titleClip(EditorTitle(text: "Hi"), duration: EditorTime(seconds: 2))
        pip.transform.scale = 1
        let segment = EditorRenderSegment(range: EditorTimeRange(start: .zero, duration: EditorTime(seconds: 2)), primary: .single(layer),
                                          overlays: [], captions: [EditorCaptionLayer(text: "Caption", range: EditorTimeRange(start: .zero, duration: EditorTime(seconds: 2)), placement: .top)])
        let picture = renderer.compose(segment, at: EditorTime(seconds: 1), sources: [:], size: size)
        XCTAssertEqual(picture.extent, CGRect(origin: .zero, size: size))
        XCTAssertGreaterThan(px(picture, 50, 50).r, 240)
        let empty = EditorRenderSegment(range: segment.range, primary: .none, overlays: [], captions: [])
        XCTAssertLessThan(px(renderer.compose(empty, at: .zero, sources: [:], size: size), 50, 50).r, 5)
    }
}

/// AVFoundation: compositions built from tiny synthetic clips, played back as frames, and exported.
final class VideoEditorCompositionTests: XCTestCase {
    private static var folder: URL?
    private func t(_ seconds: Double) -> EditorTime { EditorTime(seconds: seconds) }

    override class func tearDown() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
        super.tearDown()
    }

    /// red.mov (2 s), blue.mov (2 s), half.mov (1 s red, 1 s green), yellow.png, tone.wav (1 s).
    private func media() async throws -> URL {
        if let folder = Self.folder { return folder }
        let folder = try VideoEditorTestMedia.folder()
        try await VideoEditorTestMedia.video(at: folder.appendingPathComponent("red.mov"), seconds: 2) { _ in (255, 0, 0) }
        try await VideoEditorTestMedia.video(at: folder.appendingPathComponent("blue.mov"), seconds: 2) { _ in (0, 0, 255) }
        try await VideoEditorTestMedia.video(at: folder.appendingPathComponent("half.mov"), seconds: 2) { $0 < 10 ? (255, 0, 0) : (0, 255, 0) }
        try VideoEditorTestMedia.png(at: folder.appendingPathComponent("yellow.png"), red: 1, green: 1, blue: 0)
        try VideoEditorTestMedia.tone(at: folder.appendingPathComponent("tone.wav"), seconds: 1)
        Self.folder = folder
        return folder
    }

    private func ref(_ folder: URL, _ name: String) -> EditorMediaRef { .file(folder.appendingPathComponent(name).path) }

    private func provider(_ folder: URL) -> EditorAssetProvider {
        EditorAssetProvider(resolver: EditorMediaResolver(documents: folder, projectMedia: folder, allowNetwork: false), useProxies: false)
    }

    private func probe(_ project: inout EditorProject, _ folder: URL) async throws {
        for media in project.referencedMedia where !media.cacheKey.hasSuffix(".png") {
            let asset = try await provider(folder).asset(for: media, reversed: false, preview: false)
            project.analysis.media[media.cacheKey] = try await EditorMediaProbe.info(asset)
        }
    }

    private func frame(_ built: EditorBuiltComposition, at seconds: Double) async throws -> (r: Int, g: Int, b: Int, a: Int) {
        let generator = built.imageGenerator(maximumSize: CGSize(width: 128, height: 96))
        let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        return VideoEditorTestMedia.pixel(image, x: image.width / 2, y: image.height / 2)
    }

    private func basicProject(_ folder: URL) async throws -> EditorProject {
        var project = EditorProject(title: "Synthetic")
        project.settings.renderWidth = 128
        project.settings.renderHeight = 96
        project.settings.frameRate = EditorFrameRate(10)
        var red = EditorClip.video(ref(folder, "red.mov"), range: EditorTimeRange(start: .zero, duration: t(2)), mediaDuration: t(2), hasAudio: false)
        red.transitionToNext = EditorTransition(kind: .crossDissolve, duration: t(0.6))
        let blue = EditorClip.video(ref(folder, "blue.mov"), range: EditorTimeRange(start: .zero, duration: t(2)), mediaDuration: t(2), hasAudio: false)
        var photo = EditorClip.photo(ref(folder, "yellow.png"), duration: t(1))
        photo.transform.fill = true
        project.clips = [red, blue, photo]
        try await probe(&project, folder)
        return project
    }

    func testMediaProbe() async throws {
        let folder = try await media()
        let info = try await EditorMediaProbe.info(AVURLAsset(url: folder.appendingPathComponent("red.mov")))
        XCTAssertEqual(info.duration.seconds, 2, accuracy: 0.05)
        XCTAssertEqual(info.naturalWidth, 128)
        XCTAssertEqual(info.frameRate, 10, accuracy: 0.5)
        XCTAssertEqual(info.codec, "H.264")
        XCTAssertFalse(info.hasAudio)
        XCTAssertFalse(info.isHDR)
        let tone = try await EditorMediaProbe.info(AVURLAsset(url: folder.appendingPathComponent("tone.wav")))
        XCTAssertTrue(tone.hasAudio)
        XCTAssertFalse(tone.hasVideo)
        let resolver = EditorMediaResolver(documents: folder, projectMedia: folder, allowNetwork: false)
        XCTAssertTrue(resolver.isStill(ref(folder, "yellow.png")))
        XCTAssertFalse(resolver.isStill(ref(folder, "red.mov")))
        XCTAssertEqual(resolver.fileURL(for: .appFile("a/b.mov"))?.path, folder.appendingPathComponent("a/b.mov").path)
        do {
            _ = try await resolver.asset(for: .projectFile("missing.mov"))
            XCTFail("missing media is reported")
        } catch let error as EditorMediaError {
            XCTAssertEqual(error, .missing("missing.mov"))
        }
    }

    func testCompositionLayoutAndFrames() async throws {
        let folder = try await media()
        let project = try await basicProject(folder)
        let plan = EditorRenderPlanner.plan(project)
        let built = try await EditorCompositionBuilder.build(plan, provider: provider(folder), preview: false)
        XCTAssertEqual(built.warnings, [])
        XCTAssertEqual(built.composition.duration.seconds, 4.4, accuracy: 0.02)
        let videoTracks = try await built.composition.loadTracks(withMediaType: .video)
        XCTAssertEqual(videoTracks.count, 3, "base, A and B")
        XCTAssertEqual(built.renderSize, CGSize(width: 128, height: 96))
        XCTAssertEqual(built.videoComposition.instructions.count, plan.segments.count)

        let red = try await frame(built, at: 0.5)
        XCTAssertGreaterThan(red.r, 200)
        XCTAssertLessThan(red.b, 60)
        let mix = try await frame(built, at: 1.7)
        XCTAssertGreaterThan(mix.r, 60, "half-way through the dissolve: \(mix)")
        XCTAssertGreaterThan(mix.b, 60)
        let blue = try await frame(built, at: 2.8)
        XCTAssertGreaterThan(blue.b, 200)
        XCTAssertLessThan(blue.r, 60)
        let yellow = try await frame(built, at: 4.0)
        XCTAssertGreaterThan(yellow.r, 200)
        XCTAssertGreaterThan(yellow.g, 200)
        XCTAssertLessThan(yellow.b, 80)
    }

    func testSpeedAndSoundTracks() async throws {
        let folder = try await media()
        var project = EditorProject(title: "Speed")
        project.settings.renderWidth = 128
        project.settings.renderHeight = 96
        var fast = EditorClip.video(ref(folder, "half.mov"), range: EditorTimeRange(start: .zero, duration: t(2)), mediaDuration: t(2), hasAudio: false)
        fast.speed = 2
        project.clips = [fast]
        project.addAudio(EditorAudioItem(role: .music, media: ref(folder, "tone.wav"), sourceRange: EditorTimeRange(start: .zero, duration: t(1)),
                                         mediaDuration: t(1), anchor: .absolute(.zero)), at: .zero, anchored: false)
        try await probe(&project, folder)
        let built = try await EditorCompositionBuilder.build(EditorRenderPlanner.plan(project), provider: provider(folder), preview: true)
        XCTAssertEqual(built.composition.duration.seconds, 1, accuracy: 0.02, "2 s at double speed")
        let audioTracks = try await built.composition.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audioTracks.count, 1)
        XCTAssertEqual(built.audioMix.inputParameters.count, 1)
        let early = try await frame(built, at: 0.2)
        XCTAssertGreaterThan(early.r, 200, "red half at the start")
        let late = try await frame(built, at: 0.8)
        XCTAssertGreaterThan(late.g, 200, "green half reached after 0.5 s at 2x")
    }

    func testMissingMediaShowsBlackAndWarns() async throws {
        let folder = try await media()
        var project = EditorProject(title: "Missing")
        project.settings.renderWidth = 128
        project.settings.renderHeight = 96
        project.clips = [EditorClip.video(.projectFile("gone.mov"), range: EditorTimeRange(start: .zero, duration: t(1)), mediaDuration: t(1))]
        let built = try await EditorCompositionBuilder.build(EditorRenderPlanner.plan(project), provider: provider(folder), preview: false)
        XCTAssertEqual(built.warnings.count, 1)
        XCTAssertTrue(built.warnings[0].contains("gone.mov"), built.warnings[0])
        XCTAssertEqual(built.composition.duration.seconds, 1, accuracy: 0.02)
        let pixel = try await frame(built, at: 0.5)
        XCTAssertLessThan(pixel.r + pixel.g + pixel.b, 30)
    }

    func testExportWritesANewFileAndLeavesOriginalsAlone() async throws {
        let folder = try await media()
        let project = try await basicProject(folder)
        let originalBytes = try Data(contentsOf: folder.appendingPathComponent("red.mov"))
        var settings = EditorExportSettings()
        settings.codec = .h264
        settings.includeSound = false
        let size = settings.size(project: project.settings.renderSize)
        XCTAssertEqual(size, CGSize(width: 128, height: 96))
        let built = try await EditorCompositionBuilder.build(EditorRenderPlanner.plan(project), provider: provider(folder), preview: false, renderSize: size)
        let output = folder.appendingPathComponent("export-\(UUID().uuidString).mov")
        let recorder = ProgressRecorder()
        try await EditorExporter().export(built, settings: settings, frameRate: project.settings.frameRate, estimatedBytes: 10_000,
                                          to: output) { recorder.add($0) }
        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 4.4, accuracy: 0.25)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(tracks.count, 1)
        let natural = try await tracks[0].load(.naturalSize)
        XCTAssertEqual(natural, CGSize(width: 128, height: 96))
        XCTAssertEqual(recorder.last, 1)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("red.mov")), originalBytes, "the original is unchanged")

        // A range export.
        settings.range = EditorTimeRange(start: t(2.5), duration: t(1))
        let part = folder.appendingPathComponent("part-\(UUID().uuidString).mov")
        try await EditorExporter().export(built, settings: settings, frameRate: project.settings.frameRate, estimatedBytes: 10_000, to: part) { _ in }
        let partDuration = try await AVURLAsset(url: part).load(.duration).seconds
        XCTAssertEqual(partDuration, 1, accuracy: 0.25)
    }

    func testExportCanBeStopped() async throws {
        let folder = try await media()
        let project = try await basicProject(folder)
        var settings = EditorExportSettings()
        settings.codec = .h264
        settings.includeSound = false
        let built = try await EditorCompositionBuilder.build(EditorRenderPlanner.plan(project), provider: provider(folder), preview: false,
                                                             renderSize: CGSize(width: 128, height: 96))
        let exporter = EditorExporter()
        exporter.cancel()
        let output = folder.appendingPathComponent("stopped-\(UUID().uuidString).mov")
        do {
            try await exporter.export(built, settings: settings, frameRate: project.settings.frameRate, estimatedBytes: 10_000, to: output) { _ in }
            XCTFail("stopped exports throw")
        } catch let error as EditorExportError {
            XCTAssertEqual(error, .cancelled)
            XCTAssertEqual(error.localizedDescription, "Stopped. Nothing was saved.")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "nothing left behind")
    }

    func testReversedCopyPlaysBackwards() async throws {
        let folder = try await media()
        let source = ref(folder, "half.mov")
        try? FileManager.default.removeItem(at: EditorReversed.url(for: source))
        let url = try await EditorReversed.make(for: source, asset: AVURLAsset(url: folder.appendingPathComponent("half.mov")))
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 2, accuracy: 0.15)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let first = try await generator.image(at: CMTime(seconds: 0.2, preferredTimescale: 600)).image
        XCTAssertGreaterThan(VideoEditorTestMedia.pixel(first, x: 64, y: 48).g, 200, "the green end comes first")
        let last = try await generator.image(at: CMTime(seconds: 1.8, preferredTimescale: 600)).image
        XCTAssertGreaterThan(VideoEditorTestMedia.pixel(last, x: 64, y: 48).r, 200)

        // In a project: a reversed clip uses the copy.
        var project = EditorProject(title: "Backwards")
        project.settings.renderWidth = 128
        project.settings.renderHeight = 96
        var clip = EditorClip.video(source, range: EditorTimeRange(start: .zero, duration: t(2)), mediaDuration: t(2), hasAudio: false)
        clip.reversed = true
        project.clips = [clip]
        try await probe(&project, folder)
        let plan = EditorRenderPlanner.plan(project, options: EditorRenderOptions(reversedAvailable: [source.cacheKey]))
        let built = try await EditorCompositionBuilder.build(plan, provider: provider(folder), preview: false)
        let start = try await frame(built, at: 0.3)
        XCTAssertGreaterThan(start.g, 200, "plays from the end")
    }

    func testWaveformAndLoudness() async throws {
        let folder = try await media()
        let asset = AVURLAsset(url: folder.appendingPathComponent("tone.wav"))
        let waveform = try await EditorWaveform.read(asset)
        XCTAssertEqual(waveform?.peaks.count ?? 0, EditorWaveform.perSecond, accuracy: 2)
        XCTAssertEqual(Double(waveform?.peaks.max() ?? 0), 0.5, accuracy: 0.05)
        XCTAssertEqual(waveform?.bars(for: EditorTimeRange(start: .zero, duration: t(1)), count: 10).count, 10)
        let loudness = try await EditorLoudness.measure(asset, range: nil)
        XCTAssertEqual(loudness ?? 0, -9.03, accuracy: 0.6, "a 997 Hz sine at half scale")
        let silent = try await EditorWaveform.read(AVURLAsset(url: folder.appendingPathComponent("red.mov")))
        XCTAssertNil(silent, "no sound track, no waveform")
    }

    func testStabilisationFindsTheDirectionOfAPan() async throws {
        let folder = try await media()
        let url = folder.appendingPathComponent("pan.mov")
        if !FileManager.default.fileExists(atPath: url.path) {
            // Content moves 2 pixels left and 2 pixels up per frame (y down in the buffer).
            try await VideoEditorTestMedia.video(at: url, width: 160, height: 120, fps: 10, seconds: 2, pan: (dx: 2, dy: 2))
        }
        let result = try await EditorStabilizer.analyze(AVURLAsset(url: url), range: EditorTimeRange(start: .zero, duration: t(2)), smoothing: 0.5)
        XCTAssertGreaterThan(result.sourceTimes.count, 10)
        XCTAssertEqual(result.correctionX.count, result.sourceTimes.count)
        XCTAssertLessThan(result.correctionX[0], 0, "content moving left: the smoothed path is ahead to the left")
        XCTAssertGreaterThan(result.correctionY[0], 0, "content moving up (y up)")
        XCTAssertGreaterThanOrEqual(result.zoom, 1)
        XCTAssertFalse(result.summary.isEmpty)
    }

    private final class ProgressRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Double] = []
        func add(_ value: Double) {
            lock.lock()
            values.append(value)
            lock.unlock()
        }
        var last: Double? {
            lock.lock()
            defer { lock.unlock() }
            return values.last
        }
    }
}

/// Pure helpers of the audio, caption, stabilisation and export code.
final class VideoEditorPureHelperTests: XCTestCase {
    private func t(_ seconds: Double) -> EditorTime { EditorTime(seconds: seconds) }

    func testLoudnessMeterOnASine() {
        var meter = EditorLoudness.Meter(sampleRate: 48_000)
        let samples = (0..<(48_000 * 3)).map { Float(0.5 * sin(2 * Double.pi * 997 * Double($0) / 48_000)) }
        meter.add(samples)
        XCTAssertEqual(meter.integrated ?? 0, -9.03, accuracy: 0.3)
        var silent = EditorLoudness.Meter(sampleRate: 48_000)
        silent.add([Float](repeating: 0, count: 48_000))
        XCTAssertNil(silent.integrated, "below the absolute gate")
        let louder = EditorLoudness.normalizeGain(measured: -10)
        XCTAssertEqual(louder.gain, pow(10, -6.0 / 20), accuracy: 1e-9)
        XCTAssertFalse(louder.limited)
        let quieter = EditorLoudness.normalizeGain(measured: -30)
        XCTAssertEqual(quieter.gain, 1)
        XCTAssertTrue(quieter.limited, "the mix cannot raise sound")
    }

    func testSpeechRanges() {
        let windows = [
            EditorSpeechWindow(start: 0, end: 1, confidence: 0.1),
            EditorSpeechWindow(start: 1, end: 2, confidence: 0.8),
            EditorSpeechWindow(start: 2.2, end: 3, confidence: 0.9),
            EditorSpeechWindow(start: 5, end: 5.1, confidence: 0.9),
            EditorSpeechWindow(start: 7, end: 9, confidence: 0.6)
        ]
        XCTAssertEqual(EditorSpeechDetection.ranges(windows), [EditorTimeRange(start: t(1), end: t(3)), EditorTimeRange(start: t(7), end: t(9))])
    }

    func testCaptionGrouping() {
        let words = ["Okay,", "hold", "on.", "It's", "coming", "back", "up", "now", "and", "it", "is", "really", "very", "big"].enumerated().map {
            EditorWord(text: $0.element, start: Double($0.offset) * 0.4, end: Double($0.offset) * 0.4 + 0.3)
        } + [EditorWord(text: "Later", start: 10, end: 10.4)]
        let lines = EditorCaptionGrouping.group(words, maxCharacters: 30)
        XCTAssertEqual(lines.first?.text, "Okay, hold on.", "breaks after a sentence")
        XCTAssertEqual(lines.last?.text, "Later", "breaks at a long pause")
        XCTAssertTrue(lines.allSatisfy { $0.text.count <= 30 })
        for index in lines.indices.dropFirst() { XCTAssertLessThanOrEqual(lines[index - 1].end, lines[index].start) }
    }

    func testCaptionSourcesAndSubtitleFiles() {
        var project = EditorProject(title: "Subs")
        project.clips = [.video(.file("/tmp/a.mov"), range: EditorTimeRange(start: .zero, duration: t(70)), mediaDuration: t(70)),
                         .photo(.file("/tmp/p.jpg"), duration: t(2))]
        project.captions.segments = [
            EditorCaption(anchor: EditorAnchor(clipID: project.clips[0].id, offset: t(61.5)), duration: t(2.25), text: "Second line"),
            EditorCaption(anchor: EditorAnchor(clipID: project.clips[0].id, offset: t(1)), duration: t(1.5), text: "First line")
        ]
        XCTAssertEqual(EditorCaptioner.sources(project).count, 1, "only clips that play sound")
        let srt = EditorSubtitles.text(project, format: .srt)
        XCTAssertEqual(srt, "1\n00:00:01,000 --> 00:00:02,500\nFirst line\n\n2\n00:01:01,500 --> 00:01:03,750\nSecond line\n")
        let vtt = EditorSubtitles.text(project, format: .vtt, range: EditorTimeRange(start: t(61), duration: t(5)))
        XCTAssertEqual(vtt, "WEBVTT\n\n00:00:00.500 --> 00:00:02.750\nSecond line\n")
    }

    func testStabiliserMaths() {
        XCTAssertEqual(EditorStabilizer.smooth([0, 0, 3, 0, 0], radius: 1), [0, 1, 1, 1, 0])
        let steady = EditorStabilizer.corrections(moves: Array(repeating: (x: 0.0, y: 0.0), count: 20), radius: 3)
        XCTAssertEqual(steady.zoom, 1.01, accuracy: 1e-9)
        XCTAssertEqual(steady.reduction, 0)
        let shaky = (0..<40).map { (x: $0 % 2 == 0 ? 0.01 : -0.01, y: 0.0) }
        let result = EditorStabilizer.corrections(moves: shaky, radius: 3)
        XCTAssertGreaterThan(result.reduction, 0.5)
        XCTAssertLessThanOrEqual(result.zoom, 1.25)
        let wild = (0..<40).map { (x: $0 < 20 ? 0.05 : -0.05, y: 0.0) }
        XCTAssertEqual(EditorStabilizer.corrections(moves: wild, radius: 5).zoom, 1.25, "the crop is limited")
        var stabilization = EditorStabilization(sourceTimes: [0, 1], correctionX: [0, 0.1], correctionY: [0, -0.1])
        XCTAssertEqual(stabilization.correction(atSource: 0.5).x, 0.05, accuracy: 1e-9)
        stabilization.strength = 0.5
        XCTAssertEqual(stabilization.correction(atSource: 2).y, -0.05, accuracy: 1e-9)
        stabilization.enabled = false
        XCTAssertEqual(stabilization.correction(atSource: 1).x, 0)
    }

    func testHighlightsInsideAClip() {
        var clip = EditorClip.video(.file("/tmp/h.mov"), range: EditorTimeRange(start: t(10), end: t(40)), mediaDuration: t(60), name: "h")
        clip.transitionToNext = EditorTransition(kind: .crossDissolve, duration: t(1))
        let found = [EditorHighlight(start: 35, end: 50, reason: "late"), EditorHighlight(start: 2, end: 8, reason: "before"),
                     EditorHighlight(start: 12, end: 18, reason: "early"), EditorHighlight(start: 39.8, end: 45, reason: "too short")]
        let parts = EditorHighlights.inside(clip, highlights: found)
        XCTAssertEqual(parts.map(\.reason), ["early", "late"])
        XCTAssertEqual(parts.last?.end, 40, "cut to the clip")
        let pieces = EditorHighlights.cut(clip, to: parts)
        XCTAssertEqual(pieces.count, 2)
        XCTAssertEqual(pieces[0].id, clip.id, "the first piece keeps the clip's connections")
        XCTAssertEqual(pieces[1].sourceRange, EditorTimeRange(start: t(35), end: t(40)))
        XCTAssertNil(pieces[0].transitionToNext)
        XCTAssertEqual(pieces[1].transitionToNext?.kind, .crossDissolve)
        XCTAssertEqual(pieces[0].note, "early")
    }

    func testExportSettingsMaths() {
        let uhd = CGSize(width: 3840, height: 2160)
        XCTAssertEqual(EditorExportSettings.outputSize(project: uhd, resolution: .p1080), CGSize(width: 1920, height: 1080))
        XCTAssertEqual(EditorExportSettings.outputSize(project: CGSize(width: 1080, height: 1920), resolution: .p720), CGSize(width: 720, height: 1280))
        XCTAssertEqual(EditorExportSettings.outputSize(project: CGSize(width: 1920, height: 1080), resolution: .p2160), CGSize(width: 1920, height: 1080),
                       "never upscaled")
        XCTAssertEqual(EditorExportSettings.available(for: CGSize(width: 1920, height: 1080)), [.p720, .p1080])
        XCTAssertEqual(EditorExportSettings.available(for: uhd), EditorExportResolution.allCases)
        let h264 = EditorExportSettings.videoBitrate(size: CGSize(width: 1920, height: 1080), fps: 30, codec: .h264, quality: .high)
        let hevc = EditorExportSettings.videoBitrate(size: CGSize(width: 1920, height: 1080), fps: 30, codec: .hevc, quality: .high)
        XCTAssertEqual(h264, 7_464_960)
        XCTAssertLessThan(hevc, h264)
        var settings = EditorExportSettings()
        settings.codec = .h264
        settings.quality = .high
        settings.resolution = .p1080
        let bytes = settings.estimatedBytes(projectSize: CGSize(width: 1920, height: 1080), projectRate: .fps30, duration: t(60))
        XCTAssertEqual(Double(bytes), Double(7_464_960 + 192_000) * 60 / 8 * 1.02, accuracy: 1)
        settings.range = EditorTimeRange(start: .zero, duration: t(30))
        XCTAssertEqual(settings.estimatedBytes(projectSize: CGSize(width: 1920, height: 1080), projectRate: .fps30, duration: t(60)), bytes / 2, accuracy: 2)
        XCTAssertGreaterThan(settings.estimatedSeconds(projectSize: uhd, projectRate: .fps60, duration: t(60)), 1)
        XCTAssertEqual(EditorSubtitles.timestamp(t(3723.456), format: .srt), "01:02:03,456")
        XCTAssertTrue(EditorExportError.noSpace(needed: 96_000_000, free: 40_000_000).localizedDescription.hasPrefix("Not saved: not enough space."))
    }
}
