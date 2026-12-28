import AVFoundation
import Combine
import Foundation
import Speech
import UIKit

/// The speaking and listening engine for Language Animals.
///
/// Privacy rules this file keeps, because the app is for children:
/// - The microphone and speech recognition are only ever asked for when a grown-up has turned speaking on.
/// - Speech is recognised ON THE DEVICE or not at all (`requiresOnDeviceRecognition` is always true).
///   A language with no on-device recogniser gets "listen and compare" instead, with no right-or-wrong claim.
/// - The recording lives in memory only, is never written to disk, and is wiped by `stopEverything()`.
/// - Nothing is logged, counted or sent anywhere.
@MainActor
final class SpeechCoach: NSObject, ObservableObject {

    enum State: Equatable {
        /// A grown-up has not turned speaking on. Only "hear it" works.
        case off
        /// Speaking is on but the microphone has not been allowed yet: the first tap shows the system question.
        case needsGrownUp
        /// The microphone was refused. A grown-up can change that in the Settings app.
        case denied
        case ready
        case listening
        case thinking
        /// `attempt` holds what happened.
        case result
        /// No microphone, or the app is missing its microphone permission wording.
        case unavailable
    }

    struct Attempt: Equatable {
        enum Kind: Equatable {
            /// Recognised on the device; `score` is set.
            case recognised
            /// No recogniser for this language (or it heard speech it could not turn into words):
            /// the child listens to both and decides. `score` is nil. No correctness claim.
            case compareOnly
        }
        let target: String
        let kind: Kind
        /// Best transcription. Empty in `compareOnly`.
        let heard: String
        let alternatives: [String]
        let segments: [PronunciationScore.Segment]
        let score: PronunciationScore.Result?
        /// Rhythm likeness to the model voice, 0...1, in `compareOnly` when there is a model voice. Not correctness.
        let rhythmLikeness: Double?
        /// The microphone picked up no voice. Say "let's try once more".
        let wasTooQuiet: Bool
        /// `playBack()` will work.
        let hasRecording: Bool
    }

    @Published private(set) var state: State = .off
    @Published private(set) var attempt: Attempt?
    /// The model voice is talking.
    @Published private(set) var isSpeaking = false
    /// The child's recording is playing.
    @Published private(set) var isPlayingBack = false
    /// Microphone loudness while listening, 0...1, for the listening animation.
    @Published private(set) var inputLevel: Double = 0

    /// Turn off to skip measuring the model voice's rhythm (uses `AVSpeechSynthesizer.write`).
    static var measuresModelRhythm = true

    static let normalRate: Float = 0.45
    static let slowRate: Float = 0.3

    private let synthesizer = AVSpeechSynthesizer()
    /// The utterance being said, held (not just its address) so a new utterance made at the same address
    /// can never be mistaken for it when the old one's "finished" or "cancelled" arrives late.
    private var currentUtterance: AVSpeechUtterance?
    private var playRecordingAfterSpeech = false
    private var player: AVAudioPlayer?
    private var capture = AudioCapture()
    private var recordedSamples: [Float] = []
    private var recordedRate: Double = 0
    private var generation = 0
    private var stopRequested = false
    private var speakingEnabled = false
    private var rhythmWriter: AVSpeechSynthesizer?
    private var observers: [NSObjectProtocol] = []

    /// Every coach there is, held weakly, so the animals' recordings can keep quiet while any of them is at work.
    private static let live = NSHashTable<SpeechCoach>.weakObjects()
    /// The microphone is open, or this coach is talking or playing a recording back.
    var isBusy: Bool { state == .listening || state == .thinking || isSpeaking || isPlayingBack }
    /// True while any coach is busy: animal sounds (AnimalSoundPlayer) do not play then.
    static var anyBusy: Bool { live.allObjects.contains { $0.isBusy } }

