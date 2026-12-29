import Foundation
import AVFoundation
import VideoToolbox
import Photos

// Video editor: export. The project is drawn again at full quality from the originals (never the proxies)
// and encoded as a NEW video file. It is added to Photos through `PhotoExporter.addBatch` (the app's one
// path that adds files and reads every new item back) or saved to Files. Originals are never changed.

enum EditorExportResolution: String, Hashable, Sendable, Codable, CaseIterable {
    case p720, p1080, p1440, p2160

    var shortSide: Int {
        switch self {
        case .p720: return 720
        case .p1080: return 1080
        case .p1440: return 1440
        case .p2160: return 2160
        }
    }

    var label: String {
        switch self {
        case .p720: return "720p"
        case .p1080: return "1080p HD"
        case .p1440: return "1440p"
        case .p2160: return "4K"
        }
    }
}

enum EditorExportCodec: String, Hashable, Sendable, Codable, CaseIterable {
    case hevc, h264

    var label: String { self == .hevc ? "HEVC (smaller files)" : "H.264 (plays everywhere)" }
    var shortLabel: String { self == .hevc ? "HEVC" : "H.264" }
}

enum EditorExportQuality: String, Hashable, Sendable, Codable, CaseIterable {
    case smaller, standard, high, maximum

    var label: String {
        switch self {
        case .smaller: return "Smaller File"
        case .standard: return "Standard"
        case .high: return "High"
        case .maximum: return "Maximum"
        }
    }

    /// Bits per pixel per frame for H.264 (HEVC uses 60 % of it for similar quality).
    var bitsPerPixel: Double {
        switch self {
        case .smaller: return 0.05
        case .standard: return 0.08
        case .high: return 0.12
        case .maximum: return 0.2
        }
    }
}

enum EditorExportDestination: String, Hashable, Sendable, CaseIterable {
    case photos, files

    var label: String { self == .photos ? "Add to Photos" : "Save to Files" }
}

struct EditorExportSettings: Hashable, Sendable, Codable {
    var resolution: EditorExportResolution = .p1080
    /// nil: the project's frame rate.
    var frameRate: EditorFrameRate? = nil
    var codec: EditorExportCodec = .hevc
    var quality: EditorExportQuality = .high
    var dynamicRange: EditorDynamicRange = .sdr
    var includeSound = true
    /// Only this part of the timeline (a range selection); nil: everything.
    var range: EditorTimeRange? = nil

    static let audioBitrate = 192_000

    /// Output size: the project's shape with the chosen short side, never larger than the project.
    static func outputSize(project: CGSize, resolution: EditorExportResolution) -> CGSize {
        let shortSide = max(1, min(project.width, project.height))
        let scale = min(1, CGFloat(resolution.shortSide) / shortSide)
        func even(_ value: CGFloat) -> CGFloat { max(16, (value * scale / 2).rounded() * 2) }
        return CGSize(width: even(project.width), height: even(project.height))
    }

    /// Resolutions that do not upscale the project.
    static func available(for project: CGSize) -> [EditorExportResolution] {
        let shortSide = Int(min(project.width, project.height))
        let fitting = EditorExportResolution.allCases.filter { $0.shortSide <= max(shortSide, 720) }
        return fitting.isEmpty ? [.p720] : fitting
    }

    static func videoBitrate(size: CGSize, fps: Double, codec: EditorExportCodec, quality: EditorExportQuality) -> Int {
        let factor = codec == .hevc ? 0.6 : 1.0
        let bits = Double(size.width * size.height) * max(1, fps) * quality.bitsPerPixel * factor
        return Int(min(160_000_000, max(1_000_000, bits)).rounded())
    }

    func size(project: CGSize) -> CGSize { Self.outputSize(project: project, resolution: resolution) }

    func fps(project: EditorFrameRate) -> EditorFrameRate { frameRate ?? project }

    /// Estimated file size in bytes.
    func estimatedBytes(projectSize: CGSize, projectRate: EditorFrameRate, duration: EditorTime) -> Int64 {
        let seconds = (range?.duration ?? duration).seconds
        let video = Self.videoBitrate(size: size(project: projectSize), fps: fps(project: projectRate).framesPerSecond, codec: codec, quality: quality)
        let audio = includeSound ? Self.audioBitrate : 0
        return Int64(Double(video + audio) * seconds / 8 * 1.02)
    }

