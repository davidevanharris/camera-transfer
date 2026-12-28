import Foundation
import AVFoundation
import Speech
import SoundAnalysis

// On-device transcription. Two engines, both strictly local:
//  • iOS/iPadOS 26+: SpeechAnalyzer + SpeechTranscriber, used only for languages whose assets are
//    ALREADY installed (SpeechTranscriber.installedLocales). The app never asks the system to download
//    a model (no AssetInventory install request).
//  • Every version: SFSpeechRecognizer with requiresOnDeviceRecognition = true, used only when the
//    recognizer reports supportsOnDeviceRecognition. There is no server fallback: if neither engine
//    has the language on this device, the error says how to add it in iOS Settings.

/// Why a transcription could not run.
enum StorySpeechError: LocalizedError, Equatable {
    case notAuthorized
    case languageNotOnDevice(String)
    case noLanguages
    case noAudio
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notAuthorized:
            return "Speech recognition is off for this app. Turn it on in Settings > Privacy & Security > Speech Recognition. Recognition runs on this device only."
        case .languageNotOnDevice(let name):
            return "\(name) is not installed for on-device recognition, and this app never sends audio to a server. \(StorySpeechLanguages.installHelp)"
        case .noLanguages:
            return "No speech language is installed for on-device recognition. \(StorySpeechLanguages.installHelp)"
        case .noAudio:
            return "This video has no sound track."
        case .failed(let reason):
            return "Transcription stopped: \(reason)"
        }
    }
}

/// The languages this device can recognise without a connection.
enum StorySpeechLanguages {
    static let installHelp = "To add a language: Settings > General > Keyboard, turn on Enable Dictation and add a keyboard for the language; iOS downloads its dictation files once (over Wi-Fi). After that, this app transcribes without any connection."

    struct Language: Identifiable, Hashable, Sendable {
        var id: String
        var name: String
        var newEngine: Bool
        var classicEngine: Bool
    }

    static func name(_ identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }

    /// Installed on-device languages, the device's own language first.
    static func installed() async -> [Language] {
        var map: [String: Language] = [:]
        for locale in SFSpeechRecognizer.supportedLocales() {
            let id = locale.identifier.replacingOccurrences(of: "_", with: "-")
            if let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition {
                map[id] = Language(id: id, name: name(id), newEngine: false, classicEngine: true)
            }
        }
        if #available(iOS 26.0, *) {
            for locale in await StoryAnalyzerEngine.installedLocales() {
                let id = locale.identifier.replacingOccurrences(of: "_", with: "-")
                var entry = map[id] ?? Language(id: id, name: name(id), newEngine: true, classicEngine: false)
                entry.newEngine = true
                map[id] = entry
            }
        }
        let preferred = Locale.preferredLanguages.map { $0.lowercased() }
        return map.values.sorted { a, b in
            let ra = preferred.firstIndex { $0 == a.id.lowercased() || $0.hasPrefix(a.id.lowercased().prefix(2)) } ?? Int.max
            let rb = preferred.firstIndex { $0 == b.id.lowercased() || $0.hasPrefix(b.id.lowercased().prefix(2)) } ?? Int.max
            return ra != rb ? ra < rb : a.name < b.name
        }
    }

    static func authorize() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .denied, .restricted: return false
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in continuation.resume(returning: status == .authorized) }
            }
        @unknown default: return false
        }
    }
}

// MARK: - Audio