    override init() {
        super.init()
        Self.live.add(self)
        synthesizer.delegate = self
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let began = raw == AVAudioSession.InterruptionType.began.rawValue
            Task { @MainActor [weak self] in
                if began { self?.interrupted() }
            }
        })
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.interrupted() }
        })
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: Availability

    private nonisolated static let voiceLock = NSLock()
    private nonisolated(unsafe) static var voiceChoices: [String: AVSpeechSynthesisVoice] = [:]

    /// The one voice for a language, the same on every screen: the first code that has a voice ("es-MX", then
    /// "es-US", then any "es"), and for that code the best quality, then the device's own usual voice for it,
    /// then the first by name. The choice is kept, so a language never changes voice while the app is open.
    nonisolated static func voice(for languageVoices: [String]) -> AVSpeechSynthesisVoice? {
        // No codes (Belize Kriol and the other languages that never have a voice): nothing to look for.
        guard !languageVoices.isEmpty else { return nil }
        let key = languageVoices.joined(separator: ",")
        let now = Date()
        voiceLock.lock()
        if let kept = voiceChoices[key] { voiceLock.unlock(); return kept }
        // Asking the system for its voices is slow, and screens ask often. A language found to have no voice
        // is not looked up again for a few seconds; after that it is, in case one has been added in Settings.
        if let missed = voiceMisses[key], abs(now.timeIntervalSince(missed)) < voiceMissSeconds {
            voiceLock.unlock()
            return nil
        }
        voiceLock.unlock()
        let found = findVoice(for: languageVoices)
        voiceLock.lock()
        if let found {
            voiceChoices[key] = found
            voiceMisses[key] = nil
        } else {
            voiceMisses[key] = now
        }
        voiceLock.unlock()
        return found
    }

    private nonisolated(unsafe) static var voiceMisses: [String: Date] = [:]
    private nonisolated static let voiceMissSeconds: TimeInterval = 8

    private nonisolated static func findVoice(for languageVoices: [String]) -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter {
            !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice)
        }
        for code in languageVoices {
            let wanted = code.replacingOccurrences(of: "_", with: "-").lowercased()
            let matches = voices.filter {
                let language = $0.language.lowercased()
                return wanted.contains("-") ? language == wanted : (language == wanted || language.hasPrefix(wanted + "-"))
            }
            guard !matches.isEmpty else { continue }
            let usual = AVSpeechSynthesisVoice(language: code)?.identifier
            return pickVoice(matches.map { ($0.identifier, $0.quality.rawValue) }, usual: usual)
                .flatMap { id in matches.first { $0.identifier == id } }
        }
        return nil
    }

    /// Which of the voices that fit (identifier, quality) is used. Always the same answer for the same list,
    /// in any order: better quality first with the robotic Eloquence voices last, then the usual voice, then by name.
    nonisolated static func pickVoice(_ voices: [(id: String, quality: Int)], usual: String?) -> String? {
        func rank(_ voice: (id: String, quality: Int)) -> Int {
            voice.quality * 10 - (voice.id.contains("eloquence") ? 100 : 0)
        }
        return voices.sorted { a, b in
            if rank(a) != rank(b) { return rank(a) > rank(b) }
            if (a.id == usual) != (b.id == usual) { return a.id == usual }
            return a.id < b.id
        }.first?.id
    }

    /// False for Belize Kriol and for any language whose voice is not on this device.
    nonisolated static func hasVoice(for languageVoices: [String]) -> Bool {
        voice(for: languageVoices) != nil
    }

    /// The first locale that this device can recognise WITHOUT sending audio anywhere. Nil means "compare only".
    nonisolated static func onDeviceRecognizer(for localeCandidates: [String]) -> SFSpeechRecognizer? {
        for identifier in localeCandidates {
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: identifier)),
                  recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else { continue }
            return recognizer
        }
        return nil
    }

    private nonisolated static func hasUsageDescription(_ key: String) -> Bool {
        guard let text = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return false }
        return !text.isEmpty
    }

    // MARK: Permissions

    /// Works out the resting state WITHOUT ever showing a system question. Call when the screen appears
    /// and whenever the grown-up setting changes.
    func refresh(speakingEnabled: Bool) {
        self.speakingEnabled = speakingEnabled
        if !speakingEnabled {
            if state == .listening || state == .thinking { cancelListening() }
            wipeRecording()
            attempt = nil
            state = .off
            return
        }
        guard state != .listening, state != .thinking, state != .result else { return }
        state = restingState()
    }

    private func restingState() -> State {
        guard speakingEnabled else { return .off }
        // Asking for the microphone without the wording in Info.plist would end the app, so never do it.
        guard Self.hasUsageDescription("NSMicrophoneUsageDescription") else { return .unavailable }
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .ready
        case .denied: return .denied
        case .undetermined: return .needsGrownUp
        @unknown default: return .unavailable
        }
    }

    /// Shows the system microphone question if it has never been answered. Does nothing, and asks nothing,
    /// unless a grown-up has turned speaking on.
    @discardableResult
    func requestPermissions(speakingEnabled: Bool) async -> State {
        self.speakingEnabled = speakingEnabled
        var resting = restingState()
        if resting == .needsGrownUp {
            let granted = await Self.askForMicrophone()
            resting = granted ? .ready : .denied
        }
        if state != .listening && state != .thinking && state != .result { state = resting }
        return resting
    }

    private nonisolated static func askForMicrophone() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    /// True when speech recognition is allowed. Asks once if it has never been answered. Only called from `listen`,
    /// which has already checked that speaking is on.
    private nonisolated static func speechRecognitionAllowed() async -> Bool {
        guard hasUsageDescription("NSSpeechRecognitionUsageDescription") else { return false }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        default: return false
        }
    }

    // MARK: Hear it

    /// Says `text` in the first available voice from the list. Returns false when there is no voice
    /// (always for Belize Kriol) or while the microphone is in use.
    @discardableResult
    func say(_ text: String, languageVoices: [String], slow: Bool = false) -> Bool {
        say(text, languageVoices: languageVoices, slow: slow, thenPlayRecording: false)
    }

    /// For "listen and compare": the model voice, then the child's own recording straight after.
    /// With no model voice it plays just the recording. Returns false when there is nothing to play.
    @discardableResult
    func playModelThenMine(_ text: String, languageVoices: [String]) -> Bool {
        if say(text, languageVoices: languageVoices, slow: false, thenPlayRecording: true) { return true }
        return playBack()
    }

    private func say(_ text: String, languageVoices: [String], slow: Bool, thenPlayRecording: Bool) -> Bool {
        guard state != .listening, state != .thinking else { return false }
        guard !text.isEmpty, let voice = Self.voice(for: languageVoices) else { return false }
        stopSounds()
        useSession(recording: false)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = slow ? Self.slowRate : Self.normalRate
        currentUtterance = utterance
        playRecordingAfterSpeech = thenPlayRecording
        isSpeaking = true
        synthesizer.speak(utterance)
        watchSpeech(utterance, waited: 0, limit: 20 + Double(text.count) * 0.6)
        return true
    }

    /// The system voice now and then never says that it has finished (an interruption, a voice that failed to
    /// load). Then `isSpeaking` would stay true for ever and keep the animals' calls quiet: once the voice has
    /// gone quiet, or after a generous limit, the utterance is treated as finished.
    private func watchSpeech(_ utterance: AVSpeechUtterance, waited: Double, limit: Double) {
        let step = waited == 0 ? 4.0 : 1.5
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(step * 1_000_000_000))
            guard let self = self, self.currentUtterance === utterance else { return }
            let total = waited + step
            if self.synthesizer.isSpeaking && total < limit {
                self.watchSpeech(utterance, waited: total, limit: limit)
                return
            }
            let stuck = self.synthesizer.isSpeaking
            if stuck { self.synthesizer.stopSpeaking(at: .immediate) }
            self.speechEnded(utterance, cancelled: stuck)
        }
    }

    // MARK: Hear myself

    /// Plays the child's last recording. Returns false when there is none.
    @discardableResult
    func playBack() -> Bool {
        guard state != .listening, state != .thinking, !recordedSamples.isEmpty, recordedRate > 0 else { return false }
        stopSounds()
        useSession(recording: false)
        let data = Self.wavData(samples: recordedSamples, sampleRate: recordedRate)
        guard let newPlayer = try? AVAudioPlayer(data: data, fileTypeHint: AVFileType.wav.rawValue) else { return false }
        newPlayer.delegate = self
        player = newPlayer
        isPlayingBack = newPlayer.play()
        if !isPlayingBack { player = nil }
        return isPlayingBack
    }

    private func stopSounds() {
        playRecordingAfterSpeech = false
        currentUtterance = nil
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        isSpeaking = false
        player?.stop()
        player = nil
        isPlayingBack = false
    }

    // MARK: Say it

    /// Listens to the child for up to `maxSeconds` (it stops sooner once they have finished talking),
    /// then publishes an `Attempt` and moves to `.result`.
    ///
    /// - Parameters:
    ///   - target: the word or phrase the child is trying to say.
    ///   - languageCode: "es", "pt", "fr", "it", "ru", "he" or "bzj", for comparing text.
    ///   - localeCandidates: recognition locales to try, best first. Empty means compare only.
    ///   - modelVoices: the model voice codes, used only to measure rhythm in compare-only mode.
    ///   - speakingEnabled: the grown-up setting. When false this does nothing and asks for nothing.
    func listen(target: String, languageCode: String, localeCandidates: [String], modelVoices: [String] = [],
                speakingEnabled: Bool, maxSeconds: TimeInterval = 4) async {
        self.speakingEnabled = speakingEnabled
        guard speakingEnabled else { refresh(speakingEnabled: false); return }
        guard state != .listening, state != .thinking else { return }

        generation += 1
        let mine = generation
        stopSounds()

        let resting = await requestPermissions(speakingEnabled: true)
        guard generation == mine else { return }
        guard resting == .ready else { state = resting; attempt = nil; return }

        // On-device recognition, or none at all.
        var request: SFSpeechAudioBufferRecognitionRequest?
        var task: SFSpeechRecognitionTask?
        let heardBox = HeardBox()
        if let recognizer = Self.onDeviceRecognizer(for: localeCandidates) {
            let allowed = await Self.speechRecognitionAllowed()
            guard generation == mine else { return }
            if allowed {
                let newRequest = SFSpeechAudioBufferRecognitionRequest()
                newRequest.requiresOnDeviceRecognition = true   // Audio never leaves the device.
                newRequest.shouldReportPartialResults = true
                newRequest.addsPunctuation = false
                newRequest.contextualStrings = [target]
                request = newRequest
                task = Self.startRecognition(recognizer, newRequest, heardBox)
            }
        }

        wipeRecording()
        attempt = nil
        capture = AudioCapture()
        AnimalSoundPlayer.shared.stop()   // never an animal's call into the microphone
        do {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try AVAudioSession.sharedInstance().setActive(true)
            try capture.start(request: request, maxSeconds: maxSeconds + 1)
        } catch {
            task?.cancel()
            _ = capture.stop()
            useSession(recording: false)
            state = .unavailable
            return
        }

        state = .listening
        stopRequested = false
        let started = Date()
        while generation == mine, !stopRequested {
            // A cancelled task's sleep returns at once: without this the loop would spin on the main thread.
            if Task.isCancelled {
                cancelListening()
                task?.cancel()
                state = restingState()
                return
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
            let elapsed = Date().timeIntervalSince(started)
            let now = capture.snapshot()
            inputLevel = now.level
            if elapsed >= maxSeconds { break }
            // The child has spoken and then gone quiet: no need to wait out the clock.
            if now.heardVoice && now.quietFor > 0.9 && elapsed > 1.2 { break }
        }
        let recording = capture.stop()
        request?.endAudio()
        inputLevel = 0
        guard generation == mine else { task?.cancel(); return }

        state = .thinking
        useSession(recording: false)
        if task != nil {
            let waitStarted = Date()
            while generation == mine, !heardBox.isFinished, !Task.isCancelled, Date().timeIntervalSince(waitStarted) < 3 {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        task?.cancel()
        guard generation == mine else { return }

        recordedSamples = recording.samples
        recordedRate = recording.sampleRate
        let hasRecording = !recording.samples.isEmpty && recording.sampleRate > 0
        let heard = heardBox.latest

        let result: Attempt
        if task != nil, let heard, !heard.text.isEmpty {
            let score = PronunciationScore.score(target: target, heard: heard.text, alternatives: heard.alternatives,
                                                 confidences: heard.segments.map { $0.confidence }, languageCode: languageCode)
            result = Attempt(target: target, kind: .recognised, heard: heard.text, alternatives: heard.alternatives,
                             segments: heard.segments, score: score, rhythmLikeness: nil,
                             wasTooQuiet: false, hasRecording: hasRecording)
        } else if task != nil, !recording.heardVoice {
            // A recogniser was listening and there was no voice: a gentle "try once more".
            let score = PronunciationScore.score(target: target, heard: "", languageCode: languageCode)
            result = Attempt(target: target, kind: .recognised, heard: "", alternatives: [], segments: [], score: score,
                             rhythmLikeness: nil, wasTooQuiet: true, hasRecording: hasRecording)
        } else {
            // No recogniser for this language (or it could not make words of what it heard): no right-or-wrong claim.
            var rhythm: Double?
            if recording.heardVoice, Self.measuresModelRhythm {
                let model = await modelLoudness(of: target, voices: modelVoices)
                guard generation == mine else { return }
                if !model.isEmpty {
                    let child = PronunciationScore.loudnessEnvelope(samples: recording.samples, sampleRate: recording.sampleRate)
                    rhythm = PronunciationScore.rhythmLikeness(model: model, child: child)
                }
            }
            result = Attempt(target: target, kind: .compareOnly, heard: "", alternatives: [], segments: [], score: nil,
                             rhythmLikeness: rhythm, wasTooQuiet: !recording.heardVoice, hasRecording: hasRecording)
        }
        attempt = result
        state = .result
    }

    /// Ends listening early (the child tapped the microphone again). What was said so far is still scored.
    func stopListening() {
        if state == .listening { stopRequested = true }
    }

    /// Clears the last result, ready for a new word. The recording is wiped too.
    func reset() {
        if state == .listening || state == .thinking { cancelListening() }
        stopSounds()
        wipeRecording()
        attempt = nil
        state = restingState()
    }

    /// Stops the microphone, the recogniser and every sound, and wipes the recording. Call when the screen closes.
    func stopEverything() {
        cancelListening()
        stopSounds()
        rhythmWriter?.stopSpeaking(at: .immediate)
        rhythmWriter = nil
        wipeRecording()
        attempt = nil
        state = restingState()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func cancelListening() {
        generation += 1          // Any `listen` in flight sees this and gives up, cancelling its recogniser.
        stopRequested = true
        _ = capture.stop()
        inputLevel = 0
    }

    private func interrupted() {
        // A phone call, an alarm or the app going to the background.
        if state == .listening || state == .thinking {
            cancelListening()
            state = restingState()
        }
        stopSounds()
    }

    private func wipeRecording() {
        recordedSamples = []
        recordedRate = 0
    }

    private func useSession(recording: Bool) {
        AnimalSoundPlayer.shared.stop()   // the model voice and the child's recording are never mixed with an animal's call
        let session = AVAudioSession.sharedInstance()
        do {
            if recording {
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            } else {
                try session.setCategory(.playback, mode: .default, options: [])
            }
            try session.setActive(true)
        } catch {
            // Sound still plays through whatever session is current.
        }
    }

    // MARK: Recognition plumbing (kept off the main actor: these callbacks arrive on other threads)

    private nonisolated static func startRecognition(_ recognizer: SFSpeechRecognizer, _ request: SFSpeechAudioBufferRecognitionRequest,
                                                     _ box: HeardBox) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            if let result {
                let best = result.bestTranscription
                let segments = best.segments.map {
                    PronunciationScore.Segment(substring: $0.substring, timestamp: $0.timestamp,
                                               duration: $0.duration, confidence: Double($0.confidence))
                }
                var alternatives = result.transcriptions.dropFirst().map { $0.formattedString }
                // For a single word the recogniser's other guesses for that word are whole alternatives too.
                if best.segments.count == 1, let only = best.segments.first {
                    alternatives.append(contentsOf: only.alternativeSubstrings)
                }
                box.store(Heard(text: best.formattedString, alternatives: alternatives, segments: segments),
                          finished: result.isFinal)
            }
            if error != nil { box.finish() }
        }
    }

    /// The model voice's loudness over time, made silently, for rhythm likeness. Empty if it cannot be measured.
    private func modelLoudness(of text: String, voices: [String]) async -> [Float] {
        guard let voice = Self.voice(for: voices) else { return [] }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = Self.normalRate
        let writer = AVSpeechSynthesizer()
        rhythmWriter = writer
        let box = SampleBox()
        Self.startWriting(writer, utterance, box)
        let started = Date()
        while !box.isFinished, !Task.isCancelled, Date().timeIntervalSince(started) < 2.5 {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        let finished = box.isFinished
        if !finished { writer.stopSpeaking(at: .immediate) }
        if rhythmWriter === writer { rhythmWriter = nil }
        guard finished else { return [] }
        let made = box.take()
        return PronunciationScore.loudnessEnvelope(samples: made.samples, sampleRate: made.sampleRate)
    }

    private nonisolated static func startWriting(_ writer: AVSpeechSynthesizer, _ utterance: AVSpeechUtterance, _ box: SampleBox) {
        writer.write(utterance) { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { box.finish(); return }
            if pcm.frameLength == 0 { box.finish(); return }   // An empty buffer marks the end.
            box.append(AudioCapture.monoSamples(pcm), sampleRate: pcm.format.sampleRate)
        }
    }

    // MARK: Sound data

    /// A 16-bit mono WAV file in memory, so the recording can be played without ever touching the disk.
    /// Quiet recordings are made louder (up to 8 times) so a child can hear themselves.
    nonisolated static func wavData(samples: [Float], sampleRate: Double, makeLouder: Bool = true) -> Data {
        var gain: Float = 1
        if makeLouder, let peak = samples.map({ abs($0) }).max(), peak > 0.000_1 {
            gain = min(8, max(1, 0.9 / peak))
        }
        let byteCount = samples.count * 2
        var data = Data(capacity: 44 + byteCount)
        func append32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func append16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let rate = UInt32(max(1, sampleRate.rounded()))
        data.append(contentsOf: Array("RIFF".utf8))
        append32(UInt32(36 + byteCount))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        append32(16)            // Size of the format block.
        append16(1)             // PCM.
        append16(1)             // One channel.
        append32(rate)
        append32(rate * 2)      // Bytes per second.
        append16(2)             // Bytes per frame.
        append16(16)            // Bits per sample.
        data.append(contentsOf: Array("data".utf8))
        append32(UInt32(byteCount))
        for sample in samples {
            let scaled = max(-1, min(1, sample * gain))
            append16(UInt16(bitPattern: Int16(scaled * 32767)))
        }
        return data
    }
}

// MARK: - Delegates

extension SpeechCoach: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        // The utterance itself is carried over (not its address), so it stays alive until compared.
        let finished = utterance
        Task { @MainActor [weak self] in self?.speechEnded(finished, cancelled: false) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let finished = utterance
        Task { @MainActor [weak self] in self?.speechEnded(finished, cancelled: true) }
    }

    private func speechEnded(_ utterance: AVSpeechUtterance, cancelled: Bool) {
        guard let current = currentUtterance, current === utterance else { return }   // An older utterance that was cut off.
        currentUtterance = nil
        isSpeaking = false
        let playMine = playRecordingAfterSpeech && !cancelled
        playRecordingAfterSpeech = false
        if playMine { playBack() }
    }
}

extension SpeechCoach: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finished = ObjectIdentifier(player)
        Task { @MainActor [weak self] in self?.playbackEnded(finished) }
    }

    private func playbackEnded(_ finished: ObjectIdentifier) {
        guard let player, ObjectIdentifier(player) == finished else { return }
        self.player = nil
        isPlayingBack = false
    }
}