    /// A rough time estimate (the device draws and encodes every frame). Labelled "about" in the interface.
    func estimatedSeconds(projectSize: CGSize, projectRate: EditorFrameRate, duration: EditorTime) -> Double {
        let seconds = (range?.duration ?? duration).seconds
        let out = size(project: projectSize)
        let pixelRate = Double(out.width * out.height) * fps(project: projectRate).framesPerSecond
        let reference = 1920.0 * 1080.0 * 60.0
        return max(2, seconds * pixelRate / reference * (dynamicRange == .hdr ? 1.5 : 1))
    }

    var fileType: AVFileType { .mov }
}

enum EditorExportError: LocalizedError, Equatable {
    case cancelled
    case noSpace(needed: Int64, free: Int64)
    case cannotStart(String)
    case failed(String)
    case photos(String)

    var errorDescription: String? {
        switch self {
        case .cancelled: return "Stopped. Nothing was saved."
        case .noSpace(let needed, let free):
            let f = ByteCountFormatter()
            return "Not saved: not enough space. About \(f.string(fromByteCount: needed)) needed, \(f.string(fromByteCount: free)) free."
        case .cannotStart(let reason): return "The export could not start: \(reason)"
        case .failed(let reason): return "The export failed: \(reason)"
        case .photos(let reason): return "The video was made but not added to Photos: \(reason)"
        }
    }
}