enum StoryAudio {
    /// Reads the sound track (all audio tracks mixed, mono) as PCM in `format`, for `range` (nil: all).
    /// Returns false when there is no sound track.
    @discardableResult
    static func read(_ asset: AVAsset, format: AVAudioFormat, range: CMTimeRange? = nil,
                     handler: (AVAudioPCMBuffer, Double) async throws -> Void) async throws -> Bool {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { return false }
        let isFloat = format.commonFormat == .pcmFormatFloat32
        let readFormat: AVAudioFormat
        if (format.commonFormat == .pcmFormatFloat32 || format.commonFormat == .pcmFormatInt16) && format.channelCount == 1 {
            readFormat = format
        } else {
            guard let float = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false) else {
                throw StorySpeechError.failed("audio format")
            }
            readFormat = float
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: readFormat.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: (readFormat.commonFormat == .pcmFormatFloat32) ? 32 : 16,
            AVLinearPCMIsFloatKey: readFormat.commonFormat == .pcmFormatFloat32,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        _ = isFloat
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw StorySpeechError.failed("cannot read the sound track") }
        reader.add(output)
        if let range { reader.timeRange = range }
        guard reader.startReading() else { throw StorySpeechError.failed(reader.error?.localizedDescription ?? "cannot read the sound track") }
        let converter = readFormat == format ? nil : AVAudioConverter(from: readFormat, to: format)
        let bytesPerFrame = Int(readFormat.streamDescription.pointee.mBytesPerFrame)
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            let frames = CMSampleBufferGetNumSamples(sample)
            guard frames > 0, let block = CMSampleBufferGetDataBuffer(sample),
                  let buffer = AVAudioPCMBuffer(pcmFormat: readFormat, frameCapacity: AVAudioFrameCount(frames)) else { continue }
            buffer.frameLength = AVAudioFrameCount(frames)
            guard let destination = buffer.mutableAudioBufferList.pointee.mBuffers.mData else { continue }
            let length = min(frames * bytesPerFrame, CMBlockBufferGetDataLength(block))
            guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: destination) == kCMBlockBufferNoErr else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if let converter, let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameCapacity) {
                try converter.convert(to: converted, from: buffer)
                try await handler(converted, time.isFinite ? time : 0)
            } else {
                try await handler(buffer, time.isFinite ? time : 0)
            }
        }
        if reader.status == .failed { throw StorySpeechError.failed(reader.error?.localizedDescription ?? "the sound track could not be read") }
        return true
    }

    /// Pure: chunks of at most `maxChunk` seconds for the classic recogniser, cut in the quietest
    /// `window` within the last `search` seconds of each chunk (so a cut rarely lands in a word).
    static func chunks(duration: Double, levels: [Double], window: Double = 0.25, maxChunk: Double = 50, search: Double = 8) -> [VideoTimeRange] {
        // An infinite or absurd duration (a damaged file) would make chunks forever; no real clip runs past a day.
        guard duration > 0, duration.isFinite else { return [] }
        let duration = min(duration, Double(VideoSeconds.maximum))
        var result: [VideoTimeRange] = []
        var start = 0.0
        while duration - start > maxChunk {
            let ideal = start + maxChunk
            var cut = ideal
            if !levels.isEmpty, window > 0 {
                let lo = max(0, Int(((ideal - search) / window).rounded(.down)))
                let hi = min(levels.count - 1, Int((ideal / window).rounded(.down)) - 1)
                if lo <= hi {
                    var best = lo
                    for index in lo...hi where levels[index] < levels[best] { best = index }
                    cut = (Double(best) + 0.5) * window
                }
            }
            if cut <= start + 1 { cut = ideal }
            result.append(VideoTimeRange(start: start, end: cut))
            start = cut
        }
        result.append(VideoTimeRange(start: start, end: duration))
        return result
    }

    /// Pure: dBFS per window from float samples.
    static func level(_ samples: UnsafeBufferPointer<Float>) -> Double {
        guard !samples.isEmpty else { return -160 }
        var sum: Float = 0
        for value in samples { sum += value * value }
        let rms = (sum / Float(samples.count)).squareRoot()
        return rms > 0 ? max(-160, 20 * log10(Double(rms))) : -160
    }
}

// MARK: - Sound classification (Apple's built-in on-device classifier)

/// Pure: a sound profile from per-window classifications and levels.
enum StorySoundClassifier {
    static func isSpeech(_ label: String) -> Bool {
        ["speech", "conversation", "narration", "monologue", "child_speech", "shout", "yell", "whisper"].contains { label.contains($0) }
    }

