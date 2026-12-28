import Foundation
import AVFoundation
import Speech

// Video editor: captions from on-device speech recognition ONLY. Every request sets
// `requiresOnDeviceRecognition = true`; when the language has no on-device recogniser the app says so and
// stops. There is no server fallback, ever.

struct EditorWord: Hashable, Sendable {
    var text: String
    /// Timeline seconds.
    var start: Double
    var end: Double
}

enum EditorCaptionError: LocalizedError, Equatable {
    case notAuthorized
    case languageNotOnDevice(String)
    case nothingToListen
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notAuthorized:
            return "Speech recognition is not allowed for this app. You can allow it in Settings › Privacy & Security › Speech Recognition."
        case .languageNotOnDevice(let language):
            return "On-device recognition for \(language) is not installed on this device. Captions are only made on the device, so none were made. Choose another language, or install it for Dictation in Settings."
        case .nothingToListen:
            return "No clip in the project plays sound."
        case .failed(let reason):
            return PlainError.line("Captions couldn't be made. Your project is unchanged; try again.", detail: reason)
        }
    }
}

enum EditorCaptionGrouping {
    /// Pure: words into caption lines of at most `maxCharacters` and `maxSeconds`, breaking at pauses longer
    /// than `pause` and after sentence ends.
    static func group(_ words: [EditorWord], maxCharacters: Int = 42, maxSeconds: Double = 6, pause: Double = 0.7) -> [EditorWord] {
        var result: [EditorWord] = []
        var current: [EditorWord] = []
        func flush() {
            guard let first = current.first, let last = current.last else { return }
            result.append(EditorWord(text: current.map(\.text).joined(separator: " "), start: first.start, end: max(last.end, first.start + 0.3)))
            current.removeAll()
        }
        for word in words.sorted(by: { $0.start < $1.start }) {
            let trimmed = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let last = current.last, let first = current.first {
                let length = current.map(\.text).joined(separator: " ").count + 1 + trimmed.count
                let endsSentence = [".", "?", "!"].contains { last.text.hasSuffix($0) }
                if word.start - last.end > pause || length > maxCharacters || word.end - first.start > maxSeconds || endsSentence {
                    flush()
                }
            }
            current.append(EditorWord(text: trimmed, start: word.start, end: word.end))
        }
        flush()
        // Lines never overlap.
        for index in result.indices.dropLast() where result[index].end > result[index + 1].start {
            result[index].end = result[index + 1].start
        }
        return result
    }
}

enum EditorCaptioner {
    struct Language: Hashable, Identifiable, Sendable {
        var identifier: String
        var name: String
        var id: String { identifier }
    }

    /// Languages with an on-device recogniser on this device.
    static func installedLanguages() -> [Language] {
        SFSpeechRecognizer.supportedLocales().compactMap { locale in
            guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else { return nil }
            let name = Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
            return Language(identifier: locale.identifier, name: name)
        }.sorted { $0.name < $1.name }
    }