/// Encodes a built composition to a file with AVAssetReader and AVAssetWriter.
final class EditorExporter: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    static func freeSpace(at url: URL) -> Int64? {
        let values = try? url.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// `built` must have been made with `preview: false` at the output size.
    func export(_ built: EditorBuiltComposition, settings: EditorExportSettings, frameRate: EditorFrameRate,
                estimatedBytes: Int64, to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        // The file is written under a temporary name and moved to `url` only when it is complete, so an
        // export that is cut short (the app is killed) never leaves something that looks finished.
        let partialURL = EditorExportFiles.partialURL(for: url)
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: partialURL)
        if let free = Self.freeSpace(at: url), free < estimatedBytes + 50_000_000 {
            throw EditorExportError.noSpace(needed: estimatedBytes, free: free)
        }
        let composition = built.composition
        let range = (settings.range ?? EditorTimeRange(start: .zero, duration: built.duration))
        let reader: AVAssetReader
        let writer: AVAssetWriter
        do {
            reader = try AVAssetReader(asset: composition)
            writer = try AVAssetWriter(outputURL: partialURL, fileType: settings.fileType)
        } catch {
            throw EditorExportError.cannotStart(error.localizedDescription)
        }
        reader.timeRange = range.cmTimeRange
        let hdr = settings.dynamicRange == .hdr && settings.codec == .hevc
        let videoTracks = try await composition.loadTracks(withMediaType: .video)
        let audioTracks = try await composition.loadTracks(withMediaType: .audio)
        let pixelFormat = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA
        let videoOutput = AVAssetReaderVideoCompositionOutput(videoTracks: videoTracks, videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat
        ])
        videoOutput.videoComposition = built.videoComposition
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { throw EditorExportError.cannotStart("the picture could not be read.") }
        reader.add(videoOutput)

        let size = built.renderSize
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: EditorExportSettings.videoBitrate(size: size, fps: frameRate.framesPerSecond, codec: settings.codec, quality: settings.quality),
            AVVideoExpectedSourceFrameRateKey: frameRate.framesPerSecond,
            AVVideoMaxKeyFrameIntervalKey: Int((frameRate.framesPerSecond * 2).rounded())
        ]
        if hdr {
            compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String
        } else if settings.codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        var videoSettings: [String: Any] = [
            AVVideoCodecKey: settings.codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: compression
        ]
        videoSettings[AVVideoColorPropertiesKey] = hdr
            ? [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
               AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
               AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
            : [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
               AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
               AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput) else {
            throw EditorExportError.cannotStart(hdr ? "this device cannot encode HDR HEVC at this size." : "the encoder refused these settings.")
        }
        writer.add(videoInput)

        var audioOutput: AVAssetReaderAudioMixOutput?
        var audioInput: AVAssetWriterInput?
        if settings.includeSound, !audioTracks.isEmpty {
            let output = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ])
            output.audioMix = built.audioMix
            output.audioTimePitchAlgorithm = .spectral
            output.alwaysCopiesSampleData = false
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: EditorExportSettings.audioBitrate
            ])
            input.expectsMediaDataInRealTime = false
            if reader.canAdd(output), writer.canAdd(input) {
                reader.add(output)
                writer.add(input)
                audioOutput = output
                audioInput = input
            }
        }

        writer.metadata = CreatorCreditMetadata.videoMetadata(existing: writer.metadata, credit: .current)
        guard reader.startReading() else { throw EditorExportError.cannotStart(reader.error?.localizedDescription ?? "the clips could not be read.") }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw EditorExportError.cannotStart(writer.error?.localizedDescription ?? "the file could not be written.")
        }
        writer.startSession(atSourceTime: range.start.cmTime)

        let total = max(0.001, range.duration.seconds)
        let startSeconds = range.start.seconds
        let pumps = PumpCount()
        let videoQueue = DispatchQueue(label: "VideoEditor.export.video")
        let audioQueue = DispatchQueue(label: "VideoEditor.export.audio")
        let failure = FailureBox()
        // Teardown cancels the reader and writer only between appends: a pump still running after the grace
        // must not append to (or finish) a cancelled writer, which AVFoundation answers with an exception.
        let gate = ExportWriterGate()

        pumps.enter()
        videoInput.requestMediaDataWhenReady(on: videoQueue) { [weak self] in
            while videoInput.isReadyForMoreMediaData {
                if self?.isCancelled ?? true || failure.value != nil {
                    gate.run { videoInput.markAsFinished() }
                    pumps.leave()
                    return
                }
                guard let sample = videoOutput.copyNextSampleBuffer() else {
                    gate.run { videoInput.markAsFinished() }
                    pumps.leave()
                    return
                }
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                guard let appended = gate.run({ videoInput.append(sample) }) else {
                    pumps.leave()
                    return
                }
                if !appended {
                    failure.set(writer.error?.localizedDescription ?? "a frame could not be written.")
                    gate.run { videoInput.markAsFinished() }
                    pumps.leave()
                    return
                }
                if time.isFinite { progress(min(1, max(0, (time - startSeconds) / total))) }
            }
        }
        if let audioOutput, let audioInput {
            pumps.enter()
            audioInput.requestMediaDataWhenReady(on: audioQueue) { [weak self] in
                while audioInput.isReadyForMoreMediaData {
                    if self?.isCancelled ?? true || failure.value != nil {
                        gate.run { audioInput.markAsFinished() }
                        pumps.leave()
                        return
                    }
                    guard let sample = audioOutput.copyNextSampleBuffer() else {
                        gate.run { audioInput.markAsFinished() }
                        pumps.leave()
                        return
                    }
                    guard let appended = gate.run({ audioInput.append(sample) }) else {
                        pumps.leave()
                        return
                    }
                    if !appended {
                        failure.set(writer.error?.localizedDescription ?? "the sound could not be written.")
                        gate.run { audioInput.markAsFinished() }
                        pumps.leave()
                        return
                    }
                }
            }
        }
        // The pumps leave only from inside their ready blocks, and a writer that fails on its own
        // (media services reset, the video hardware taken away in the background, disk full) never calls
        // them again. So the wait also watches Stop, the task, and the reader's and writer's status,
        // and the person can always get out.
        let finished = await Self.waitForPumps(done: { pumps.isDone }, shouldStop: {
            if Task.isCancelled { cancel() }
            return isCancelled || writer.status == .failed || reader.status == .failed
        })
        if isCancelled {
            gate.close {
                reader.cancelReading()
                writer.cancelWriting()
            }
            try? FileManager.default.removeItem(at: partialURL)
            throw EditorExportError.cancelled
        }
        if writer.status == .failed, failure.value == nil {
            failure.set(writer.error?.localizedDescription ?? "the file could not be written.")
        }
        if let message = failure.value ?? (reader.status == .failed ? reader.error?.localizedDescription : nil)
            ?? (finished ? nil : "the export stopped responding.") {
            gate.close {
                reader.cancelReading()
                writer.cancelWriting()
            }
            try? FileManager.default.removeItem(at: partialURL)
            throw EditorExportError.failed(Self.explain(message))
        }
        // The writer can fail between the check above and here (the video hardware taken away as the app leaves):
        // AVAssetWriter raises an exception, ending the app, when a writer that is not writing is asked to finish.
        guard writer.status == .writing else {
            reader.cancelReading()
            try? FileManager.default.removeItem(at: partialURL)
            throw EditorExportError.failed(Self.explain(writer.error?.localizedDescription ?? "the file could not be finished."))
        }
        await writer.finishWriting()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: partialURL)
            throw EditorExportError.failed(Self.explain(writer.error?.localizedDescription ?? "the file could not be finished."))
        }
        do {
            try FileManager.default.moveItem(at: partialURL, to: url)
        } catch {
            try? FileManager.default.removeItem(at: partialURL)
            throw EditorExportError.failed(Self.explain(error.localizedDescription))
        }
        progress(1)
    }

    static func explain(_ message: String) -> String {
        let lower = message.lowercased()
        if lower.contains("space") || lower.contains("disk") { return "the device ran out of space." }
        if lower.contains("reset") || lower.contains("interrupted") {
            return "the system interrupted the export (another app may have used the video hardware). Try Again."
        }
        return message
    }

    /// Waits until `done()`, polling every `poll`. When `shouldStop()` turns true the pumps get up to
    /// `grace` to leave on their own (a running pump sees Stop within a frame); after that the wait
    /// gives up. Returns whether the pumps finished.
    static func waitForPumps(poll: Duration = .milliseconds(200), grace: Duration = .seconds(2),
                             done: () -> Bool, shouldStop: () -> Bool) async -> Bool {
        var stopSeen: ContinuousClock.Instant?
        while !done() {
            if stopSeen == nil, shouldStop() { stopSeen = .now }
            if let stopSeen, ContinuousClock.now - stopSeen >= grace { return done() }
            // Not Task.sleep: a cancelled task would return at once and spin through the grace time.
            let seconds = Double(poll.components.seconds) + Double(poll.components.attoseconds) / 1e18
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { continuation.resume() }
            }
        }
        return true
    }

    /// The pumps still writing; each leaves exactly once.
    final class PumpCount: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func enter() {
            lock.lock()
            count += 1
            lock.unlock()
        }
        func leave() {
            lock.lock()
            count -= 1
            lock.unlock()
        }
        var isDone: Bool {
            lock.lock()
            defer { lock.unlock() }
            return count <= 0
        }
    }

    private final class FailureBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: String?
        var value: String? {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        func set(_ message: String) {
            lock.lock()
            if stored == nil { stored = message }
            lock.unlock()
        }
    }
}