    static func profile(windows: [[String: Double]], levels: [Double]) -> StorySoundProfile {
        var profile = StorySoundProfile()
        profile.peakLevel = levels.max() ?? -160
        guard !windows.isEmpty else { return profile }
        profile.classified = true
        var speech = 0, music = 0, wind = 0
        for window in windows {
            let s = window.filter { isSpeech($0.key) }.values.max() ?? 0
            let m = window.filter { $0.key.contains("music") || $0.key == "singing" }.values.max() ?? 0
            let w = window.filter { $0.key.contains("wind") }.values.max() ?? 0
            if s >= 0.4 { speech += 1 }
            if m >= 0.5 { music += 1 }
            if w >= 0.4 { wind += 1 }
        }
        let n = Double(windows.count)
        profile.speech = Double(speech) / n
        profile.music = Double(music) / n
        profile.wind = Double(wind) / n
        return profile
    }
}

private final class StorySoundObserver: NSObject, SNResultsObserving {
    private let lock = NSLock()
    private var collected: [[String: Double]] = []

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let result = result as? SNClassificationResult else { return }
        var window: [String: Double] = [:]
        for classification in result.classifications.prefix(8) {
            window[classification.identifier] = classification.confidence
        }
        lock.lock()
        collected.append(window)
        lock.unlock()
    }

    func request(_ request: SNRequest, didFailWithError error: Error) {}
    func requestDidComplete(_ request: SNRequest) {}

    var windows: [[String: Double]] {
        lock.lock()
        defer { lock.unlock() }
        return collected
    }
}

enum StorySoundScan {
    static let window = 0.25

    /// One pass over the sound track: levels per 0.25 s and the built-in sound classifier.
    static func scan(_ asset: AVAsset) async throws -> (profile: StorySoundProfile, levels: [Double], hasAudio: Bool) {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false) else {
            return (StorySoundProfile(), [], false)
        }
        let analyzer = SNAudioStreamAnalyzer(format: format)
        let observer = StorySoundObserver()
        var classifierOn = false
        if let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) {
            classifierOn = (try? analyzer.add(request, withObserver: observer)) != nil
        }
        var levels: [Double] = []
        var pending: [Float] = []
        let perWindow = Int(16_000 * window)
        var position: AVAudioFramePosition = 0
        let hasAudio = try await StoryAudio.read(asset, format: format) { buffer, _ in
            if let data = buffer.floatChannelData?[0] {
                pending.append(contentsOf: UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
                while pending.count >= perWindow {
                    levels.append(pending.prefix(perWindow).withUnsafeBufferPointer { StoryAudio.level($0) })
                    pending.removeFirst(perWindow)
                }
            }
            if classifierOn { analyzer.analyze(buffer, atAudioFramePosition: position) }
            position += AVAudioFramePosition(buffer.frameLength)
        }
        if !pending.isEmpty { levels.append(pending.withUnsafeBufferPointer { StoryAudio.level($0) }) }
        if classifierOn { analyzer.completeAnalysis() }
        guard hasAudio else { return (StorySoundProfile(), [], false) }
        return (StorySoundClassifier.profile(windows: classifierOn ? observer.windows : [], levels: levels), levels, true)
    }
}

// MARK: - Engines

/// SFSpeechRecognizer, forced on-device, fed in chunks cut at quiet moments.
struct StoryClassicEngine {
    static let name = "SFSpeechRecognizer (on-device)"