    static func authorize() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
            }
        default: return false
        }
    }

    /// What to listen to: storyline clips that play their sound, voice-overs and detached clip sound.
    struct Source: Sendable {
        var media: EditorMediaRef
        var sourceRange: EditorTimeRange
        var speed: Double
        var anchor: EditorAnchor
        /// Timeline start of the piece.
        var timelineStart: EditorTime
    }

    static func sources(_ project: EditorProject) -> [Source] {
        let layout = project.layout
        var result: [Source] = []
        for (index, clip) in project.clips.enumerated() where clip.playsOwnAudio {
            result.append(Source(media: clip.media, sourceRange: clip.sourceRange, speed: clip.speed,
                                 anchor: EditorAnchor(clipID: clip.id, offset: .zero), timelineStart: layout.starts[index]))
        }
        for item in project.audio where !item.audio.muted && (item.role == .voiceOver || item.role == .detached) {
            result.append(Source(media: item.media, sourceRange: item.sourceRange, speed: item.speed, anchor: item.anchor,
                                 timelineStart: project.time(of: item.anchor, in: layout)))
        }
        return result
    }

    /// Recognises the project's speech and returns caption segments anchored to their clips, with how many
    /// parts (up to 50 s each) could not be recognised: one such part no longer loses every other caption.
    static func captions(for project: EditorProject, languageIdentifier: String, resolver: EditorMediaResolving,
                         progress: @escaping @Sendable (Double) -> Void) async throws -> (captions: [EditorCaption], failedParts: Int) {
        let locale = Locale(identifier: languageIdentifier)
        let name = Locale.current.localizedString(forIdentifier: languageIdentifier) ?? languageIdentifier
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            throw EditorCaptionError.languageNotOnDevice(name)
        }
        guard await authorize() else { throw EditorCaptionError.notAuthorized }
        recognizer.queue = OperationQueue()
        let pieces = sources(project)
        guard !pieces.isEmpty else { throw EditorCaptionError.nothingToListen }
        let layout = project.layout
        var captions: [EditorCaption] = []
        var failedParts = 0
        var firstError: Error?
        for (index, piece) in pieces.enumerated() {
            try Task.checkCancellation()
            guard let asset = try? await resolver.asset(for: piece.media) else { continue }
            var words: [EditorWord] = []
            // Chunks of at most 50 s of source.
            var chunkStart = piece.sourceRange.start
            while chunkStart < piece.sourceRange.end {
                try Task.checkCancellation()
                let chunkEnd = Swift.min(piece.sourceRange.end, chunkStart + EditorTime(seconds: 50))
                let found: [EditorWord]
                do {
                    found = try await recognize(asset, range: EditorTimeRange(start: chunkStart, end: chunkEnd), recognizer: recognizer)
                } catch {
                    try rethrowIfStopped(error)
                    failedParts += 1
                    firstError = firstError ?? error
                    chunkStart = chunkEnd
                    continue
                }
                for word in found {
                    // Source seconds -> timeline seconds.
                    let localStart = (word.start - piece.sourceRange.start.seconds) / piece.speed
                    let localEnd = (word.end - piece.sourceRange.start.seconds) / piece.speed
                    words.append(EditorWord(text: word.text, start: piece.timelineStart.seconds + localStart,
                                            end: piece.timelineStart.seconds + localEnd))
                }
                chunkStart = chunkEnd
            }
            for line in EditorCaptionGrouping.group(words) {
                let start = EditorTime(seconds: line.start)
                let anchor = project.anchor(at: start, in: layout)
                captions.append(EditorCaption(anchor: anchor, duration: EditorTime(seconds: max(0.3, line.end - line.start)), text: line.text))
            }
            progress(Double(index + 1) / Double(pieces.count))
        }
        if captions.isEmpty, let firstError { throw firstError }
        return (captions, failedParts)
    }

    /// A stop (Cancel, or the editor closing) ends the whole job; any other error is one part's own trouble.
    static func rethrowIfStopped(_ error: Error) throws {
        if error is CancellationError || Task.isCancelled { throw CancellationError() }
    }

    /// What Make Captions says when it is done.
    static func madeLine(count: Int, failedParts: Int) -> String {
        guard count > 0 else { return "No speech was recognized." }
        let failed = failedParts > 0
            ? " \(failedParts == 1 ? "1 part" : "\(failedParts) parts") couldn\u{2019}t be recognized and \(failedParts == 1 ? "has" : "have") no captions."
            : ""
        return "Made \(CountText.of(count, "caption")) on this device.\(failed) Check and edit them in Captions."
    }

    /// Words in source seconds.
    private static func recognize(_ asset: AVAsset, range: EditorTimeRange, recognizer: SFSpeechRecognizer) async throws -> [EditorWord] {
        let request = SFSpeechAudioBufferRecognitionRequest()
        // Never a server: the request fails instead when the language is not on the device.
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.taskHint = .dictation
        request.addsPunctuation = true
        let format = request.nativeAudioFormat
        let box = RecognitionBox()
        let task = recognizer.recognitionTask(with: request) { result, error in box.handle(result, error) }
        box.task = task
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false) else {
            task.cancel()
            throw EditorCaptionError.failed("audio format")
        }
        let converter = (format.commonFormat == .pcmFormatFloat32 && format.channelCount == 1) ? nil : AVAudioConverter(from: mono, to: format)
        do {
            _ = try await EditorAudioReader.read(asset, sampleRate: format.sampleRate, range: range.cmTimeRange) { samples, _ in
                guard let buffer = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(samples.count)),
                      let channel = buffer.floatChannelData?[0] else { return }
                buffer.frameLength = AVAudioFrameCount(samples.count)
                samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
                if let converter, let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameCapacity) {
                    try converter.convert(to: converted, from: buffer)
                    request.append(converted)
                } else {
                    request.append(buffer)
                }
            }
        } catch {
            task.cancel()
            throw error
        }
        request.endAudio()
        // Cancel stops the recogniser now instead of waiting for it to end by itself.
        let recognized = try await withTaskCancellationHandler {
            try await box.wait()
        } onCancel: {
            box.cancelTask()
        }
        guard let result = recognized else { return [] }
        return result.bestTranscription.segments.map {
            EditorWord(text: $0.substring, start: range.start.seconds + $0.timestamp, end: range.start.seconds + $0.timestamp + $0.duration)
        }
    }

    /// Bridges the recogniser's callback to async (resumes once).
    private final class RecognitionBox: @unchecked Sendable {
        private let lock = NSLock()
        private var outcome: Result<SFSpeechRecognitionResult?, Error>?
        private var continuation: CheckedContinuation<SFSpeechRecognitionResult?, Error>?
        var task: SFSpeechRecognitionTask? {
            get { lock.lock(); defer { lock.unlock() }; return storedTask }
            set { lock.lock(); storedTask = newValue; lock.unlock() }
        }
        private var storedTask: SFSpeechRecognitionTask?

        func cancelTask() {
            task?.cancel()
        }

        func handle(_ result: SFSpeechRecognitionResult?, _ error: Error?) {
            let value: Result<SFSpeechRecognitionResult?, Error>
            if let result, result.isFinal {
                value = .success(result)
            } else if let error {
                let ns = error as NSError
                // "No speech detected" is not a failure.
                let noSpeech = ns.domain == "kAFAssistantErrorDomain" && (ns.code == 1110 || ns.code == 203)
                value = noSpeech ? .success(nil) : .failure(EditorCaptionError.failed(error.localizedDescription))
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
}