/// Lets the export's pumps use the writer only until teardown closes it; teardown waits for an append under
/// way to end, then runs (cancels the reader and writer) with the gate closed for good.
final class ExportWriterGate: @unchecked Sendable {
    private let lock = NSLock()
    private var closed = false

    /// Runs `body` unless the gate is closed (nil then).
    @discardableResult
    func run<T>(_ body: () -> T) -> T? {
        lock.lock()
        defer { lock.unlock() }
        return closed ? nil : body()
    }

    func close(then body: () -> Void) {
        lock.lock()
        closed = true
        lock.unlock()
        body()
    }

    var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }
}

/// Where exported files are kept before they go to Photos or Files (cleared before the next export).
enum EditorExportFiles {
    static var folder: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let url = caches.appendingPathComponent("VideoEditor", isDirectory: true).appendingPathComponent("Exports", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func newURL(title: String, fileExtension: String = "mov") -> URL {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (cleaned.isEmpty ? "Edit" : String(cleaned.prefix(60)))
        let folder = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(name + "." + fileExtension)
    }

    /// Removes earlier exports before a new one, except `keeping` (the file the last export left for the
    /// person to save or share, for example one Photos refused: it may be the only copy).
    static func clear(keeping: URL? = nil, in root: URL? = nil) {
        let base = root ?? folder
        guard let kept = keeping?.deletingLastPathComponent().standardizedFileURL else {
            try? FileManager.default.removeItem(at: base)
            return
        }
        let entries = (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? []
        for entry in entries where entry.standardizedFileURL != kept {
            try? FileManager.default.removeItem(at: entry)
        }
    }

    /// The temporary name an export is written under until it is complete ("Name.mov.partial").
    static let partialExtension = "partial"

    static func partialURL(for url: URL) -> URL {
        url.appendingPathExtension(partialExtension)
    }

    /// Removes the unfinished files ("*.partial") an earlier run left in the export folder, for example
    /// when the app was ended during an export, and the folders they leave empty. A finished export, or
    /// anything outside this folder, is never touched. Returns how many files it removed.
    @discardableResult
    static func removeLeftoverPartials(in root: URL? = nil) -> Int {
        let fileManager = FileManager.default
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fileManager.temporaryDirectory
        let base = root ?? caches.appendingPathComponent("VideoEditor", isDirectory: true).appendingPathComponent("Exports", isDirectory: true)
        guard let folders = try? fileManager.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey]) else { return 0 }
        var removed = 0
        for folder in folders where (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            let files = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == partialExtension {
                if (try? fileManager.removeItem(at: file)) != nil { removed += 1 }
            }
            // Only a folder that is now empty goes.
            if ((try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? ["x"]).isEmpty {
                try? fileManager.removeItem(at: folder)
            }
        }
        return removed
    }
}

/// Adding an exported file to Photos as a new video.
enum EditorPhotosDelivery {
    struct Outcome: Sendable, Equatable {
        /// Read back from Photos.
        var confirmed: Bool
        var assetIdentifier: String?
        var line: String
    }

