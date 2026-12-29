import Foundation
import AVFoundation
import Photos
import Vision
import CoreImage
import CoreGraphics

// Best of the day: finding and measuring the day's videos on this device. Frames come from
// AVAssetImageGenerator at a low rate (`BestVideo.sampleTimes`), sound levels from AVAssetReader (level
// only, no speech recognition). Every video has a time budget and stops when cancelled; results are
// cached. iCloud-only videos are skipped unless downloads are allowed in Settings.

/// A video of the chosen day: a Photos asset or a file on a card / in a folder.
struct BestVideoItem: Identifiable, Hashable, Sendable {
    let id: CullContentID
    let name: String
    let date: Date?
    /// Seconds (from Photos, or 0 until measured for files).
    let duration: Double
    let assetIdentifier: String?
    let url: URL?
    let fileSize: Int64
    /// Analysis cache key (identity + modification time).
    let cacheKey: String
    var camera: String? = nil
    /// Already a Favorite in Photos when listed.
    var favorite = false

    var isPhotosAsset: Bool { assetIdentifier != nil }
}

enum BestVideoLibrary {
    /// Videos of a Photos scope (same dates / album / assets as the photos), oldest first.
    static func photosVideos(_ scope: CullPhotosScope) -> [BestVideoItem] {
        let options = PHFetchOptions()
        var predicates = [NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)]
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let fetched: PHFetchResult<PHAsset>
        switch scope {
        case .recent(let count):
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = max(1, count)
            options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
            fetched = PHAsset.fetchAssets(with: options)
        case .day(let start):
            let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
            predicates.append(NSPredicate(format: "creationDate >= %@ AND creationDate < %@", start as NSDate, end as NSDate))
            options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
            fetched = PHAsset.fetchAssets(with: options)
        case .dateRange(let start, let end):
            predicates.append(NSPredicate(format: "creationDate >= %@ AND creationDate < %@", start as NSDate, end as NSDate))
            options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
            fetched = PHAsset.fetchAssets(with: options)
        case .album(let identifier, _):
            options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
            guard let collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [identifier], options: nil).firstObject else {
                return []
            }
            fetched = PHAsset.fetchAssets(in: collection, options: options)
        case .assets(let identifiers, _):
            options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
            fetched = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: options)
        case .allVisible:
            options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
            fetched = PHAsset.fetchAssets(with: options)
        }
        var items: [BestVideoItem] = []
        fetched.enumerateObjects { asset, _, _ in
            let resources = PHAssetResource.assetResources(for: asset)
            let main = resources.first { $0.type == .video } ?? resources.first
            let name = main?.originalFilename ?? "Video"
            let stamp = asset.modificationDate.map { String(Int64($0.timeIntervalSince1970 * 1000)) } ?? "-"
            items.append(BestVideoItem(id: CullContentID(rawValue: "V|" + asset.localIdentifier),
                                       name: (name as NSString).deletingPathExtension,
                                       date: asset.creationDate,
                                       duration: asset.duration,
                                       assetIdentifier: asset.localIdentifier,
                                       url: nil,
                                       fileSize: 0,
                                       cacheKey: "PV|\(asset.localIdentifier)|\(stamp)",
                                       favorite: asset.isFavorite))
        }
        return items.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
    }

    /// Video files in a folder (and its subfolders). `day`: only files last written that calendar day
    /// (cameras write a video's file when recording stops). Proxies and sidecars are ignored.
    static func folderVideos(root: URL, day: Date?) -> [BestVideoItem] {
        guard let scan = try? CardScanner.scan(root: root, isCancelled: { Task.isCancelled }) else { return [] }
        let calendar = Calendar.current
        return scan.files
            .filter { $0.kind == .video }
            .filter { file in day.map { calendar.isDate(file.modified, inSameDayAs: $0) } ?? true }
            .map { file in
                let stamp = Int64(file.modified.timeIntervalSince1970)
                return BestVideoItem(id: CullContentID(rawValue: "VF|\(file.relativePath)|\(file.size)|\(stamp)"),
                                     name: (file.filename as NSString).deletingPathExtension,
                                     date: file.modified,
                                     duration: 0,
                                     assetIdentifier: nil,
                                     url: file.url,
                                     fileSize: file.size,
                                     cacheKey: "VF|\(file.filename)|\(file.size)|\(stamp)")
            }
            .sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
    }

    enum LoadError: LocalizedError {
        case notOnDevice
        case unavailable

        var errorDescription: String? {
            switch self {
            case .notOnDevice: return "This video is only in iCloud and downloading is off in Settings."
            case .unavailable: return "This video could not be opened."
            }
        }
    }

    /// The video as an AVAsset (the version you see in Photos). Never downloads from iCloud unless
    /// `allowNetwork`.
    static func asset(for item: BestVideoItem, allowNetwork: Bool = CullPreferences.allowICloudDownload()) async throws -> AVAsset {
        if let url = item.url { return AVURLAsset(url: url) }
        guard let identifier = item.assetIdentifier,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
            throw LoadError.unavailable
        }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = allowNetwork
        options.deliveryMode = .highQualityFormat
        options.version = .current
        // Cancellable, and "could not be opened" after 300 s without download progress instead of waiting forever.
        return try await PhotosRequestDeadline.runThrowing(stall: PhotosRequestDeadline.largeStall, timeoutError: LoadError.unavailable) { finish, progress in
            options.progressHandler = { _, _, _, _ in progress() }
            let id = PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                if let avAsset {
                    finish(.success(avAsset))
                } else if (info?[PHImageResultIsInCloudKey] as? Bool) == true {
                    finish(.failure(LoadError.notOnDevice))
                } else {
                    finish(.failure(LoadError.unavailable))
                }
            }
            return { PHImageManager.default().cancelImageRequest(id) }
        }
    }
}