// MARK: - Helpers that live off the main actor

/// What the recogniser heard, copied out of the Speech framework's objects.
private struct Heard {
    let text: String
    let alternatives: [String]
    let segments: [PronunciationScore.Segment]
}

/// The recogniser's latest answer, shared between its callback thread and the main actor.
private final class HeardBox: @unchecked Sendable {
    private let lock = NSLock()
    private var heard: Heard?
    private var finished = false

    func store(_ heard: Heard, finished: Bool) {
        lock.lock(); defer { lock.unlock() }
        self.heard = heard
        if finished { self.finished = true }
    }

    func finish() {
        lock.lock(); defer { lock.unlock() }
        finished = true
    }

    var isFinished: Bool {
        lock.lock(); defer { lock.unlock() }
        return finished
    }

    var latest: Heard? {
        lock.lock(); defer { lock.unlock() }
        return heard
    }
}

/// Samples made by the model voice, shared between the synthesiser's thread and the main actor.
private final class SampleBox: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var sampleRate: Double = 0
    private var finished = false

    func append(_ more: [Float], sampleRate: Double) {
        lock.lock(); defer { lock.unlock() }
        guard !finished, samples.count < 2_000_000 else { return }
        samples.append(contentsOf: more)
        self.sampleRate = sampleRate
    }

    func finish() {
        lock.lock(); defer { lock.unlock() }
        finished = true
    }

    var isFinished: Bool {
        lock.lock(); defer { lock.unlock() }
        return finished
    }

    func take() -> (samples: [Float], sampleRate: Double) {
        lock.lock(); defer { lock.unlock() }
        return (samples, sampleRate)
    }
}

