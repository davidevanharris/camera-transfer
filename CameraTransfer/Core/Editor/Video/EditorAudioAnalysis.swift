import Foundation
import AVFoundation
import SoundAnalysis

// Video editor: sound analysis on this device.
//   Speech: Apple's built-in sound classifier (SoundAnalysis, version 1) marks where someone speaks; music is
//           ducked under those stretches.
//   Loudness: integrated loudness after ITU-R BS.1770 (K-weighting, 400 ms blocks, absolute and relative
//           gates), measured on a mono mix, so it is an estimate for stereo sound, not a certified meter.

// MARK: - Reading sound

enum EditorAudioReader {
    /// Mono float samples at `sampleRate`, delivered in chunks with their start time (seconds).
    static func read(_ asset: AVAsset, sampleRate: Double, range: CMTimeRange? = nil,
                     handler: ([Float], Double) throws -> Void) async throws -> Bool {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { return false }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return false }
        reader.add(output)
        if let range { reader.timeRange = range }
        guard reader.startReading() else { throw reader.error ?? EditorMediaError.unreadable("sound") }
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var data = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            guard !data.isEmpty else { continue }
            _ = data.withUnsafeMutableBytes { raw in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: raw.count, destination: raw.baseAddress!)
            }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            try handler(data, time.isFinite ? time : 0)
        }
        if reader.status == .failed { throw reader.error ?? EditorMediaError.unreadable("sound") }
        return true
    }
}

// MARK: - Speech

struct EditorSpeechWindow: Hashable, Sendable {
    var start: Double
    var end: Double
    var confidence: Double
}

enum EditorSpeechDetection {
    /// Pure: windows with speech confidence at or above `threshold` become ranges; gaps shorter than `gap`
    /// are joined; ranges shorter than `minimum` are dropped.
    static func ranges(_ windows: [EditorSpeechWindow], threshold: Double = 0.5, gap: Double = 0.4, minimum: Double = 0.3) -> [EditorTimeRange] {
        let speech = windows.filter { $0.confidence >= threshold }.sorted { $0.start < $1.start }
        var merged: [(Double, Double)] = []
        for window in speech {
            if let last = merged.last, window.start <= last.1 + gap {
                merged[merged.count - 1].1 = max(last.1, window.end)
            } else {
                merged.append((window.start, window.end))
            }
        }
        return merged.filter { $0.1 - $0.0 >= minimum }.map { EditorTimeRange(start: EditorTime(seconds: $0.0), end: EditorTime(seconds: $0.1)) }
    }

    /// Classifies the whole sound track. Returns speech ranges in source seconds, or nil without a sound track.
    static func analyze(_ asset: AVAsset) async throws -> [EditorTimeRange]? {
        let rate = 16_000.0
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false) else { return nil }
        let analyzer = SNAudioStreamAnalyzer(format: format)
        let observer = SpeechObserver()
        let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
        request.overlapFactor = 0.5
        try analyzer.add(request, withObserver: observer)
        var position: AVAudioFramePosition = 0
        let hasAudio = try await EditorAudioReader.read(asset, sampleRate: rate) { samples, _ in
            guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
                  let channel = buffer.floatChannelData?[0] else { return }
            buffer.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
            analyzer.analyze(buffer, atAudioFramePosition: position)
            position += AVAudioFramePosition(samples.count)
        }
        analyzer.completeAnalysis()
        guard hasAudio else { return nil }
        return ranges(observer.windows)
    }

    private final class SpeechObserver: NSObject, SNResultsObserving, @unchecked Sendable {
        private let lock = NSLock()
        private var collected: [EditorSpeechWindow] = []

        func request(_ request: SNRequest, didProduce result: SNResult) {
            guard let result = result as? SNClassificationResult else { return }
            let confidence = result.classification(forIdentifier: "speech")?.confidence ?? 0
            let window = EditorSpeechWindow(start: result.timeRange.start.seconds, end: result.timeRange.end.seconds, confidence: confidence)
            lock.lock()
            collected.append(window)
            lock.unlock()
        }

        func request(_ request: SNRequest, didFailWithError error: Error) {}
        func requestDidComplete(_ request: SNRequest) {}

        var windows: [EditorSpeechWindow] {
            lock.lock()
            defer { lock.unlock() }
            return collected
        }
    }
}

// MARK: - Loudness

/// A biquad filter (direct form I).
struct EditorBiquad {
    var b0, b1, b2, a1, a2: Double
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

    init(b0: Double, b1: Double, b2: Double, a0: Double, a1: Double, a2: Double) {
        self.b0 = b0 / a0
        self.b1 = b1 / a0
        self.b2 = b2 / a0
        self.a1 = a1 / a0
        self.a2 = a2 / a0
    }