    func transcribe(_ asset: AVAsset, duration: Double, locale: Locale, levels: [Double],
                    progress: @escaping (Double) -> Void, heard: @escaping (String) -> Void = { _ in }) async throws -> (words: [StoryWord], failedChunks: Int) {
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            throw StorySpeechError.languageNotOnDevice(StorySpeechLanguages.name(locale.identifier))
        }
        recognizer.queue = OperationQueue()
        let chunks = StoryAudio.chunks(duration: duration, levels: levels, window: StorySoundScan.window)
        var words: [StoryWord] = []
        var failures: [Error] = []
        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            do {
                let chunkWords = try await recognize(asset, chunk: chunk, recognizer: recognizer)
                words += chunkWords
                if let last = StorySentences.sentences(chunkWords).last { heard(last.text) }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failures.append(error)
            }
            progress(Double(index + 1) / Double(chunks.count))
        }
        if words.isEmpty, failures.count == chunks.count, let first = failures.first, !Self.isNoSpeech(first) {
            throw StorySpeechError.failed(first.localizedDescription)
        }
        return (words, Self.failedChunkCount(failures))
    }

    /// Chunks the recogniser failed on (silence is not a failure): a transcript with holes is used
    /// for this run but not cached, so the video is listened to again next time.
    static func failedChunkCount(_ failures: [Error]) -> Int {
        failures.filter { !isNoSpeech($0) && !($0 is CancellationError) }.count
    }

    static func isNoSpeech(_ error: Error) -> Bool {
        let ns = error as NSError
        return ns.domain == "kAFAssistantErrorDomain" && (ns.code == 1110 || ns.code == 203)
    }

    private func recognize(_ asset: AVAsset, chunk: VideoTimeRange, recognizer: SFSpeechRecognizer) async throws -> [StoryWord] {
        let request = SFSpeechAudioBufferRecognitionRequest()
        // Never a server: the request fails instead when the language is not on the device.
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.taskHint = .dictation
        if #available(iOS 16.0, *) { request.addsPunctuation = true }
        let box = StoryRecognitionBox()
        let task = recognizer.recognitionTask(with: request) { result, error in box.handle(result, error) }
        return try await withTaskCancellationHandler {
            let range = CMTimeRange(start: CMTime(seconds: chunk.start, preferredTimescale: 600),
                                    end: CMTime(seconds: chunk.end, preferredTimescale: 600))
            do {
                try await StoryAudio.read(asset, format: request.nativeAudioFormat, range: range) { buffer, _ in
                    request.append(buffer)
                }
            } catch {
                task.cancel()
                throw error
            }
            request.endAudio()
            guard let result = try await box.wait() else { return [] }
            return result.bestTranscription.segments.map { segment in
                StoryWord(segment.substring, chunk.start + segment.timestamp, chunk.start + segment.timestamp + segment.duration,
                          confidence: segment.confidence > 0 ? Double(segment.confidence) : nil)
            }
        } onCancel: {
            task.cancel()
        }
    }
}

/// Bridges the recogniser's callback to async/await (resumes exactly once).
private final class StoryRecognitionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var outcome: Result<SFSpeechRecognitionResult?, Error>?
    private var continuation: CheckedContinuation<SFSpeechRecognitionResult?, Error>?

    func handle(_ result: SFSpeechRecognitionResult?, _ error: Error?) {
        let value: Result<SFSpeechRecognitionResult?, Error>
        if let result, result.isFinal {
            value = .success(result)
        } else if let error {
            value = StoryClassicEngine.isNoSpeech(error) ? .success(nil) : .failure(error)
        } else {
            return
        }
        lock.lock()
        guard outcome == nil else { lock.unlock(); return }
        outcome = value
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(with: value)
    }

    func wait() async throws -> SFSpeechRecognitionResult? {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if let outcome {
                lock.unlock()
                continuation.resume(with: outcome)
            } else {
                self.continuation = continuation
                lock.unlock()
            }
        }
    }
}

/// SpeechAnalyzer + SpeechTranscriber (iOS/iPadOS 26+), only with assets already on the device.
@available(iOS 26.0, *)
struct StoryAnalyzerEngine {
    static let name = "SpeechAnalyzer (on-device)"

    static func installedLocales() async -> [Locale] {
        guard SpeechTranscriber.isAvailable else { return [] }
        return await SpeechTranscriber.installedLocales
    }

    static func isInstalled(_ locale: Locale) async -> Bool {
        let wanted = locale.identifier(.bcp47).lowercased()
        return await installedLocales().contains { $0.identifier(.bcp47).lowercased() == wanted }
    }