/// The microphone. Keeps what it hears in memory only, and hands each buffer to the on-device recogniser if there is one.
private final class AudioCapture: @unchecked Sendable {
    struct Snapshot {
        let level: Double
        let heardVoice: Bool
        /// Seconds of quiet since the last voice.
        let quietFor: Double
    }

    struct Recording {
        let samples: [Float]
        let sampleRate: Double
        let heardVoice: Bool
    }

    private enum CaptureError: Error { case noMicrophone }

    /// Loudness (RMS) above which we call it a voice rather than room noise.
    private static let voiceLevel: Float = 0.02

    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var samples: [Float] = []
    private var sampleRate: Double = 0
    private var level: Float = 0
    private var heardVoice = false
    private var samplesAtLastVoice = 0

    func start(request: SFSpeechAudioBufferRecognitionRequest?, maxSeconds: TimeInterval) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // During a phone call, with no microphone, or with the session not yet switched to recording, the
        // hardware side reads 0 Hz or 0 channels; a tap installed then ends the app (an Objective-C exception).
        let hardware = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              hardware.sampleRate > 0, hardware.channelCount > 0 else { throw CaptureError.noMicrophone }
        let limit = Int(format.sampleRate * maxSeconds)
        lock.lock()
        samples = []
        samples.reserveCapacity(limit)
        sampleRate = format.sampleRate
        level = 0
        heardVoice = false
        samplesAtLastVoice = 0
        self.engine = engine
        lock.unlock()

