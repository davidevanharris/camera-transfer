import Foundation
import AVFoundation
import Vision
import CoreGraphics
import SoundAnalysis

// Clip finder: measuring a video on this device with Apple's own frameworks only (AVFoundation, Vision,
// SoundAnalysis's built-in sound classifier). Nothing is downloaded and nothing leaves the device. The work
// is cancellable, reports progress, slows down when the device is hot and measures less in Low Power Mode.
// What it measures and how it becomes clips is in ClipFinder.swift.

enum ClipFinderError: LocalizedError {
    case unreadable
    case noPicture

    var errorDescription: String? {
        switch self {
        case .unreadable: return "This video could not be read."
        case .noPicture: return "This file has no picture track."
        }
    }
}

// MARK: - Cache

/// Clip analyses on disk (Caches/ClipFinder), one small JSON file per video and analysis version.
final class ClipCache: @unchecked Sendable {
    static let shared = ClipCache()
    private let directory: URL
    private let lock = NSLock()

    init(directory: URL? = nil) {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        self.directory = directory ?? base.appendingPathComponent("ClipFinder", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    func analysis(forKey key: String) -> ClipAnalysis? {
        lock.lock()
        defer { lock.unlock() }
        let url = directory.appendingPathComponent(BestVideoCache.fileName(key))
        guard let data = try? Data(contentsOf: url),
              let analysis = try? JSONDecoder().decode(ClipAnalysis.self, from: data),
              analysis.version == ClipAnalysis.currentVersion, !analysis.incomplete else { return nil }
        return analysis
    }

    func store(_ analysis: ClipAnalysis, forKey key: String) {
        guard !analysis.incomplete else { return }
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? JSONEncoder().encode(analysis) else { return }
        try? data.write(to: directory.appendingPathComponent(BestVideoCache.fileName(key)), options: .atomic)
    }
}

// MARK: - Analyzer

/// Measures one video for the clip finder.
struct ClipAnalyzer: Sendable {
    var config = CullConfig()
    /// Longest edge of the measured frames.
    var frameSize = 480
    /// Seconds between the two frames of a motion pair.
    var pairGap = 0.1
    /// Longest sound track read, seconds.
    var maxAudioSeconds = 3600.0
    /// Device state, re-read during the work (injectable for tests).
    var thermal: @Sendable () -> Int = { ClipAnalyzer.thermalLevel() }
    var lowPower: @Sendable () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled }
    /// Classify the sound (laughter, speech, music...); off in tests that only need loudness.
    var classifiesSound = true
    /// Longest wait for one frame from the image generator. A frame that does not come in time is
    /// skipped like an unreadable one, so a stalled decoder cannot hang the analysis.
    var frameTimeout: Double = 15

    /// The work's result, or nil when it takes longer than `seconds`. The work is cancelled then, and the
    /// caller goes on even if the work ignores cancellation (an AVFoundation call that never answers).
    static func withDeadline<T>(seconds: Double, _ work: @escaping @Sendable () async -> T?) async -> T? {
        let gate = ClipDeadlineGate()
        return await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let worker = Task {
                let value = await work()
                if gate.claim() { continuation.resume(returning: value) }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                if gate.claim() {
                    worker.cancel()
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    static func thermalLevel() -> Int {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return 0
        case .fair: return 1
        case .serious: return 2
        case .critical: return 3
        @unknown default: return 1
        }
    }

    /// `progress(fraction 0...1, what is being done)` is called from the analysing task.
    func analyze(_ asset: AVAsset, progress: @escaping @Sendable (Double, String) -> Void) async throws -> ClipAnalysis {
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw ClipFinderError.unreadable }
        guard !(try await asset.loadTracks(withMediaType: .video)).isEmpty else { throw ClipFinderError.noPicture }
        let pacing = ClipPacing.plan(duration: duration, thermal: thermal(), lowPower: lowPower())
        var analysis = ClipAnalysis(duration: duration, interval: pacing.interval)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: frameSize, height: frameSize)
        let loose = CMTime(seconds: min(0.2, pacing.interval / 2), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = loose
        generator.requestedTimeToleranceAfter = loose

        // Small exact frames: the second frame of a motion pair, and frames used to place scene changes.
        let exact = AVAssetImageGenerator(asset: asset)
        exact.appliesPreferredTrackTransform = true
        exact.maximumSize = CGSize(width: 160, height: 160)
        exact.requestedTimeToleranceBefore = .zero
        exact.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)

        let times = ClipPacing.times(duration: duration, interval: pacing.interval)
        var previous: (histogram: [Double], time: Double)?
        for (index, time) in times.enumerated() {
            try Task.checkCancellation()
            let rest = max(pacing.pause, ClipPacing.pause(thermal: thermal()))
            if rest > 0 { try await Task.sleep(nanoseconds: UInt64(rest * 1_000_000_000)) }
            progress(0.8 * Double(index) / Double(max(1, times.count)), "Looking at the picture")
            let frameTime = CMTime(seconds: time, preferredTimescale: 600)
            guard let frame = await ClipAnalyzer.withDeadline(seconds: frameTimeout, { try? await generator.image(at: frameTime) }) else {
                continue
            }
            let actual = frame.actualTime.seconds.isFinite ? frame.actualTime.seconds : time
            var sample = measure(frame.image, time: actual,
                                 classify: index % max(1, pacing.classifyEvery) == 0,
                                 aesthetics: pacing.aesthetics && !lowPower())
            if let small = LumaRenderer.render(frame.image, region: NormRect(x: 0, y: 0, width: 1, height: 1), maxLongEdge: 96) {
                // Motion: registration against a frame ~0.1 s later.
                if let pair = try? await exact.image(at: CMTime(seconds: actual + pairGap, preferredTimescale: 600)),
                   let second = LumaRenderer.render(pair.image, region: NormRect(x: 0, y: 0, width: 1, height: 1), maxLongEdge: 96),
                   second.width == small.width, second.height == small.height {
                    let dt = pair.actualTime.seconds - actual
                    if dt.isFinite, dt > 0.02, dt < 0.5 {
                        let shift = BestVideo.bestShift(small.pixels, second.pixels, width: small.width, height: small.height, maxShift: 8)
                        sample.motionX = Double(shift.dx) / Double(small.width) / dt
                        sample.motionY = Double(shift.dy) / Double(small.height) / dt
                    }
                }
                // Scene changes: a jump in the brightness histogram, then placed to ~0.1 s.
                let histogram = ClipScenes.histogram(small.pixels)
                if let before = previous, actual > before.time, ClipScenes.isCut(before.histogram, histogram) {
                    let cut = await ClipScenes.locate(lo: before.time, hi: actual, left: before.histogram, right: histogram) { t in
                        guard let probe = try? await exact.image(at: CMTime(seconds: t, preferredTimescale: 600)),
                              let luma = LumaRenderer.render(probe.image, region: NormRect(x: 0, y: 0, width: 1, height: 1), maxLongEdge: 96) else {
                            return nil
                        }
                        return ClipScenes.histogram(luma.pixels)
                    }
                    analysis.sceneCuts.append(cut)
                }
                previous = (histogram, actual)
            }
            analysis.frames.append(sample)
        }
        try Task.checkCancellation()
        progress(0.8, "Listening to the sound")
        let sound = await ClipAudioReader.read(asset, window: analysis.loudnessWindow, classify: classifiesSound,
                                               maxSeconds: maxAudioSeconds) { fraction in
            progress(0.8 + 0.2 * fraction, "Listening to the sound")
        }
        try Task.checkCancellation()
        analysis.hasSound = sound.hasSound
        analysis.loudness = sound.loudness
        analysis.audio = sound.moments
        analysis.soundClassified = sound.classified
        progress(1, "Done")
        return analysis
    }

    /// One frame's measures (Vision requests on the downsized frame).
    func measure(_ image: CGImage, time: Double, classify: Bool, aesthetics: Bool) -> ClipFrame {
        autoreleasepool {
            var sample = ClipFrame(time: time)
            if let luma = LumaRenderer.render(image, region: NormRect(x: 0, y: 0, width: 1, height: 1), maxLongEdge: 320) {
                let measures = FocusMeasure.measure(luma)
                // Only finite numbers (the analysis is cached as JSON).
                sample.sharpness = measures.sharpness.isFinite ? max(0, measures.sharpness) : 0
                sample.meanLuma = measures.mean.isFinite ? measures.mean : 0.5
                let clipped = measures.clippedHighlights + measures.clippedShadows
                sample.clipped = clipped.isFinite ? min(1, max(0, clipped)) : 0
            }
            let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
            var faceAreas: [Double] = []
            let faces = VNDetectFaceRectanglesRequest()
            if (try? handler.performBackgroundSafe([faces])) != nil, let found = faces.results, !found.isEmpty {
                let quality = VNDetectFaceCaptureQualityRequest()
                quality.inputFaceObservations = found
                var qualities: [Double?] = found.map { _ in nil }
                if (try? handler.performBackgroundSafe([quality])) != nil, let rated = quality.results, rated.count == found.count {
                    qualities = rated.map { $0.faceCaptureQuality.map(Double.init) }
                }
                let people = VisionFrameAnalyzer.people(found, qualities: qualities, handler: handler, image: image)
                let clear = people.filter { BestPeople.isClearFace($0) }
                sample.faces = clear.count
                sample.eyesOpen = clear.filter { CullPeopleScoring.eyesOpen($0, config: config) == true }.count
                sample.smiling = clear.filter { CullPeopleScoring.smilingWithEyesOpen($0, config: config) }.count
                sample.largestFace = clear.map(\.box.height).max() ?? 0
                faceAreas = clear.map { $0.box.width * $0.box.height }
            }
            var bodies: [(area: Double, confidence: Double)] = []
            let humans = VNDetectHumanRectanglesRequest()
            humans.upperBodyOnly = false
            if (try? handler.performBackgroundSafe([humans])) != nil, let found = humans.results {
                let clear = found.filter {
                    Double($0.boundingBox.height) >= BestPeople.minBodyHeight && Double($0.confidence) >= BestPeople.minBodyConfidence
                }
                sample.bodies = clear.count
                bodies = clear.map { (area: Double($0.boundingBox.width * $0.boundingBox.height), confidence: Double($0.confidence)) }
            }
            let animals = VNRecognizeAnimalsRequest()
            if (try? handler.performBackgroundSafe([animals])) != nil, let found = animals.results {
                var best: (confidence: Double, name: String?) = (0, nil)
                for observation in found {
                    let label = observation.labels.max { $0.confidence < $1.confidence }
                    let confidence = Double(label?.confidence ?? observation.confidence)
                    if confidence > best.confidence { best = (confidence, label?.identifier.lowercased()) }
                }
                sample.animal = best.confidence
                sample.animalName = best.name.flatMap { ["cat", "dog"].contains($0) ? $0 : nil }
            }
            if classify {
                var input = SubjectKindInputs()
                input.faceAreas = faceAreas
                input.bodies = bodies
                input.animalDetector = sample.animal > 0 ? sample.animal : nil
                let classifier = VNClassifyImageRequest()
                if (try? handler.performBackgroundSafe([classifier])) != nil, let found = classifier.results {
                    input.labels = found.filter { $0.confidence >= 0.05 }
                        .sorted { $0.confidence > $1.confidence }
                        .prefix(60)
                        .map { SubjectLabel(identifier: $0.identifier, confidence: Double($0.confidence)) }
                    input.classifierRan = true
                } else {
                    input.classifierRan = false
                }
                let evidence = SubjectKindClassifier.decide(input, config: config.kinds)
                if evidence.kind != .unknown {
                    sample.kind = evidence.kind
                    sample.kindNoun = evidence.noun
                }
            }
            if aesthetics {
                if #available(iOS 18.0, *) {
                    let request = VNCalculateImageAestheticsScoresRequest()
                        if (try? handler.performBackgroundSafe([request])) != nil, let observation = request.results?.first,
                       Double(observation.overallScore).isFinite {
                        sample.aesthetics = Double(observation.overallScore)
                    }
                }
            }
            return sample
        }
    }
}