    func transcribe(_ asset: AVAsset, duration: Double, locale: Locale,
                    progress: @escaping (Double) -> Void, heard: @escaping (String) -> Void = { _ in }) async throws -> [StoryWord] {
        guard await Self.isInstalled(locale) else {
            throw StorySpeechError.languageNotOnDevice(StorySpeechLanguages.name(locale.identifier))
        }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: [.audioTimeRange, .transcriptionConfidence])
        let fallback = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: false)!
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) ?? fallback
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.prepareToAnalyze(in: format)
        // The track is read far faster than the analyzer listens: the reader waits while more than
        // `StoryAudioBacklog.limit` seconds are queued, so a long video never sits in memory whole.
        // (Never a dropping buffer policy: that would lose audio.)
        let (base, input) = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .unbounded)
        let backlog = StoryAudioBacklog()
        let stream = StoryCountingSequence(base: base, backlog: backlog)
        let collector = Task { () throws -> [StoryWord] in
            var words: [StoryWord] = []
            for try await result in transcriber.results where result.isFinal {
                let piece = Self.words(result.text, fallbackStart: result.range.start.seconds)
                words += piece
                if !piece.isEmpty { heard(piece.map(\.text).joined(separator: " ")) }
            }
            return words
        }
        return try await withTaskCancellationHandler {
            try await analyzer.start(inputSequence: stream)
            do {
                try await StoryAudio.read(asset, format: format) { buffer, time in
                    try await backlog.waitForRoom()
                    backlog.queued(seconds: Double(buffer.frameLength) / max(1, buffer.format.sampleRate))
                    input.yield(AnalyzerInput(buffer: buffer))
                    if duration > 0 { progress(min(0.99, time / duration)) }
                }
            } catch {
                input.finish()
                await analyzer.cancelAndFinishNow()
                collector.cancel()
                throw error
            }
            input.finish()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            progress(1)
            return try await collector.value
        } onCancel: {
            input.finish()
            collector.cancel()
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    /// Words with times from the attributed result text.
    static func words(_ text: AttributedString, fallbackStart: Double) -> [StoryWord] {
        var out: [StoryWord] = []
        for run in text.runs {
            let piece = String(text[run.range].characters)
            let trimmed = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let range = run.audioTimeRange, range.start.seconds.isFinite, range.end.seconds.isFinite {
                let confidence = run.transcriptionConfidence
                // A run can hold several words: share its time evenly.
                let parts = trimmed.split(separator: " ").map(String.init)
                let start = range.start.seconds, end = range.end.seconds
                let step = parts.isEmpty ? 0 : (end - start) / Double(parts.count)
                for (index, part) in parts.enumerated() {
                    out.append(StoryWord(part, start + step * Double(index), start + step * Double(index + 1), confidence: confidence))
                }
            } else if !out.isEmpty {
                out[out.count - 1].text += trimmed.first.map { ".,!?;:".contains($0) } == true ? trimmed : " " + trimmed
            } else {
                out.append(StoryWord(trimmed, fallbackStart, fallbackStart))
            }
        }
        return out
    }
}

/// Seconds of audio handed to the analyzer but not yet taken by it.
final class StoryAudioBacklog: @unchecked Sendable {
    static let limit: Double = 120
    private let lock = NSLock()
    private var waiting: [Double] = []
    private var total: Double = 0
    private var takenCount = 0

    var queuedSeconds: Double {
        lock.lock()
        defer { lock.unlock() }
        return total
    }

    private var taken: Int {
        lock.lock()
        defer { lock.unlock() }
        return takenCount
    }

    func queued(seconds: Double) {
        lock.lock()
        waiting.append(seconds)
        total += seconds
        lock.unlock()
    }

    func tookOne() {
        lock.lock()
        if !waiting.isEmpty { total = max(0, total - waiting.removeFirst()) }
        takenCount += 1
        lock.unlock()
    }

    /// Waits while more than `limit` seconds are queued. Throws when the consumer has taken nothing
    /// for `stallAfter` (the analyzer stopped: the caller falls back to the classic recogniser).
    func waitForRoom(limit: Double = StoryAudioBacklog.limit, poll: UInt64 = 100_000_000, stallAfter: Int = 300) async throws {
        var stalled = 0
        while queuedSeconds > limit {
            let before = taken
            try await Task.sleep(nanoseconds: poll)
            stalled = taken == before ? stalled + 1 : 0
            if stalled >= stallAfter { throw StorySpeechError.failed("the speech analyzer stopped taking audio") }
        }
    }
}

