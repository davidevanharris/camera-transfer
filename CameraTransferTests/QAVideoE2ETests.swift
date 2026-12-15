import XCTest
import AVFoundation
@testable import CameraTransfer

/// Video end to end on synthetic clips (qa-deep workflow only): the clip finder on five videos (time
/// limit, a stalling asset), Story Edit with the built-in (non-LLM) planner, and a six-clip video
/// editor project exported as HEVC and H.264. Source files are hashed before and after.
final class QAVideoE2ETests: XCTestCase {
    override func setUp() async throws {
        try QA.requireDeep()
        executionTimeAllowance = 900
    }

    private func t(_ seconds: Double) -> EditorTime { EditorTime(seconds: seconds) }

    private func hashes(_ urls: [URL]) -> [String: String] {
        var result: [String: String] = [:]
        for url in urls { result[url.lastPathComponent] = (try? Data(contentsOf: url)).map(QA.sha256) ?? "missing" }
        return result
    }

    private func frameCount(_ url: URL) async throws -> Int {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return 0 }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        guard reader.startReading() else { return -1 }
        var frames = 0
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 { frames += CMSampleBufferGetNumSamples(sample) }
        }
        return frames
    }

    // MARK: Video editor: six clips, titles, music ducking, speed change, transitions; HEVC and H.264

    func testSixClipProjectExportsHEVCAndH264AndLeavesSourcesUnchanged() async throws {
        let folder = try VideoEditorTestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let red = folder.appendingPathComponent("red.mov"), blue = folder.appendingPathComponent("blue.mov")
        let half = folder.appendingPathComponent("half.mov"), green = folder.appendingPathComponent("green.mov")
        let yellow = folder.appendingPathComponent("yellow.png"), music = folder.appendingPathComponent("music.wav")
        try await VideoEditorTestMedia.video(at: red, seconds: 3) { _ in (255, 0, 0) }
        try await VideoEditorTestMedia.video(at: blue, seconds: 3, pan: (dx: 2, dy: 0)) { _ in (0, 0, 255) }
        try await VideoEditorTestMedia.video(at: half, seconds: 2) { $0 < 10 ? (255, 0, 0) : (0, 255, 0) }
        try await VideoEditorTestMedia.video(at: green, seconds: 3) { _ in (0, 200, 0) }
        try VideoEditorTestMedia.png(at: yellow, red: 1, green: 1, blue: 0)
        try VideoEditorTestMedia.tone(at: music, seconds: 14)
        let sources = [red, blue, half, green, yellow, music]
        let before = hashes(sources)

        func ref(_ url: URL) -> EditorMediaRef { .file(url.path) }
        var project = EditorProject(title: "QA six clips")
        project.settings.renderWidth = 128
        project.settings.renderHeight = 96
        project.settings.frameRate = EditorFrameRate(10)
        var c1 = EditorClip.video(ref(red), range: EditorTimeRange(start: .zero, duration: t(3)), mediaDuration: t(3), hasAudio: false)
        c1.transitionToNext = EditorTransition(kind: .crossDissolve, duration: t(0.5))
        var c2 = EditorClip.video(ref(blue), range: EditorTimeRange(start: .zero, duration: t(3)), mediaDuration: t(3), hasAudio: false)
        c2.speed = 2
        c2.transitionToNext = EditorTransition(kind: .fadeThroughBlack, duration: t(0.4))
        var title = EditorTitle(text: "QA Title", style: .centered)
        title.text = "Synthetic"
        let c3 = EditorClip.titleClip(title, duration: t(1.5))
        var c4 = EditorClip.photo(ref(yellow), duration: t(1.5))
        c4.transitionToNext = EditorTransition(kind: .wipeRight, duration: t(0.4))
        let c5 = EditorClip.video(ref(half), range: EditorTimeRange(start: .zero, duration: t(2)), mediaDuration: t(2), hasAudio: false)
        let c6 = EditorClip.video(ref(green), range: EditorTimeRange(start: t(0.5), duration: t(2.5)), mediaDuration: t(3), hasAudio: false)
        project.clips = [c1, c2, c3, c4, c5, c6]
        project.audio = [EditorAudioItem(role: .music, media: ref(music), sourceRange: EditorTimeRange(start: .zero, duration: t(14)),
                                         mediaDuration: t(14), anchor: .absolute(.zero), duckUnderSpeech: true)]
        // Speech in the first clip, so the music ducks there.
        project.analysis.speech[ref(red).cacheKey] = [EditorTimeRange(start: t(0.5), duration: t(1.5))]
        let resolver = EditorMediaResolver(documents: folder, projectMedia: folder, allowNetwork: false)
        let provider = EditorAssetProvider(resolver: resolver, useProxies: false)
        for media in project.referencedMedia where !media.cacheKey.hasSuffix(".png") {
            let asset = try await provider.asset(for: media, reversed: false, preview: false)
            project.analysis.media[media.cacheKey] = try await EditorMediaProbe.info(asset)
        }
        let expected = project.layout.duration.seconds
        XCTAssertEqual(project.clips.count, 6)

        var results: [String: String] = [:]
        for codec in [EditorExportCodec.hevc, EditorExportCodec.h264] {
            var settings = EditorExportSettings()
            settings.codec = codec
            settings.includeSound = true
            let size = settings.size(project: project.settings.renderSize)
            let built = try await EditorCompositionBuilder.build(EditorRenderPlanner.plan(project), provider: provider, preview: false,
                                                                 renderSize: size)
            let output = folder.appendingPathComponent("export-\(codec.rawValue).mov")
            let started = Date()
            do {
                try await EditorExporter().export(built, settings: settings, frameRate: project.settings.frameRate,
                                                  estimatedBytes: 100_000, to: output) { _ in }
            } catch {
                XCTFail("\(codec.rawValue) export failed: \(error.localizedDescription)")
                results[codec.rawValue] = "failed: \(error.localizedDescription)"
                continue
            }
            let seconds = Date().timeIntervalSince(started)
            let asset = AVURLAsset(url: output)
            let duration = try await asset.load(.duration).seconds
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            var codecName = "?"
            if let track = videoTracks.first, let format = try await track.load(.formatDescriptions).first {
                codecName = EditorMediaProbe.codecName(CMFormatDescriptionGetMediaSubType(format))
            }
            let frames = try await frameCount(output)
            XCTAssertEqual(duration, expected, accuracy: 0.25, "\(codec.rawValue): duration of the timeline")
            XCTAssertEqual(Double(frames), expected * 10, accuracy: 4, "\(codec.rawValue): about one frame per 1/10 s")
            XCTAssertEqual(audioTracks.count, 1, "\(codec.rawValue): the music is in the export")
            QA.emit("video", "editorExport", [("codec", codec.rawValue), ("encodedAs", codecName), ("expected", String(format: "%.2f", expected)),
                                               ("duration", String(format: "%.2f", duration)), ("frames", frames),
                                               ("audioTracks", audioTracks.count), ("seconds", String(format: "%.1f", seconds))])
            results[codec.rawValue] = "ok"
        }
        XCTAssertEqual(hashes(sources), before, "the source files are unchanged")
        QA.emit("video", "editorSources", [("unchanged", hashes(sources) == before), ("results", results.description)])
    }

    // MARK: Clip finder: five videos, the time limit, and a frame request that stalls

    func testClipFinderOnFiveVideosFinishesWithinItsTimeLimits() async throws {
        let folder = try QA.temporaryFolder("clips")
        defer { try? FileManager.default.removeItem(at: folder) }
        var urls: [URL] = []
        for index in 0..<5 {
            let url = folder.appendingPathComponent("clip\(index).mov")
            try await VideoEditorTestMedia.video(at: url, seconds: 8, pan: index % 2 == 0 ? (dx: 3, dy: 1) : nil) { frame in
                // A scene change half-way and a brightness ramp.
                frame < 40 ? (UInt8(40 + frame * 4), 60, 90) : (20, UInt8(120 + (frame - 40) * 2), 40)
            }
            urls.append(url)
        }
        let before = hashes(urls)
        var total = 0.0
        for url in urls {
            let started = Date()
            let analysis = try await ClipAnalyzer(thermal: { 0 }, lowPower: { false }).analyze(AVURLAsset(url: url)) { _, _ in }
            let found = ClipWindows.suggestions(analysis)
            let seconds = Date().timeIntervalSince(started)
            total += seconds
            XCTAssertLessThan(seconds, 60, "\(url.lastPathComponent): an 8 s clip is measured in under a minute")
            QA.emit("video", "clipFinder", [("clip", url.lastPathComponent), ("seconds", String(format: "%.2f", seconds)),
                                            ("suggestions", found.suggestions.count), ("cuts", analysis.sceneCuts.count)])
        }
        // Best of the Day's analyser has a time budget per video: it must hold.
        for (index, url) in urls.prefix(3).enumerated() {
            let item = BestVideoItem(id: CullContentID(rawValue: "VF|qa\(index)"), name: url.lastPathComponent, date: nil, duration: 8,
                                     assetIdentifier: nil, url: url, fileSize: 0, cacheKey: "qa|\(index)")
            let budget = 1.0
            let started = Date()
            _ = try? await BestVideoAnalyzer().analyze(item, budget: budget)
            let seconds = Date().timeIntervalSince(started)
            QA.emit("video", "bestVideoBudget", [("clip", url.lastPathComponent), ("budget", budget), ("seconds", String(format: "%.2f", seconds))])
            XCTAssertLessThan(seconds, budget + 5, "the per-video time budget holds (\(String(format: "%.1f", seconds)) s for a \(budget) s budget)")
        }
        XCTAssertEqual(hashes(urls), before, "the videos are unchanged")
        QA.emit("video", "clipFinderTotal", [("videos", urls.count), ("seconds", String(format: "%.1f", total))])
    }

    func testClipFinderDoesNotHangWhenAFrameRequestStalls() async throws {
        let folder = try QA.temporaryFolder("stall")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("stall.mov")
        try await VideoEditorTestMedia.video(at: url, seconds: 6) { frame in (UInt8(frame * 4 % 255), 80, 80) }
        let data = try Data(contentsOf: url)
        let loader = QAStallingLoader(data: data, stallAfter: data.count / 2)
        let asset = AVURLAsset(url: URL(string: "qastall://local/stall.mov")!)
        asset.resourceLoader.setDelegate(loader, queue: DispatchQueue(label: "qa.stalling-loader"))
        let started = Date()
        let task = Task.detached { () -> String in
            do {
                _ = try await ClipAnalyzer(thermal: { 0 }, lowPower: { false }).analyze(asset) { _, _ in }
                return "finished"
            } catch {
                return "error: \(error)"
            }
        }
        // Give it 20 s, then stop it the way the screen's Stop button does (task cancellation).
        let finishedEarly = await withTaskGroup(of: Bool.self) { group -> Bool in
            group.addTask { _ = await task.value; return true }
            group.addTask { try? await Task.sleep(nanoseconds: 20_000_000_000); return false }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        var outcome = "running"
        var stoppedAfter = 0.0
        if !finishedEarly {
            task.cancel()
            let cancelled = Date()
            outcome = await withTaskGroup(of: String?.self) { group -> String in
                group.addTask { await task.value }
                group.addTask { try? await Task.sleep(nanoseconds: 15_000_000_000); return nil }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first ?? "still running 15 s after Stop"
            }
            stoppedAfter = Date().timeIntervalSince(cancelled)
        } else {
            outcome = await task.value
        }
        loader.release()
        QA.emit("video", "clipFinderStall", [("outcome", outcome), ("finishedBeforeStop", finishedEarly),
                                             ("secondsToStop", String(format: "%.1f", stoppedAfter)),
                                             ("total", String(format: "%.1f", Date().timeIntervalSince(started)))])
        XCTAssertFalse(outcome.hasPrefix("still running"), "a stalled frame request must not hang the clip finder after Stop: \(outcome)")
    }

    // MARK: Story Edit with the built-in planner (no on-device language model)

    func testStoryEditWithBuiltInPlannerBuildsExportsAndDatesTheVideo() async throws {
        let folder = try QA.temporaryFolder("story")
        defer { try? FileManager.default.removeItem(at: folder) }
        let day = StoryFixtures.day()
        var assets: [String: AVAsset] = [:]
        var urls: [URL] = []
        for input in day.inputs {
            let url = folder.appendingPathComponent("\(input.video.id).mov")
            let shade = UInt8(40 * (urls.count + 1))
            try await VideoEditorTestMedia.video(at: url, seconds: input.video.duration) { _ in (shade, 90, 120) }
            assets[input.video.id] = AVURLAsset(url: url)
            urls.append(url)
        }
        let before = hashes(urls)
        let plan = StoryPlanner.plan(day.candidates, settings: StoryPlannerSettings(target: 30))
        XCTAssertFalse(plan.items.isEmpty, "the built-in rules make an edit")
        XCTAssertEqual(plan.source, .builtIn)
        let lastDate = plan.items.compactMap { item -> Date? in
            guard let video = day.inputs.first(where: { $0.video.id == item.videoID })?.video, let date = video.date else { return nil }
            return date.addingTimeInterval(item.range.start)
        }.max()
        let edit = try await StoryComposer.build(plan.items, assets: assets, transition: .crossfade)
        let output = folder.appendingPathComponent("story.mov")
        let started = Date()
        let hevc = try await StoryExporter.export(edit, date: lastDate, to: output) { _ in }
        let seconds = Date().timeIntervalSince(started)
        let exported = AVURLAsset(url: output)
        let duration = try await exported.load(.duration).seconds
        XCTAssertEqual(duration, edit.duration, accuracy: 0.2)
        let created = try await exported.load(.creationDate)
        let createdDate = try await created?.load(.dateValue)
        XCTAssertNotNil(createdDate, "the export carries a creation date")
        if let createdDate, let lastDate {
            XCTAssertEqual(createdDate.timeIntervalSince1970, lastDate.timeIntervalSince1970, accuracy: 1, "dated at the last moment used")
        }
        XCTAssertEqual(hashes(urls), before, "the source videos are unchanged")
        QA.emit("video", "storyEdit", [("moments", plan.items.count), ("duration", String(format: "%.1f", duration)),
                                       ("hevc", hevc), ("seconds", String(format: "%.1f", seconds)),
                                       ("dated", createdDate.map { String(Int($0.timeIntervalSince1970)) } ?? "none")])
    }
}