// MARK: - Sound

/// Loudness per window and sound classes from the video's first sound track, read as 16 kHz mono.
enum ClipAudioReader {
    struct Result: Sendable {
        var hasSound = false
        var loudness: [Double] = []
        var moments: [ClipAudioMoment] = []
        var classified = false
    }

    static let sampleRate = 16_000.0

    static func read(_ asset: AVAsset, window: Double, classify: Bool, maxSeconds: Double,
                     progress: (Double) -> Void) async -> Result {
        var result = Result()
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return result }
        result.hasSound = true
        guard let reader = try? AVAssetReader(asset: asset) else { return result }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: sampleRate
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return result }
        reader.add(output)
        let total = min(maxSeconds, (try? await asset.load(.duration).seconds) ?? maxSeconds)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: maxSeconds, preferredTimescale: 600))
        guard reader.startReading() else { return result }

        let classifier = classify ? ClipSoundClassifier(sampleRate: sampleRate) : nil
        let windowSize = max(1, Int(sampleRate * window))
        var sum = 0.0
        var count = 0
        var read = 0
        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                break
            }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            let floats = length / MemoryLayout<Float>.size
            guard floats > 0 else { continue }
            var values = [Float](repeating: 0, count: floats)
            let status = values.withUnsafeMutableBytes { raw in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: floats * MemoryLayout<Float>.size, destination: raw.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else { continue }
            for value in values {
                sum += Double(value) * Double(value)
                count += 1
                if count == windowSize {
                    result.loudness.append(level(sum: sum, count: count))
                    sum = 0
                    count = 0
                }
            }
            classifier?.feed(values)
            read += floats
            if total > 0 { progress(min(1, Double(read) / sampleRate / total)) }
        }
        if count > windowSize / 2 { result.loudness.append(level(sum: sum, count: count)) }
        if let classifier, !Task.isCancelled {
            let moments = await classifier.finish()
            result.classified = !classifier.failed
            result.moments = moments
        }
        return result
    }

    static func level(sum: Double, count: Int) -> Double {
        let rms = (sum / Double(max(1, count))).squareRoot()
        return rms > 1e-6 ? max(-120, 20 * log10(rms)) : -120
    }
}

