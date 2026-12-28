import Foundation
import AVFoundation
import Observation

// Video editor: voice-over recording with the microphone, into the project's own Media folder (AAC, mono).
// The recording becomes a Voice-Over item at the time where recording started. Nothing leaves the device.

enum EditorVoiceOverError: LocalizedError {
    case microphoneNotAllowed
    case cannotStart(String)

    var errorDescription: String? {
        switch self {
        case .microphoneNotAllowed:
            return "The microphone is not allowed for this app. You can allow it in Settings › Privacy & Security › Microphone."
        case .cannotStart(let reason):
            return "Recording could not start: \(reason)"
        }
    }
}

@MainActor
@Observable
final class EditorVoiceOverRecorder {
    private(set) var isRecording = false
    /// Between the tap and the recording starting (the permission question): a second tap does nothing.
    @ObservationIgnored private(set) var isStarting = false
    private(set) var elapsed: Double = 0
    /// 0...1 input level for the meter.
    private(set) var level: Double = 0
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var ref: EditorMediaRef?
    @ObservationIgnored private(set) var startTime: EditorTime = .zero

    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start(projectID: UUID, at time: EditorTime, store: EditorProjectStore = .shared) async throws {
        guard !isStarting, !isRecording else { return }
        isStarting = true
        defer { isStarting = false }
        guard await Self.requestPermission() else { throw EditorVoiceOverError.microphoneNotAllowed }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
        } catch {
            throw EditorVoiceOverError.cannotStart(error.localizedDescription)
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let (url, ref) = try store.newMediaURL(in: projectID, baseName: "Voice-Over \(formatter.string(from: Date()))", fileExtension: "m4a")
        let recorder: AVAudioRecorder
        do {
            recorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 128_000
            ])
        } catch {
            throw EditorVoiceOverError.cannotStart(error.localizedDescription)
        }
        recorder.isMeteringEnabled = true
        guard recorder.record() else { throw EditorVoiceOverError.cannotStart("the microphone is busy.") }
        self.recorder = recorder
        self.fileURL = url
        self.ref = ref
        self.startTime = time
        elapsed = 0
        isRecording = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let recorder = self.recorder else { return }
                recorder.updateMeters()
                self.elapsed = recorder.currentTime
                let power = Double(recorder.averagePower(forChannel: 0))
                self.level = max(0, min(1, (power + 50) / 50))
            }
        }
    }

    /// Stops and returns the new item (nil when nothing usable was recorded).
    func stop() async -> EditorAudioItem? {
        timer?.invalidate()
        timer = nil
        guard let recorder, let ref else { return nil }
        recorder.stop()
        isRecording = false
        self.recorder = nil
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        guard let url = fileURL else { return nil }
        let duration = (try? await AVURLAsset(url: url).load(.duration)).map { EditorTime($0) } ?? .zero
        guard duration.seconds >= 0.3 else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        var item = EditorAudioItem(role: .voiceOver, media: ref, sourceRange: EditorTimeRange(start: .zero, duration: duration),
                                   mediaDuration: duration, anchor: .absolute(startTime))
        item.name = "Voice-Over"
        return item
    }

    /// Stops recording without adding the take to the timeline. The file is kept in the project's
    /// Media folder: a take the person spoke is never deleted behind their back.
    func cancel() {
        timer?.invalidate()
        timer = nil
        recorder?.stop()
        recorder = nil
        isRecording = false
    }
}