/// Passes an AsyncStream through and tells `backlog` each time the consumer takes an element.
struct StoryCountingSequence<Element>: AsyncSequence, @unchecked Sendable {
    let base: AsyncStream<Element>
    let backlog: StoryAudioBacklog

    struct AsyncIterator: AsyncIteratorProtocol {
        var base: AsyncStream<Element>.Iterator
        let backlog: StoryAudioBacklog

        mutating func next() async -> Element? {
            let element = await base.next()
            if element != nil { backlog.tookOne() }
            return element
        }
    }

    func makeAsyncIterator() -> AsyncIterator { AsyncIterator(base: base.makeAsyncIterator(), backlog: backlog) }
}

// MARK: - Transcriber

/// Transcribes one video: sound scan, then the best on-device engine for the chosen language(s).
struct StoryTranscriber {
    var store: StoryTranscriptStore = .shared
    /// The chosen language first; a second one is tried when the first understood little.
    var locales: [String]

    func transcript(for video: StoryVideo, asset: AVAsset, progress: @escaping (Double) -> Void,
                    heard: @escaping (String) -> Void = { _ in }) async throws -> StoryTranscript {
        let primary = locales.first ?? Locale.current.identifier
        if let cached = store.transcript(video: video.item.cacheKey, locale: primary) { return cached }
        progress(0.02)
        let scan = try await StorySoundScan.scan(asset)
        var transcript = StoryTranscript(key: video.item.cacheKey, locale: "", engine: "none", duration: video.duration,
                                         words: [], sound: scan.profile, note: scan.hasAudio ? scan.profile.note : .noAudioTrack,
                                         created: Date())
        progress(0.15)
        var complete = true
        if scan.hasAudio && scan.profile.worthTranscribing {
            var best: (words: [StoryWord], locale: String, engine: String, complete: Bool)?
            for (index, id) in locales.prefix(2).enumerated() {
                if index > 0, let best, Self.quality(best.words) >= 0.35 { break }
                let locale = Locale(identifier: id)
                let result = try await recognize(asset, duration: video.duration, locale: locale, levels: scan.levels, progress: { fraction in
                    progress(0.15 + 0.85 * (Double(index) + fraction) / Double(min(2, locales.count)))
                }, heard: heard)
                if best == nil || Self.quality(result.words) > Self.quality(best!.words) {
                    best = (result.words, id, result.engine, result.complete)
                }
            }
            if let best {
                complete = best.complete
                transcript.words = best.words
                transcript.locale = best.words.isEmpty ? "" : best.locale
                transcript.engine = best.engine
                if best.words.isEmpty, transcript.note == .speech { transcript.note = .noSpeech }
            }
        }
        // A pause or stop mid-video leaves a partial transcript: never kept as if it were the whole video.
        try Task.checkCancellation()
        progress(1)
        if complete { store.store(transcript, locale: primary) }
        return transcript
    }

    /// Words × confidence, per second of speech: compares two languages' attempts.
    static func quality(_ words: [StoryWord]) -> Double {
        guard !words.isEmpty else { return 0 }
        let confidences = words.compactMap(\.confidence)
        let mean = confidences.isEmpty ? 0.5 : confidences.reduce(0, +) / Double(confidences.count)
        return mean * min(1, Double(words.count) / 8)
    }

    private func recognize(_ asset: AVAsset, duration: Double, locale: Locale, levels: [Double],
                           progress: @escaping (Double) -> Void, heard: @escaping (String) -> Void) async throws -> (words: [StoryWord], engine: String, complete: Bool) {
        if #available(iOS 26.0, *), await StoryAnalyzerEngine.isInstalled(locale) {
            do {
                let words = try await StoryAnalyzerEngine().transcribe(asset, duration: duration, locale: locale, progress: progress, heard: heard)
                return (words, StoryAnalyzerEngine.name, true)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Fall through to the classic on-device recogniser (still never a server).
            }
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { throw StorySpeechError.notAuthorized }
        let result = try await StoryClassicEngine().transcribe(asset, duration: duration, locale: locale, levels: levels, progress: progress, heard: heard)
        return (result.words, StoryClassicEngine.name, result.failedChunks == 0)
    }
}