/// Apple's built-in sound classifier (on-device, no download) fed with the sound track.
final class ClipSoundClassifier: NSObject, SNResultsObserving, @unchecked Sendable {
    private let analyzer: SNAudioStreamAnalyzer
    private let format: AVAudioFormat
    private var position: AVAudioFramePosition = 0
    private let lock = NSLock()
    private var moments: [ClipAudioMoment] = []
    private var completed = false
    private(set) var failed = false

    init?(sampleRate: Double) {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false) else {
            return nil
        }
        self.format = format
        analyzer = SNAudioStreamAnalyzer(format: format)
        super.init()
        do {
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            request.overlapFactor = 0.5
            try analyzer.add(request, withObserver: self)
        } catch {
            return nil
        }
    }

    func feed(_ samples: [Float]) {
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { channel.update(from: base, count: samples.count) }
        }
        analyzer.analyze(buffer, atAudioFramePosition: position)
        position += AVAudioFramePosition(samples.count)
    }

    /// Finishes the analysis and returns the moments in time order.
    func finish() async -> [ClipAudioMoment] {
        analyzer.completeAnalysis()
        for _ in 0..<40 {
            if isCompleted { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        lock.lock()
        defer { lock.unlock() }
        return moments.sorted { $0.time < $1.time }
    }

    private var isCompleted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return completed
    }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let result = result as? SNClassificationResult else { return }
        let start = result.timeRange.start.seconds
        let length = result.timeRange.duration.seconds
        guard start.isFinite else { return }
        let items = result.classifications.map { (identifier: $0.identifier, confidence: $0.confidence) }
        let moment = ClipSoundClass.moment(time: start + (length.isFinite ? length / 2 : 0.5),
                                           classifications: items.filter { $0.confidence.isFinite })
        lock.lock()
        moments.append(moment)
        lock.unlock()
    }

    func request(_ request: SNRequest, didFailWithError error: Error) {
        lock.lock()
        failed = true
        completed = true
        lock.unlock()
    }

    func requestDidComplete(_ request: SNRequest) {
        lock.lock()
        completed = true
        lock.unlock()
    }
}


/// Lets exactly one of two racers resume a continuation.
final class ClipDeadlineGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