    mutating func process(_ x: Double) -> Double {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1
        x1 = x
        y2 = y1
        y1 = y
        return y
    }
}

enum EditorLoudness {
    /// Target for Normalize Loudness (common for phones and social video).
    static let target = -16.0

    /// The K-weighting filters of BS.1770 for any sample rate.
    static func kWeighting(sampleRate fs: Double) -> (EditorBiquad, EditorBiquad) {
        // Stage 1: high shelf.
        let gain = 3.99984385397, q1 = 0.7071752369554193, f1 = 1681.9744509555319
        let a = pow(10, gain / 40)
        let w1 = 2 * Double.pi * f1 / fs
        let alpha1 = sin(w1) / (2 * q1)
        let cos1 = cos(w1)
        let shelf = EditorBiquad(b0: a * ((a + 1) + (a - 1) * cos1 + 2 * sqrt(a) * alpha1),
                                 b1: -2 * a * ((a - 1) + (a + 1) * cos1),
                                 b2: a * ((a + 1) + (a - 1) * cos1 - 2 * sqrt(a) * alpha1),
                                 a0: (a + 1) - (a - 1) * cos1 + 2 * sqrt(a) * alpha1,
                                 a1: 2 * ((a - 1) - (a + 1) * cos1),
                                 a2: (a + 1) - (a - 1) * cos1 - 2 * sqrt(a) * alpha1)
        // Stage 2: high pass.
        let q2 = 0.5003270373238773, f2 = 38.13547087613982
        let w2 = 2 * Double.pi * f2 / fs
        let alpha2 = sin(w2) / (2 * q2)
        let cos2 = cos(w2)
        let highPass = EditorBiquad(b0: (1 + cos2) / 2, b1: -(1 + cos2), b2: (1 + cos2) / 2,
                                    a0: 1 + alpha2, a1: -2 * cos2, a2: 1 - alpha2)
        return (shelf, highPass)
    }

    /// Accumulates samples (mono) and gives integrated loudness in LUFS.
    struct Meter {
        let sampleRate: Double
        private var shelf: EditorBiquad
        private var highPass: EditorBiquad
        /// Mean square of each 100 ms step (blocks are four steps: 400 ms, 75 % overlap).
        private var steps: [Double] = []
        private var sum = 0.0
        private var count = 0
        private let stepLength: Int

        init(sampleRate: Double) {
            self.sampleRate = sampleRate
            let filters = EditorLoudness.kWeighting(sampleRate: sampleRate)
            shelf = filters.0
            highPass = filters.1
            stepLength = max(1, Int(sampleRate / 10))
        }

        mutating func add(_ samples: [Float]) {
            for sample in samples {
                let y = highPass.process(shelf.process(Double(sample)))
                sum += y * y
                count += 1
                if count == stepLength {
                    steps.append(sum / Double(count))
                    sum = 0
                    count = 0
                }
            }
        }

        /// Integrated loudness (nil when there is too little sound or it is all below the -70 LUFS gate).
        var integrated: Double? {
            guard steps.count >= 4 else { return nil }
            var blocks: [Double] = []
            for index in 3..<steps.count { blocks.append((steps[index - 3] + steps[index - 2] + steps[index - 1] + steps[index]) / 4) }
            func lufs(_ meanSquare: Double) -> Double { -0.691 + 10 * log10(max(meanSquare, 1e-12)) }
            let absolute = blocks.filter { lufs($0) > -70 }
            guard !absolute.isEmpty else { return nil }
            let relativeGate = lufs(absolute.reduce(0, +) / Double(absolute.count)) - 10
            let gated = absolute.filter { lufs($0) > relativeGate }
            guard !gated.isEmpty else { return nil }
            return lufs(gated.reduce(0, +) / Double(gated.count))
        }
    }

    /// Integrated loudness of part of a media file.
    static func measure(_ asset: AVAsset, range: EditorTimeRange?) async throws -> Double? {
        var meter = Meter(sampleRate: 48_000)
        let found = try await EditorAudioReader.read(asset, sampleRate: 48_000, range: range?.cmTimeRange) { samples, _ in
            meter.add(samples)
        }
        return found ? meter.integrated : nil
    }

    /// The gain that brings `measured` to `target`. The audio mix cannot raise sound above its recorded level,
    /// so quieter clips stay at 1 (the result says so).
    static func normalizeGain(measured: Double, target: Double = EditorLoudness.target) -> (gain: Double, limited: Bool) {
        let wanted = pow(10, (target - measured) / 20)
        return wanted > 1 ? (1, true) : (wanted, false)
    }
}