// MARK: - Cache

/// Video analyses on disk (Caches), one small JSON file each.
final class BestVideoCache: @unchecked Sendable {
    static let shared = BestVideoCache()
    private let directory: URL
    private let lock = NSLock()

    init(directory: URL? = nil) {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        self.directory = directory ?? base.appendingPathComponent("BestOfDayVideos", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    /// FNV-1a 64-bit of the key, hex: a stable file name.
    static func fileName(_ key: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(format: "%016llx.json", hash)
    }

    func analysis(forKey key: String) -> VideoAnalysis? {
        lock.lock()
        defer { lock.unlock() }
        let url = directory.appendingPathComponent(BestVideoCache.fileName(key))
        guard let data = try? Data(contentsOf: url),
              let analysis = try? JSONDecoder().decode(VideoAnalysis.self, from: data),
              analysis.version == VideoAnalysis.currentVersion else { return nil }
        return analysis
    }

    func store(_ analysis: VideoAnalysis, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? JSONEncoder().encode(analysis) else { return }
        try? data.write(to: directory.appendingPathComponent(BestVideoCache.fileName(key)), options: .atomic)
    }
}

// MARK: - Analysis

/// Measures one video. Injected so the model can be tested with fakes.
protocol VideoAnalyzing: Sendable {
    func analyze(_ item: BestVideoItem, budget: TimeInterval) async throws -> VideoAnalysis
}

/// The real analyser: AVAssetImageGenerator frames measured with the app's focus measures and Vision,
/// AVAssetReader sound levels.
struct BestVideoAnalyzer: VideoAnalyzing {
    var config = CullConfig()
    /// Longest edge of the sampled frames.
    var frameSize = 480
    /// Longest sound track read (seconds).
    var maxAudioSeconds = 600.0

    func analyze(_ item: BestVideoItem, budget: TimeInterval) async throws -> VideoAnalysis {
        let deadline = Date().addingTimeInterval(budget)
        let asset = try await BestVideoLibrary.asset(for: item)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw BestVideoLibrary.LoadError.unavailable }
        var analysis = VideoAnalysis(duration: duration)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: frameSize, height: frameSize)
        let tolerance = CMTime(seconds: 0.2, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        var previous: (luma: [Float], width: Int, height: Int, time: Double)?
        for time in BestVideo.sampleTimes(duration: duration) {
            try Task.checkCancellation()
            if Date() > deadline {
                analysis.incomplete = true
                break
            }
            guard let frame = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)) else { continue }
            let actual = frame.actualTime.seconds.isFinite ? frame.actualTime.seconds : time
            var sample = measure(frame.image, time: actual)
            if let small = LumaRenderer.render(frame.image, region: NormRect(x: 0, y: 0, width: 1, height: 1), maxLongEdge: 96) {
                if let previous, previous.width == small.width, previous.height == small.height, actual > previous.time {
                    let shift = BestVideo.bestShift(previous.luma, small.pixels, width: small.width, height: small.height, maxShift: 6)
                    let dt = actual - previous.time
                    sample.shiftX = Double(shift.dx) / Double(small.width) / dt
                    sample.shiftY = Double(shift.dy) / Double(small.height) / dt
                }
                previous = (small.pixels, small.width, small.height, actual)
            }
            analysis.samples.append(sample)
        }
        if !Task.isCancelled && Date() < deadline {
            analysis.audioLevels = await BestVideoAudio.levels(asset, window: analysis.audioWindow, maxSeconds: maxAudioSeconds, deadline: deadline)
        }
        // Feature print of the most interesting frame, for look-alikes.
        let summary = BestVideo.summarize(analysis)
        let interest = BestVideo.sampleInterest(analysis.samples, shake: BestVideo.shake(analysis.samples)) { _ in nil }
        let stretch = summary.facts.stretch
        let candidates = analysis.samples.indices.filter { analysis.samples[$0].time >= stretch.start && analysis.samples[$0].time <= stretch.end }
        if let best = (candidates.isEmpty ? Array(analysis.samples.indices) : candidates).max(by: { interest[$0] < interest[$1] }) {
            let time = analysis.samples[best].time
            analysis.bestFrameTime = time
            if let frame = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)) {
                let handler = VNImageRequestHandler(cgImage: frame.image, orientation: .up, options: [:])
                let request = VNGenerateImageFeaturePrintRequest()
                if (try? handler.performBackgroundSafe([request])) != nil, let observation = request.results?.first {
                    analysis.featurePrint = VisionFrameAnalyzer.quantizedPrint(observation)
                }
            }
        }
        return analysis
    }

    /// The cheap per-frame measures.
    func measure(_ image: CGImage, time: Double) -> VideoFrameSample {
        autoreleasepool {
            var sample = VideoFrameSample(time: time)
            if let luma = LumaRenderer.render(image, region: NormRect(x: 0, y: 0, width: 1, height: 1), maxLongEdge: 320) {
                let measures = FocusMeasure.measure(luma)
                sample.sharpness = measures.sharpness
                sample.meanLuma = measures.mean
                sample.clipped = min(1, measures.clippedHighlights + measures.clippedShadows)
            }
            let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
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
                let values = clear.compactMap(\.quality)
                if !values.isEmpty { sample.faceQuality = values.reduce(0, +) / Double(values.count) }
            }
            let humans = VNDetectHumanRectanglesRequest()
            humans.upperBodyOnly = false
            if (try? handler.performBackgroundSafe([humans])) != nil, let found = humans.results {
                sample.bodies = found.filter {
                    Double($0.boundingBox.height) >= BestPeople.minBodyHeight && Double($0.confidence) >= BestPeople.minBodyConfidence
                }.count
            }
            let saliency = VNGenerateObjectnessBasedSaliencyImageRequest()
            if (try? handler.performBackgroundSafe([saliency])) != nil, let objects = saliency.results?.first?.salientObjects {
                sample.subject = objects.contains { $0.boundingBox.width * $0.boundingBox.height > 0.01 }
            }
            if #available(iOS 18.0, *) {
                let aesthetics = VNCalculateImageAestheticsScoresRequest()
                if (try? handler.performBackgroundSafe([aesthetics])) != nil, let observation = aesthetics.results?.first {
                    sample.aesthetics = Double(observation.overallScore)
                }
            }
            return sample
        }
    }
}

/// Sound levels (RMS per window, dBFS) of a video's first sound track, read as 8 kHz mono.
enum BestVideoAudio {
    static func levels(_ asset: AVAsset, window: Double, maxSeconds: Double, deadline: Date) async -> [Double] {
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return [] }
        let rate = 8000.0
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: rate
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: maxSeconds, preferredTimescale: 600))
        guard reader.startReading() else { return [] }
        let windowSize = max(1, Int(rate * window))
        var levels: [Double] = []
        var sum = 0.0
        var count = 0
        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled || Date() > deadline {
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
                    let rms = (sum / Double(count)).squareRoot()
                    levels.append(rms > 1e-6 ? max(-120, 20 * log10(rms)) : -120)
                    sum = 0
                    count = 0
                }
            }
        }
        if count > windowSize / 2 {
            let rms = (sum / Double(count)).squareRoot()
            levels.append(rms > 1e-6 ? max(-120, 20 * log10(rms)) : -120)
        }
        return levels
    }
}