/// Serves a movie to AVFoundation from memory and never answers requests past `stallAfter` bytes:
/// a frame read that stalls (like a file whose storage stops responding). Local only; no network.
final class QAStallingLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private let data: Data
    private let stallAfter: Int
    private let lock = NSLock()
    private var held: [AVAssetResourceLoadingRequest] = []

    init(data: Data, stallAfter: Int) {
        self.data = data
        self.stallAfter = stallAfter
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        if let info = loadingRequest.contentInformationRequest {
            info.contentType = AVFileType.mov.rawValue
            info.contentLength = Int64(data.count)
            info.isByteRangeAccessSupported = true
        }
        guard let request = loadingRequest.dataRequest else {
            loadingRequest.finishLoading()
            return true
        }
        let offset = Int(request.currentOffset)
        let wanted = request.requestsAllDataToEndOfResource ? data.count - offset : request.requestedLength - Int(request.currentOffset - request.requestedOffset)
        let end = min(data.count, offset + max(0, wanted), stallAfter)
        if end > offset { request.respond(with: data.subdata(in: offset..<end)) }
        if end < min(data.count, offset + max(0, wanted)) {
            // Past the stall point: keep the request open forever.
            lock.lock()
            held.append(loadingRequest)
            lock.unlock()
            return true
        }
        loadingRequest.finishLoading()
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        lock.lock()
        held.removeAll { $0 === loadingRequest }
        lock.unlock()
    }

    /// Fails the held requests (test cleanup).
    func release() {
        lock.lock()
        let pending = held
        held.removeAll()
        lock.unlock()
        for request in pending where !request.isFinished && !request.isCancelled {
            request.finishLoading(with: NSError(domain: "QAStallingLoader", code: 1))
        }
    }
}