        // No format is passed: the tap then uses the bus's own format, and can never fail the
        // "format.sampleRate == hwFormat.sampleRate" check that ends the app when the route changes in between.
        input.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            request?.append(buffer)
            self?.take(AudioCapture.monoSamples(buffer), rate: buffer.format.sampleRate, limit: limit)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            lock.lock()
            self.engine = nil
            lock.unlock()
            throw error
        }
    }

    private func take(_ more: [Float], rate: Double, limit: Int) {
        guard !more.isEmpty else { return }
        var sum: Float = 0
        for sample in more { sum += sample * sample }
        let loudness = (sum / Float(more.count)).squareRoot()
        lock.lock(); defer { lock.unlock() }
        // The recording is played back at the rate the buffers really came in at.
        if samples.isEmpty, rate > 0 { sampleRate = rate }
        if samples.count < limit { samples.append(contentsOf: more.prefix(limit - samples.count)) }
        level = loudness
        if loudness >= AudioCapture.voiceLevel {
            heardVoice = true
            samplesAtLastVoice = samples.count
        }
    }

    func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        let quiet = sampleRate > 0 ? Double(samples.count - samplesAtLastVoice) / sampleRate : 0
        // Speech sits around 0.02...0.3 RMS; stretch that to 0...1 for the animation.
        return Snapshot(level: Double(min(1, max(0, level * 5))), heardVoice: heardVoice, quietFor: quiet)
    }

    /// Stops the microphone and hands over what was recorded. Safe to call twice; the second call returns nothing.
    func stop() -> Recording {
        lock.lock()
        let engine = self.engine
        self.engine = nil
        let recording = Recording(samples: samples, sampleRate: sampleRate, heardVoice: heardVoice)
        samples = []
        level = 0
        lock.unlock()
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        return recording
    }

    /// The first channel of a buffer as plain numbers from -1 to 1, whatever format the buffer is in.
    static func monoSamples(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let count = Int(buffer.frameLength)
        guard count > 0 else { return [] }
        if let channels = buffer.floatChannelData {
            return Array(UnsafeBufferPointer(start: channels[0], count: count))
        }
        if let channels = buffer.int16ChannelData {
            return UnsafeBufferPointer(start: channels[0], count: count).map { Float($0) / 32768 }
        }
        if let channels = buffer.int32ChannelData {
            return UnsafeBufferPointer(start: channels[0], count: count).map { Float($0) / 2_147_483_648 }
        }
        return []
    }
}