    static func add(_ url: URL) async throws -> Outcome {
        if !PhotoAccess.canReadOwnAssets {
            guard await PhotoExporter.requestAddOnlyAccess() else { throw EditorExportError.photos(PhotoExportError.accessDenied.localizedDescription) }
        }
        let entry = PhotoExporter.BatchEntry(id: url.path, primary: url, alternateRAW: nil, isVideo: true, camera: nil, captureDate: nil)
        let outcome: PhotosBatchOutcome
        do {
            outcome = try await PhotoExporter.addBatch([entry], album: PhotoAlbums.Target(album: nil, wantedTitle: nil, problem: nil),
                                                       willCommit: { _ in })
        } catch {
            throw EditorExportError.photos(error.localizedDescription)
        }
        let identifier = outcome.identifiers[url.path]
        switch outcome.checks[url.path] {
        case .confirmed?:
            return Outcome(confirmed: true, assetIdentifier: identifier, line: "Added to Photos as a new video. Your originals are not changed.")
        case .unconfirmed?:
            return Outcome(confirmed: false, assetIdentifier: identifier,
                           line: "Sent to Photos as a new video. With add-only access the app cannot read it back to check.")
        case .notKept(let reason)?:
            throw EditorExportError.photos(reason)
        case nil:
            throw EditorExportError.photos("Photos did not report the new video.")
        }
    }
}

// MARK: - Subtitle files

enum EditorSubtitleFormat: String, CaseIterable, Sendable {
    case srt, vtt

    var fileExtension: String { rawValue }
    var label: String { self == .srt ? "SubRip (.srt)" : "WebVTT (.vtt)" }
}

enum EditorSubtitles {
    static func timestamp(_ time: EditorTime, format: EditorSubtitleFormat) -> String {
        let totalMilliseconds = max(0, Int64((time.seconds * 1000).rounded()))
        let hours = totalMilliseconds / 3_600_000
        let minutes = (totalMilliseconds % 3_600_000) / 60_000
        let seconds = (totalMilliseconds % 60_000) / 1000
        let milliseconds = totalMilliseconds % 1000
        let separator = format == .srt ? "," : "."
        return String(format: "%02lld:%02lld:%02lld%@%03lld", hours, minutes, seconds, separator, milliseconds)
    }

    /// The captions as a subtitle file (times relative to `start`, for a range export).
    static func text(_ project: EditorProject, format: EditorSubtitleFormat, range: EditorTimeRange? = nil) -> String {
        let window = range ?? EditorTimeRange(start: .zero, duration: project.duration)
        var lines: [String] = format == .vtt ? ["WEBVTT", ""] : []
        var number = 1
        for (caption, captionRange) in project.sortedCaptions() {
            guard let shown = captionRange.intersection(window) else { continue }
            let text = caption.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if format == .srt { lines.append(String(number)) }
            lines.append("\(timestamp(shown.start - window.start, format: format)) --> \(timestamp(shown.end - window.start, format: format))")
            lines.append(text)
            lines.append("")
            number += 1
        }
        return lines.joined(separator: "\n")
    }

    static func write(_ project: EditorProject, format: EditorSubtitleFormat, range: EditorTimeRange? = nil) throws -> URL {
        let url = EditorExportFiles.newURL(title: project.title, fileExtension: format.fileExtension)
        try text(project, format: format, range: range).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
